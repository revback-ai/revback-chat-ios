import UIKit

/// Состояние картинки-вложения строки — часть ключа кэша высот.
enum ImageSlotState: Hashable {
    case placeholder
    case fitted(CGSize)
    case failed

    static func == (a: ImageSlotState, b: ImageSlotState) -> Bool {
        switch (a, b) {
        case (.placeholder, .placeholder), (.failed, .failed): return true
        case let (.fitted(x), .fitted(y)): return x.width == y.width && x.height == y.height
        default: return false
        }
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case .placeholder: hasher.combine(0)
        case .failed: hasher.combine(1)
        case .fitted(let s):
            hasher.combine(2)
            hasher.combine(s.width)
            hasher.combine(s.height)
        }
    }
}

/// Всё, от чего зависит высота строки при данной ширине.
struct RowContentKey: Hashable {

    struct Attachment: Hashable {
        let kind: AttachmentDisplayKind
        let fileName: String?
        let unsupported: Bool
        let width: Int?
        let height: Int?
        let hasUploadPlate: Bool
    }

    let text: String?
    let formattedText: String?
    let preBlockCount: Int
    let deleted: Bool
    let unreadable: Bool
    let senderName: String?
    let hasSubline: Bool
    let hasChecks: Bool
    let failed: Bool
    let isExpanded: Bool
    let attachments: [Attachment]
    let imageStates: [ImageSlotState]
    let boldText: Bool
}

/// Кэш настоящих высот строк. Пишется в `willDisplay` и после перемера строки,
/// читается ТОЛЬКО в `estimatedHeightForRowAt`; настоящая высота — самоизмерение таблицы.
final class RowHeightCache {

    private struct Entry {
        let width: CGFloat
        let key: RowContentKey
        let height: CGFloat
    }

    private struct AuxEntry {
        let width: CGFloat
        let token: String
        let height: CGFloat
    }

    private var entries: [String: Entry] = [:]
    private var auxEntries: [String: AuxEntry] = [:]
    let estimator = RowHeightEstimator()

    static func contentKey(row: BubbleRow, imageStates: [ImageSlotState],
                           legibilityWeight: UILegibilityWeight,
                           isExpanded: Bool = false) -> RowContentKey {
        let attachments = row.attachments.map {
            RowContentKey.Attachment(kind: $0.kind, fileName: $0.fileName, unsupported: $0.unsupported,
                                     width: $0.width, height: $0.height,
                                     hasUploadPlate: $0.uploadPlate != nil)
        }
        let states: [ImageSlotState] = row.attachments.indices.map { i in
            let a = row.attachments[i]
            guard a.kind != .file, !a.unsupported, i < imageStates.count else { return .placeholder }
            return imageStates[i]
        }
        let effectiveSub = row.effectiveSubline
        let hasChecks: Bool = {
            if case .timeWithChecks = effectiveSub { return true }
            return false
        }()
        let activeFormatted = (!row.isMine && !row.deleted && !row.unreadable) ? row.formatted : nil
        let preCount = activeFormatted?.marks.filter { $0.kind == FormattedText.markPre }.count ?? 0
        return RowContentKey(
            text: row.text,
            formattedText: activeFormatted?.text,
            preBlockCount: preCount,
            deleted: row.deleted,
            unreadable: row.unreadable,
            senderName: row.senderName,
            hasSubline: effectiveSub != .none,
            hasChecks: hasChecks,
            failed: row.failed,
            isExpanded: isExpanded,
            attachments: attachments,
            imageStates: states,
            boldText: legibilityWeight == .bold
        )
    }

    func height(id: String, width: CGFloat, key: RowContentKey) -> CGFloat? {
        guard let e = entries[id], abs(e.width - width) < 0.01, e.key == key else { return nil }
        return e.height
    }

    func store(id: String, width: CGFloat, key: RowContentKey, height: CGFloat) {
        entries[id] = Entry(width: width, key: key, height: height)
    }

    func removeAll() {
        entries.removeAll()
        auxEntries.removeAll()
        estimator.reset()
    }

    func contentSizeCategoryDidChange() { removeAll() }

    func estimatedHeight(row: BubbleRow, width: CGFloat, imageStates: [ImageSlotState],
                         legibilityWeight: UILegibilityWeight,
                         isExpanded: Bool = false) -> CGFloat {
        let key = Self.contentKey(row: row, imageStates: imageStates, legibilityWeight: legibilityWeight,
                                  isExpanded: isExpanded)
        if let h = height(id: row.id, width: width, key: key) { return h }
        return estimator.estimate(row: row, listWidth: width, key: key)
    }

    static func auxiliaryToken(for item: FeedItem, legibilityWeight: UILegibilityWeight) -> String {
        let bold = legibilityWeight == .bold ? "b" : "r"
        switch item {
        case .older(let loading):
            return "older:\(loading ? 1 : 0):\(bold)"
        case .day(_, let label):
            return "day:\(label):\(bold)"
        case .typing(let typing):
            return "typing:\(typing.senderName ?? ""):\(bold)"
        case .intro(let welcome):
            return "intro:\(welcome.text):\(welcome.quickReplies.joined(separator: "\u{001F}")):\(bold)"
        case .message(let row):
            return "msg:\(row.id):\(bold)"
        }
    }

    func storeAuxiliary(item: FeedItem, width: CGFloat, legibilityWeight: UILegibilityWeight, height: CGFloat) {
        let token = Self.auxiliaryToken(for: item, legibilityWeight: legibilityWeight)
        auxEntries[item.id] = AuxEntry(width: width, token: token, height: height)
    }

    func estimatedHeight(item: FeedItem, width: CGFloat, imageStates: [ImageSlotState],
                         legibilityWeight: UILegibilityWeight,
                         isExpanded: Bool = false) -> CGFloat {
        switch item {
        case .message(let row):
            return estimatedHeight(
                row: row,
                width: width,
                imageStates: imageStates,
                legibilityWeight: legibilityWeight,
                isExpanded: isExpanded
            )
        case .older:
            let token = Self.auxiliaryToken(for: item, legibilityWeight: legibilityWeight)
            if let cached = auxEntries[item.id], abs(cached.width - width) < 0.01, cached.token == token {
                return cached.height
            }
            return OlderHistoryCell.cellHeight()
        case .day:
            let token = Self.auxiliaryToken(for: item, legibilityWeight: legibilityWeight)
            if let cached = auxEntries[item.id], abs(cached.width - width) < 0.01, cached.token == token {
                return cached.height
            }
            return DaySeparatorCell.cellHeight()
        case .typing(let typing):
            let token = Self.auxiliaryToken(for: item, legibilityWeight: legibilityWeight)
            if let cached = auxEntries[item.id], abs(cached.width - width) < 0.01, cached.token == token {
                return cached.height
            }
            return OperatorTypingCell.cellHeight(hasSender: typing.senderName?.isEmpty == false)
        case .intro(let welcome):
            let token = Self.auxiliaryToken(for: item, legibilityWeight: legibilityWeight)
            if let cached = auxEntries[item.id], abs(cached.width - width) < 0.01, cached.token == token {
                return cached.height
            }
            return WelcomeIntroCell.cellHeight(welcome: welcome, listWidth: width)
        }
    }
}

/// Дешёвая оценка высоты строки (ячейка целиком: пузырь + подстрока + вертикальные отступы ячейки).
final class RowHeightEstimator {

    private struct MemoKey: Hashable {
        let id: String
        let width: CGFloat
        let key: RowContentKey
    }

    private var memo: [MemoKey: CGFloat] = [:]
    private static let memoLimit = 4000

    var memoCount: Int { memo.count }

    func reset() { memo.removeAll() }

    func estimate(row: BubbleRow, listWidth: CGFloat, imageStates: [ImageSlotState],
                  legibilityWeight: UILegibilityWeight,
                  isExpanded: Bool = false) -> CGFloat {
        let key = RowHeightCache.contentKey(row: row, imageStates: imageStates, legibilityWeight: legibilityWeight,
                                            isExpanded: isExpanded)
        return estimate(row: row, listWidth: listWidth, key: key)
    }

    func estimate(row: BubbleRow, listWidth: CGFloat, key: RowContentKey) -> CGFloat {
        let m = MemoKey(id: row.id, width: listWidth, key: key)
        if let h = memo[m] { return h }
        if memo.count >= Self.memoLimit { memo.removeAll() }
        let h = Self.compute(row: row, listWidth: listWidth, imageStates: key.imageStates,
                             bold: key.boldText, isExpanded: key.isExpanded)
        memo[m] = h
        return h
    }

    static func compute(row: BubbleRow, listWidth: CGFloat, imageStates: [ImageSlotState],
                        legibilityWeight: UILegibilityWeight,
                        isExpanded: Bool = false) -> CGFloat {
        compute(row: row, listWidth: listWidth, imageStates: imageStates,
                bold: legibilityWeight == .bold, isExpanded: isExpanded)
    }

    private static func compute(row: BubbleRow, listWidth: CGFloat, imageStates: [ImageSlotState],
                                bold: Bool, isExpanded: Bool) -> CGFloat {
        let bubbleMax = max(0, (listWidth - 2 * MessageCell.listHorizontalPadding) * BubbleStyle.maxWidthFraction)
        let inner = max(1, bubbleMax - 2 * BubbleStyle.paddingHorizontal)

        // Ячейка: верхний и нижний паддинги тела пузыря + по `MessageCell.verticalInset` сверху и снизу.
        var h = 2 * BubbleStyle.paddingVertical + 2 * MessageCell.verticalInset

        if let name = row.senderName, !name.isEmpty {
            h += singleOrMultiLineHeight(name, font: font(.sender, bold: bold), width: inner)
            h += BubbleStyle.senderBottomGap
        }

        let displayText: String? = {
            if !row.isMine, !row.deleted, !row.unreadable, let fmt = row.formatted {
                return fmt.text
            }
            return row.text
        }()

        if let text = displayText, !text.isEmpty {
            let dim = row.deleted || row.unreadable
            let bodyFont = font(.text(dim: dim), bold: bold)
            let lines = estimatedLineCount(text, font: bodyFont, width: inner)
            let isDel = row.deleted || row.unreadable
            let collapsible = BubbleState.isCollapsible(lineCount: lines, isMine: row.isMine, isDeleted: isDel)
            let collapsed = BubbleState.shouldCollapse(
                lineCount: lines,
                isExpanded: isExpanded,
                isMine: row.isMine,
                isDeleted: isDel
            )
            let visibleLines = collapsed ? BubbleState.collapseToLines : lines
            h += CGFloat(visibleLines) * BubbleStyle.bodyLineHeight
            if collapsible {
                h += BubbleStyle.showMoreTopGap
                    + UIFont.systemFont(ofSize: BubbleStyle.showMoreFontSize, weight: .bold).lineHeight
            }
        }

        if !row.attachments.isEmpty {
            let linkLine = font(.link, bold: bold).lineHeight
            let docPlateExtra = AttachmentStackView.uploadPlateDocTopGap + 20
            var parts: [CGFloat] = []
            for (i, a) in row.attachments.enumerated() {
                if a.unsupported {
                    parts.append(singleOrMultiLineHeight(
                        "Данный тип файла не поддерживается",
                        font: font(.link, bold: bold),
                        width: inner
                    ))
                    continue
                }
                switch a.kind {
                case .file:
                    parts.append(linkLine + (a.uploadPlate != nil ? docPlateExtra : 0))
                case .photo:
                    let state = i < imageStates.count ? imageStates[i] : .placeholder
                    switch state {
                    case .placeholder:
                        parts.append(Theme.photoReservedSize(width: a.width, height: a.height).height)
                    case .fitted(let size):
                        parts.append(size.height)
                    case .failed:
                        parts.append(linkLine + (a.uploadPlate != nil ? docPlateExtra : 0))
                    }
                case .video:
                    let state = i < imageStates.count ? imageStates[i] : .placeholder
                    switch state {
                    case .placeholder, .fitted:
                        parts.append(Theme.videoCoverSize(width: a.width, height: a.height).height)
                    case .failed:
                        parts.append(linkLine + (a.uploadPlate != nil ? docPlateExtra : 0))
                    }
                }
            }
            h += Theme.attachmentTopGap + parts.reduce(0, +)
                + Theme.attachmentGap * CGFloat(max(0, parts.count - 1))
        }

        let sub = row.effectiveSubline
        if sub != .none {
            let subLineH = font(.subline, bold: bold).lineHeight
            if case .timeWithChecks = sub {
                h += BubbleStyle.sublineTopGap + max(subLineH, BubbleStyle.checksSize.height)
            } else {
                h += BubbleStyle.sublineTopGap + subLineH
            }
        }

        return h
    }

    private static func estimatedLineCount(_ text: String, font: UIFont, width: CGFloat) -> Int {
        let style = BubbleStyle.bodyParagraphStyle(fontSize: BubbleStyle.bodyFontSize)
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: style],
            context: nil
        )
        return max(1, Int((rect.height / BubbleStyle.bodyLineHeight).rounded()))
    }

    private static func singleOrMultiLineHeight(_ text: String, font: UIFont, width: CGFloat) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        let line = font.lineHeight
        let lines = max(1, (rect.height / line).rounded())
        return lines * line
    }

    static func font(_ role: BubbleStyle.Role, bold: Bool) -> UIFont {
        BubbleStyle.font(role, legibilityWeight: bold ? .bold : .regular)
    }
}
