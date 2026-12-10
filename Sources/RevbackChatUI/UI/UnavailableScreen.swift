import SwiftUI

/// §1.14, §2 Экран «Чат временно недоступен»: лента пустая без приветствия, композера нет,
/// кнопка «Обновить» 34 pt, радиус 10, фон цвета клиента (или `#6b7280`), текст `Theme.onPrimary(hex:)` 14 pt.
struct UnavailableScreen: View {
    let state: ChatUiState
    let onRefresh: () -> Void

    private var buttonColor: Color {
        Theme.color(hex: state.refreshColorHex) ?? Theme.neutralHeader
    }

    private var buttonTextColor: Color {
        Theme.onPrimary(hex: state.refreshColorHex)
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onRefresh) {
                Text(state.strings.refresh)
                    .font(.system(size: Theme.refreshButtonFontSize))
                    .foregroundColor(buttonTextColor)
                    .padding(.horizontal, Theme.refreshButtonPaddingHorizontal)
                    .frame(height: Theme.refreshButtonHeight)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.refreshButtonRadius).fill(buttonColor)
                    )
                    .frame(minHeight: Theme.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.strings.refresh)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.listPadding)
        .background(Theme.panelBg)
    }
}
