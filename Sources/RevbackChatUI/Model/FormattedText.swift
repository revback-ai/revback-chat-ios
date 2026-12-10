import Foundation
import UIKit

/// Блок разметки сообщения (§1.10): обычный абзац текста или отдельный блок `pre` (`.msg .text pre` с отступами
/// сверху/снизу 4 pt, внутренними 6/8 pt и фоном `rgba(17,24,39,.06)`).
enum FormattedBlock: Equatable {
    case paragraph(NSAttributedString)
    case codeBlock(NSAttributedString)
}

/// Отрезок стилей на полуинтервале `[start, end)` строки `FormattedRow.text` в кодовых единицах UTF-16 (§1.10).
struct FormattedSpan: Equatable {
    var start: Int
    var end: Int
    var bold: Bool = false
    var italic: Bool = false
    var strike: Bool = false
    var code: Bool = false
    var pre: Bool = false
    var linkUrl: String? = nil
}

/// Разбор и построение `NSAttributedString` по `FormattedRow` (§1.10, `widget.js` `fillText` + карточка #319 п. 5).
/// Все индексы считаются СТРОГО в UTF-16 через `NSString` (не через `Character`).
enum FormattedText {

    static let markBold = "bold"
    static let markItalic = "italic"
    static let markStrike = "strike"
    static let markCode = "code"
    static let markPre = "pre"
    static let markLink = "link"

    static let codeScale: CGFloat = 0.92
    static let defaultLinkColor: UIColor = Theme.linkUIColor
    static let defaultCodeBgColor: UIColor = Theme.codeBgUIColor
    /// Строковый URL ссылки на диапазоне `.link` — для точного хит-теста в UIKit без переключения кнопки «Копировать» (§1.16).
    static let linkUrlAttributeKey = NSAttributedString.Key("RevbackLinkURL")

    private static let knownMarkKinds: Set<String> = [
        markBold, markItalic, markStrike, markCode, markPre, markLink
    ]
    private static let authorityDelimiters = CharacterSet(charactersIn: "/?#")
    private static let forbiddenHostChars = CharacterSet(charactersIn: "<>\"`\\^|")

    /// Проверка URL отметки `link`, 1:1 с `webUrl` в `widget.js` (`http:` или `https:` с непустым хостом без пробелов и управляющих символов).
    static func isValidWebUrl(_ url: String?) -> Bool {
        guard let url, !url.isEmpty else { return false }
        for scalar in url.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
        }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let rest: String
        if lower.hasPrefix("https://") {
            rest = String(trimmed.dropFirst(8))
        } else if lower.hasPrefix("http://") {
            rest = String(trimmed.dropFirst(7))
        } else {
            return false
        }
        let authority: String
        if let delimRange = rest.rangeOfCharacter(from: authorityDelimiters) {
            authority = String(rest[..<delimRange.lowerBound])
        } else {
            authority = rest
        }
        let hostPort: String
        if let atIdx = authority.lastIndex(of: "@") {
            hostPort = String(authority[authority.index(after: atIdx)...])
        } else {
            hostPort = authority
        }
        if hostPort.isEmpty || hostPort.hasPrefix(":") { return false }
        if hostPort.hasPrefix("[") {
            guard let closeIdx = hostPort.firstIndex(of: "]"),
                  hostPort.distance(from: hostPort.startIndex, to: closeIdx) > 1 else {
                return false
            }
        }
        for scalar in authority.unicodeScalars {
            if scalar.value <= 0x20 || forbiddenHostChars.contains(scalar) {
                return false
            }
        }
        return URL(string: trimmed) != nil
    }

    /// Фильтрация `FormattedRow.marks` 1:1 с `fillText` (§1.10, §3 п. 2):
    /// знакомый `kind`, полуинтервал `0 <= start < end <= nsText.length` (в UTF-16) и валидный `http(s)` URL у `link`.
    static func filterValidMarks(text: String, marks: [MarkRow]) -> [MarkRow] {
        let utf16Len = (text as NSString).length
        return marks.filter { m in
            knownMarkKinds.contains(m.kind)
                && m.start >= 0
                && m.start < m.end
                && m.end <= utf16Len
                && (m.kind != markLink || isValidWebUrl(m.url))
        }
    }

    /// Разбивает `FormattedRow` проходом по границам UTF-16 на непересекающиеся отрезки стилей `[FormattedSpan]`.
    static func buildSpans(formatted: FormattedRow) -> [FormattedSpan] {
        let nsText = formatted.text as NSString
        let validMarks = filterValidMarks(text: formatted.text, marks: formatted.marks)
        return buildSliceSpans(
            sliceLength: nsText.length,
            validMarks: validMarks,
            sliceStart: 0,
            inCodeBlock: false
        )
    }

    /// Строит единый `NSAttributedString` по `FormattedRow` (§1.10).
    static func attributedString(
        formatted: FormattedRow,
        baseFontSize: CGFloat = 13.5,
        baseColor: UIColor = Theme.theirsInkUIColor,
        linkColor: UIColor = defaultLinkColor,
        codeBgColor: UIColor = defaultCodeBgColor,
        paragraphStyle: NSParagraphStyle? = nil,
        legibilityWeight: UILegibilityWeight = .regular
    ) -> NSAttributedString {
        let nsText = formatted.text as NSString
        let validMarks = filterValidMarks(text: formatted.text, marks: formatted.marks)
        return buildSliceAttributedString(
            nsText: nsText,
            validMarks: validMarks,
            sliceStart: 0,
            sliceEnd: nsText.length,
            inCodeBlock: false,
            baseFontSize: baseFontSize,
            baseColor: baseColor,
            linkColor: linkColor,
            codeBgColor: codeBgColor,
            paragraphStyle: paragraphStyle,
            legibilityWeight: legibilityWeight
        )
    }

    /// Разбивает `FormattedRow` на блоки `.paragraph` и `.codeBlock` по отметкам `pre` (§1.10).
    static func blocks(
        formatted: FormattedRow,
        baseFontSize: CGFloat = 13.5,
        baseColor: UIColor = Theme.theirsInkUIColor,
        linkColor: UIColor = defaultLinkColor,
        codeBgColor: UIColor = defaultCodeBgColor,
        paragraphStyle: NSParagraphStyle? = nil,
        legibilityWeight: UILegibilityWeight = .regular
    ) -> [FormattedBlock] {
        let nsText = formatted.text as NSString
        let totalLen = nsText.length
        let validMarks = filterValidMarks(text: formatted.text, marks: formatted.marks)
        let preRanges = mergeRanges(validMarks.filter { $0.kind == markPre }.map { ($0.start, $0.end) })
        if preRanges.isEmpty {
            return [
                .paragraph(
                    buildSliceAttributedString(
                        nsText: nsText,
                        validMarks: validMarks,
                        sliceStart: 0,
                        sliceEnd: totalLen,
                        inCodeBlock: false,
                        baseFontSize: baseFontSize,
                        baseColor: baseColor,
                        linkColor: linkColor,
                        codeBgColor: codeBgColor,
                        paragraphStyle: paragraphStyle,
                        legibilityWeight: legibilityWeight
                    )
                )
            ]
        }

        var result: [FormattedBlock] = []
        var cursor = 0
        for (preStart, preEnd) in preRanges {
            if cursor < preStart {
                // Одиночный `\n` непосредственно перед `<pre>` поглощается разрывом блока.
                let paraEnd = (nsText.character(at: preStart - 1) == 0x0A) ? (preStart - 1) : preStart
                if cursor < paraEnd {
                    result.append(
                        .paragraph(
                            buildSliceAttributedString(
                                nsText: nsText,
                                validMarks: validMarks,
                                sliceStart: cursor,
                                sliceEnd: paraEnd,
                                inCodeBlock: false,
                                baseFontSize: baseFontSize,
                                baseColor: baseColor,
                                linkColor: linkColor,
                                codeBgColor: codeBgColor,
                                paragraphStyle: paragraphStyle,
                                legibilityWeight: legibilityWeight
                            )
                        )
                    )
                }
            }
            result.append(
                .codeBlock(
                    buildSliceAttributedString(
                        nsText: nsText,
                        validMarks: validMarks,
                        sliceStart: preStart,
                        sliceEnd: preEnd,
                        inCodeBlock: true,
                        baseFontSize: baseFontSize,
                        baseColor: baseColor,
                        linkColor: linkColor,
                        codeBgColor: codeBgColor,
                        paragraphStyle: paragraphStyle,
                        legibilityWeight: legibilityWeight
                    )
                )
            )
            // Одиночный `\n` сразу после `</pre>` поглощается разрывом блока.
            if preEnd < totalLen, nsText.character(at: preEnd) == 0x0A {
                cursor = preEnd + 1
            } else {
                cursor = preEnd
            }
        }
        if cursor < totalLen {
            result.append(
                .paragraph(
                    buildSliceAttributedString(
                        nsText: nsText,
                        validMarks: validMarks,
                        sliceStart: cursor,
                        sliceEnd: totalLen,
                        inCodeBlock: false,
                        baseFontSize: baseFontSize,
                        baseColor: baseColor,
                        linkColor: linkColor,
                        codeBgColor: codeBgColor,
                        paragraphStyle: paragraphStyle,
                        legibilityWeight: legibilityWeight
                    )
                )
            )
        }
        return result
    }

    // MARK: внутренние хелперы

    private static func mergeRanges(_ ranges: [(Int, Int)]) -> [(Int, Int)] {
        guard !ranges.isEmpty else { return [] }
        let sorted = ranges.sorted { a, b in a.0 != b.0 ? a.0 < b.0 : a.1 < b.1 }
        var merged: [(Int, Int)] = []
        var current = sorted[0]
        for next in sorted.dropFirst() {
            if next.0 <= current.1 {
                current = (current.0, max(current.1, next.1))
            } else {
                merged.append(current)
                current = next
            }
        }
        merged.append(current)
        return merged
    }

    private static func buildSliceSpans(
        sliceLength: Int,
        validMarks: [MarkRow],
        sliceStart: Int,
        inCodeBlock: Bool
    ) -> [FormattedSpan] {
        guard sliceLength > 0 else { return [] }
        let clipped: [(mark: MarkRow, s: Int, e: Int)] = validMarks.compactMap { m in
            let s = max(0, m.start - sliceStart)
            let e = min(sliceLength, m.end - sliceStart)
            return s < e ? (m, s, e) : nil
        }
        if clipped.isEmpty && !inCodeBlock { return [] }

        var boundarySet: Set<Int> = [0, sliceLength]
        for item in clipped {
            boundarySet.insert(item.s)
            boundarySet.insert(item.e)
        }
        let points = boundarySet.sorted()
        var spans: [FormattedSpan] = []

        for i in 0..<(points.count - 1) {
            let from = points[i]
            let to = points[i + 1]
            let covering = clipped.filter { $0.s <= from && $0.e >= to }
            if covering.isEmpty && !inCodeBlock { continue }

            var span = FormattedSpan(start: from, end: to, pre: inCodeBlock)
            for (m, _, _) in covering {
                switch m.kind {
                case markBold: span.bold = true
                case markItalic: span.italic = true
                case markStrike: span.strike = true
                case markCode: span.code = true
                case markPre: span.pre = true
                case markLink:
                    if let url = m.url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
                        span.linkUrl = url
                    }
                default: break
                }
            }
            spans.append(span)
        }
        return spans
    }

    private static func buildSliceAttributedString(
        nsText: NSString,
        validMarks: [MarkRow],
        sliceStart: Int,
        sliceEnd: Int,
        inCodeBlock: Bool,
        baseFontSize: CGFloat,
        baseColor: UIColor,
        linkColor: UIColor,
        codeBgColor: UIColor,
        paragraphStyle: NSParagraphStyle?,
        legibilityWeight: UILegibilityWeight
    ) -> NSAttributedString {
        let sliceLength = max(0, sliceEnd - sliceStart)
        guard sliceLength > 0 else { return NSAttributedString(string: "") }

        let sliceString = nsText.substring(with: NSRange(location: sliceStart, length: sliceLength))
        let baseFont = BubbleStyle.font(size: baseFontSize, italic: false, legibilityWeight: legibilityWeight)
        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: baseColor
        ]
        if let paragraphStyle {
            baseAttrs[.paragraphStyle] = paragraphStyle
        }
        let result = NSMutableAttributedString(string: sliceString, attributes: baseAttrs)

        let spans = buildSliceSpans(
            sliceLength: sliceLength,
            validMarks: validMarks,
            sliceStart: sliceStart,
            inCodeBlock: inCodeBlock
        )
        for span in spans {
            let range = NSRange(location: span.start, length: span.end - span.start)
            var attrs: [NSAttributedString.Key: Any] = [:]

            let monospace = span.code || span.pre
            attrs[.font] = resolveFont(
                baseFontSize: baseFontSize,
                monospace: monospace,
                bold: span.bold,
                italic: span.italic,
                legibilityWeight: legibilityWeight
            )

            if monospace && !inCodeBlock {
                attrs[.backgroundColor] = codeBgColor
            }
            if span.strike {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let linkUrl = span.linkUrl {
                attrs[.foregroundColor] = linkColor
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.underlineColor] = linkColor
                attrs[linkUrlAttributeKey] = linkUrl
                if let url = URL(string: linkUrl) {
                    attrs[.link] = url
                }
            }
            result.addAttributes(attrs, range: range)
        }
        return result
    }

    private static func resolveFont(
        baseFontSize: CGFloat,
        monospace: Bool,
        bold: Bool,
        italic: Bool,
        legibilityWeight: UILegibilityWeight
    ) -> UIFont {
        if monospace {
            let monoSize = baseFontSize * codeScale
            let baseMono = UIFont.monospacedSystemFont(ofSize: monoSize, weight: bold ? .bold : .regular)
            guard italic,
                  let desc = baseMono.fontDescriptor.withSymbolicTraits(
                      baseMono.fontDescriptor.symbolicTraits.union(.traitItalic)
                  ) else {
                return baseMono
            }
            return UIFont(descriptor: desc, size: monoSize)
        }
        if bold {
            let boldBase = UIFont.systemFont(ofSize: baseFontSize, weight: .bold)
            guard italic,
                  let desc = boldBase.fontDescriptor.withSymbolicTraits(
                      boldBase.fontDescriptor.symbolicTraits.union(.traitItalic)
                  ) else {
                return boldBase
            }
            return UIFont(descriptor: desc, size: baseFontSize)
        }
        return BubbleStyle.font(size: baseFontSize, italic: italic, legibilityWeight: legibilityWeight)
    }
}
