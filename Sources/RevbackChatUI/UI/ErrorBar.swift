import SwiftUI

/// §1.2 Полоса «нет связи» (`.offline`):
/// внешние отступы `0 / 16 / 6`, внутренние `7 / 12`, скругление `12`, фон `#fff3dc`,
/// слева точка `7×7` `#e0961a`, зазор `8`, текст `12 pt` `.semibold` `#7a4b00`.
struct OfflineBar: View {
    static let outerHorizontalPadding: CGFloat = 16
    static let outerBottomPadding: CGFloat = 6
    static let innerVerticalPadding: CGFloat = 7
    static let innerHorizontalPadding: CGFloat = 12
    static let cornerRadius: CGFloat = 12
    static let dotSize: CGFloat = 7
    static let gap: CGFloat = 8
    static let fontSize: CGFloat = 12

    let text: String

    var body: some View {
        HStack(alignment: .center, spacing: Self.gap) {
            Circle()
                .fill(Theme.offlineDot)
                .frame(width: Self.dotSize, height: Self.dotSize)
                .accessibilityHidden(true)

            Text(text)
                .font(.system(size: Self.fontSize, weight: .semibold))
                .foregroundColor(Theme.offlineInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Self.innerVerticalPadding)
        .padding(.horizontal, Self.innerHorizontalPadding)
        .background(
            RoundedRectangle(cornerRadius: Self.cornerRadius)
                .fill(Theme.offlineBg)
        )
        .padding(.horizontal, Self.outerHorizontalPadding)
        .padding(.bottom, Self.outerBottomPadding)
    }
}

/// §1.3 Полоса ошибки (`.error`): фон `#fdecea`, текст `#b3261e`, `13 pt`, отступы `8 / 12`.
/// Повтор всех сообщений по тапу убран (§1.3, §1.8).
struct ErrorBar: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: Theme.errorBarFontSize))
            .foregroundColor(Theme.errorText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Theme.errorBarPaddingVertical)
            .padding(.horizontal, Theme.errorBarPaddingHorizontal)
            .background(Theme.errorBackground)
    }
}
