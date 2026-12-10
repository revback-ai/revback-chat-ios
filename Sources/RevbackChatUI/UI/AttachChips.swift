import SwiftUI
import UIKit

/// §1.12 Выбранные файлы над полем ввода (`.attach-chip`):
/// - блок: внешние отступы `0 / 16 / 8` (сверху / по бокам / снизу), внутри `8 pt`, скругление `14 pt`,
///   белый фон (`Theme.surface`), рамка `1 pt` `Theme.chipsBorder` (`#e5e7eb`), ряд с переносом, зазор `6 pt`;
/// - без подсказки о лимитах и без плашек загрузки (при выборе файлы не грузятся, §1.21);
/// - документ: отступы `4 / 8`, фон `Theme.docChipBg` (`#f3f4f8`), скругление `10 pt`, высота `>= 44 pt`,
///   имя `12 pt` `#111827` не шире `160 pt` с многоточием, крестик «×» `12 pt` `#7c7889` (касание `44×44`);
/// - фото/видео: миниатюра `44×44 pt`, скругление `10 pt`, `aspectFill` с обрезкой; в правом верхнем углу
///   со сдвигом `−5 pt` круг `18×18 pt` `Theme.toastBg` (`#111827`) с белым «×» `10 pt` и зоной касания `44×44`.
struct AttachChips: View {
    static let marginHorizontal: CGFloat = 16
    static let marginBottom: CGFloat = 8
    static let cardPadding: CGFloat = 8
    static let cardRadius: CGFloat = 14
    static let cardBorderWidth: CGFloat = 1
    static let itemGap: CGFloat = 6

    static let docPaddingVertical: CGFloat = 4
    static let docPaddingHorizontal: CGFloat = 8
    static let docRadius: CGFloat = 10
    static let docMinHeight: CGFloat = 44
    static let docFontSize: CGFloat = 12
    static let docNameMaxWidth: CGFloat = 160
    static let docInnerGap: CGFloat = 6
    static let docRemoveFontSize: CGFloat = 12

    static let thumbSize: CGFloat = 44
    static let thumbRadius: CGFloat = 10
    static let thumbRemoveCircleSize: CGFloat = 18
    static let thumbRemoveShift: CGFloat = 5
    static let thumbRemoveFontSize: CGFloat = 10
    static let fallbackGlyphSize: CGFloat = 20

    let chips: [ChipRow]
    let strings: Strings
    let onRemove: (String) -> Void

    @State private var fallbackWidth: CGFloat = 320

    var body: some View {
        flowContent
            .padding(Self.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if DEBUG
            .reportChipFrame(id: "", part: .content)
            #endif
            .background(
                RoundedRectangle(cornerRadius: Self.cardRadius)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Self.cardRadius)
                    .strokeBorder(Theme.chipsBorder, lineWidth: Self.cardBorderWidth)
            )
            .padding(.horizontal, Self.marginHorizontal)
            .padding(.bottom, Self.marginBottom)
            #if DEBUG
            .coordinateSpace(name: ChipFrame.space)
            #endif
    }

    @ViewBuilder
    private var flowContent: some View {
        if #available(iOS 16.0, *) {
            ChipsFlowLayout(spacing: Self.itemGap) {
                ForEach(chips) { chip in
                    ChipItem(chip: chip, strings: strings) { onRemove(chip.id) }
                }
            }
        } else {
            let rows = Self.computeRows(chips: chips, maxWidth: max(1, fallbackWidth))
            VStack(alignment: .leading, spacing: Self.itemGap) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, rowChips in
                    HStack(alignment: .center, spacing: Self.itemGap) {
                        ForEach(rowChips) { chip in
                            ChipItem(chip: chip, strings: strings) { onRemove(chip.id) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            if proxy.size.width > 0 { fallbackWidth = proxy.size.width }
                        }
                        .onChange(of: proxy.size.width) { newWidth in
                            if newWidth > 0, abs(newWidth - fallbackWidth) > 0.5 {
                                fallbackWidth = newWidth
                            }
                        }
                }
            )
        }
    }

    /// Оценка ширины чипа для переноса строк на iOS 15.
    static func estimatedItemWidth(_ chip: ChipRow) -> CGFloat {
        switch chip.media.kind {
        case .photo, .video:
            return thumbSize
        case .file:
            let font = UIFont.systemFont(ofSize: docFontSize)
            let nameW = min(docNameMaxWidth, ceil((chip.fileName as NSString).size(withAttributes: [.font: font]).width))
            let crossW = ceil(("×" as NSString).size(withAttributes: [.font: font]).width)
            return max(Theme.minHitTarget, nameW + docInnerGap + crossW + 2 * docPaddingHorizontal)
        }
    }

    static func computeRows(chips: [ChipRow], maxWidth: CGFloat) -> [[ChipRow]] {
        guard !chips.isEmpty else { return [] }
        var rows: [[ChipRow]] = []
        var current: [ChipRow] = []
        var currentWidth: CGFloat = 0
        for chip in chips {
            let itemWidth = min(maxWidth, estimatedItemWidth(chip))
            let needed = current.isEmpty ? itemWidth : (currentWidth + itemGap + itemWidth)
            if !current.isEmpty && needed > maxWidth + 0.01 {
                rows.append(current)
                current = [chip]
                currentWidth = itemWidth
            } else {
                current.append(chip)
                currentWidth = needed
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }
}

@available(iOS 16.0, *)
struct ChipsFlowLayout: Layout {
    let spacing: CGFloat

    private struct ItemPlacement {
        let index: Int
        let size: CGSize
        let origin: CGPoint
    }

    private struct FlowPlan {
        let placements: [ItemPlacement]
        let totalSize: CGSize
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .greatestFiniteMagnitude
        return plan(maxWidth: maxW, subviews: subviews).totalSize
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = plan(maxWidth: bounds.width, subviews: subviews)
        for p in result.placements {
            subviews[p.index].place(
                at: CGPoint(x: bounds.minX + p.origin.x, y: bounds.minY + p.origin.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(p.size)
            )
        }
    }

    private func plan(maxWidth: CGFloat, subviews: Subviews) -> FlowPlan {
        guard !subviews.isEmpty else { return FlowPlan(placements: [], totalSize: .zero) }
        let limit = maxWidth.isFinite ? max(1, maxWidth) : .greatestFiniteMagnitude
        var rowItems: [(index: Int, size: CGSize, x: CGFloat)] = []
        var placements: [ItemPlacement] = []
        var rowX: CGFloat = 0
        var rowY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        func flushRow() {
            for item in rowItems {
                let yOffset = (rowHeight - item.size.height) / 2
                placements.append(ItemPlacement(
                    index: item.index,
                    size: item.size,
                    origin: CGPoint(x: item.x, y: rowY + yOffset)
                ))
            }
            maxUsedWidth = max(maxUsedWidth, rowX)
            rowItems.removeAll(keepingCapacity: true)
        }

        for (index, subview) in subviews.enumerated() {
            let natural = subview.sizeThatFits(ProposedViewSize(width: limit, height: nil))
            let size = CGSize(width: min(limit, natural.width), height: natural.height)
            let nextX = rowItems.isEmpty ? 0 : (rowX + spacing)
            if !rowItems.isEmpty && nextX + size.width > limit + 0.01 {
                flushRow()
                rowY += rowHeight + spacing
                rowX = 0
                rowHeight = 0
                rowItems.append((index: index, size: size, x: 0))
                rowX = size.width
                rowHeight = size.height
            } else {
                rowItems.append((index: index, size: size, x: nextX))
                rowX = nextX + size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        if !rowItems.isEmpty {
            flushRow()
        }
        let totalHeight = rowY + rowHeight
        return FlowPlan(
            placements: placements,
            totalSize: CGSize(width: maxUsedWidth, height: totalHeight)
        )
    }
}

/// Один выбранный элемент в карточке `.attach-chip`: документ или миниатюра фото/видео.
struct ChipItem: View {
    let chip: ChipRow
    let strings: Strings
    let onRemove: () -> Void

    var body: some View {
        switch chip.media.kind {
        case .file:
            DocumentChipView(chip: chip, strings: strings, onRemove: onRemove)
        case .photo, .video:
            MediaThumbChipView(chip: chip, strings: strings, onRemove: onRemove)
        }
    }

    /// Ярлык доступности чипа: видео — «Видео, <длительность>, <имя>», фото и документ — имя файла.
    static func accessibilityLabel(_ chip: ChipRow, strings: Strings) -> String {
        switch chip.media.kind {
        case .video:
            return MediaRules.videoAccessibilityLabel(
                video: strings.video,
                durationMs: chip.media.durationMs,
                name: chip.fileName
            )
        case .photo, .file:
            return chip.fileName
        }
    }
}

/// Чип документа (`.attach-chip .item`, §1.12):
/// отступы `4 / 8`, фон `#f3f4f8`, скругление `10`, высота `>= 44`, имя `12 pt` `#111827` (`<= 160` с многоточием),
/// крестик «×» `12 pt` `#7c7889` с зоной касания `44×44` внутри trailing-края чипа.
struct DocumentChipView: View {
    let chip: ChipRow
    let strings: Strings
    let onRemove: () -> Void

    private var cappedNameWidth: CGFloat {
        let font = UIFont.systemFont(ofSize: AttachChips.docFontSize)
        let natural = ceil((chip.fileName as NSString).size(withAttributes: [.font: font]).width)
        return min(AttachChips.docNameMaxWidth, max(1, natural))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(alignment: .center, spacing: AttachChips.docInnerGap) {
                Text(chip.fileName)
                    .font(.system(size: AttachChips.docFontSize))
                    .foregroundColor(Theme.chipText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: cappedNameWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                // Резервируем место под визуальный «×»; сам глиф и касание 44×44 — на кнопке у trailing-края
                Text("×")
                    .font(.system(size: AttachChips.docRemoveFontSize))
                    .foregroundColor(.clear)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, AttachChips.docPaddingVertical)
            .padding(.horizontal, AttachChips.docPaddingHorizontal)
            .frame(minWidth: Theme.minHitTarget, minHeight: AttachChips.docMinHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: AttachChips.docRadius)
                    .fill(Theme.docChipBg)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ChipItem.accessibilityLabel(chip, strings: strings))

            Button(action: onRemove) {
                Text("×")
                    .font(.system(size: AttachChips.docRemoveFontSize))
                    .foregroundColor(Theme.chipClose)
                    .padding(.trailing, AttachChips.docPaddingHorizontal)
                    .frame(width: Theme.minHitTarget, height: Theme.minHitTarget, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strings.attachRemove)
            #if DEBUG
            .reportChipFrame(id: chip.id, part: .removeZone)
            #endif
        }
        #if DEBUG
        .reportChipFrame(id: chip.id, part: .tile)
        #endif
    }
}

/// Миниатюра фото или видео (`.attach-chip .item.thumb`, §1.12):
/// `44×44`, скругление `10`, `aspectFill` с обрезкой; в углу `topTrailing` со сдвигом `−5` круг `18×18` `#111827`
/// с белым «×» `10 pt` и зоной касания `44×44`.
struct MediaThumbChipView: View {
    let chip: ChipRow
    let strings: Strings
    let onRemove: () -> Void

    private var isVideo: Bool { chip.media.kind == .video }

    private var fallbackBg: Color {
        if isVideo && chip.media.tile == nil {
            return Theme.color(hex: Theme.videoCoverBackgroundHex)!
        }
        return Theme.docChipBg
    }

    var body: some View {
        ZStack {
            fallbackBg
            if let tile = chip.media.tile {
                Image(uiImage: tile)
                    .resizable()
                    .scaledToFill()
                    .frame(width: AttachChips.thumbSize, height: AttachChips.thumbSize)
                    .clipped()
            } else if isVideo {
                PlayBadge(size: AttachChips.fallbackGlyphSize)
            } else {
                ImageGlyph()
                    .stroke(Theme.composerIcon, style: Theme.glyphStroke)
                    .frame(width: AttachChips.fallbackGlyphSize, height: AttachChips.fallbackGlyphSize)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: AttachChips.thumbSize, height: AttachChips.thumbSize)
        .clipShape(RoundedRectangle(cornerRadius: AttachChips.thumbRadius))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChipItem.accessibilityLabel(chip, strings: strings))
        .accessibilityAddTraits(.isImage)
        #if DEBUG
        .reportChipFrame(id: chip.id, part: .tile)
        #endif
        .overlay(alignment: .topTrailing) {
            thumbRemoveButton
        }
    }

    private var thumbRemoveButton: some View {
        let shift = AttachChips.thumbRemoveShift
        return Button(action: onRemove) {
            ZStack {
                Circle()
                    .fill(Theme.toastBg)
                Text("×")
                    .font(.system(size: AttachChips.thumbRemoveFontSize, weight: .regular))
                    .foregroundColor(.white)
            }
            .frame(width: AttachChips.thumbRemoveCircleSize, height: AttachChips.thumbRemoveCircleSize)
            #if DEBUG
            .reportChipFrame(id: chip.id, part: .removeCircle)
            #endif
            .frame(width: Theme.minHitTarget, height: Theme.minHitTarget, alignment: .topTrailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(strings.attachRemove)
        #if DEBUG
        .reportChipFrame(id: chip.id, part: .removeZone)
        #endif
        .offset(x: shift, y: -shift)
    }
}

#if DEBUG
struct ChipFrame: Equatable {
    enum Part: Equatable { case content, tile, removeZone, removeCircle }

    static let space = "revback.chips"

    var id: String
    var part: Part
    var rect: CGRect
}

struct ChipFrameKey: PreferenceKey {
    static let defaultValue: [ChipFrame] = []

    static func reduce(value: inout [ChipFrame], nextValue: () -> [ChipFrame]) {
        value += nextValue()
    }
}

private extension View {
    func reportChipFrame(id: String, part: ChipFrame.Part) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(
                key: ChipFrameKey.self,
                value: [ChipFrame(id: id, part: part, rect: g.frame(in: .named(ChipFrame.space)))]
            )
        })
    }
}
#endif

/// «Плей»: круг `rgba(0,0,0,.55)` с белым треугольником (заглушка видео без кадра).
struct PlayBadge: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(Double(Theme.mediaScrimAlpha)))
            PlayGlyph()
                .fill(Color.white)
                .frame(width: size * 0.4, height: size * 0.4)
                .offset(x: size * 0.04)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Треугольник «плей» вершиной в сторону воспроизведения.
struct PlayGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Значок картинки — Feather `image` (`viewBox 0 0 24 24`): заглушка фото без миниатюры.
struct ImageGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var p = Path()
        p.addRoundedRect(in: CGRect(origin: pt(3, 3), size: CGSize(width: 18 * k, height: 18 * k)),
                         cornerSize: CGSize(width: 2 * k, height: 2 * k))
        p.addEllipse(in: CGRect(origin: pt(7, 7), size: CGSize(width: 3 * k, height: 3 * k)))
        p.move(to: pt(21, 15))
        p.addLine(to: pt(16, 10))
        p.addLine(to: pt(5, 21))
        return p
    }
}
