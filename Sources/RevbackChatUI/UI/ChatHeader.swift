import SwiftUI
import UIKit

/// §1.1 Шапка (лёгкий визуал P-290, карточка #319):
/// - фон `#ffffff` (`Theme.panelBg`), без заливки цветом клиента;
/// - отступы: 18 слева, 14 справа, 10 снизу, сверху `topSafeAreaInset + 14` (собственный воздух 14 pt под системной зоной);
/// - ряд по центру вертикально, зазор 10;
/// - кружок логотипа 32×32 без внешнего кольца — ТОЛЬКО если `logoUrl` непуст;
///   подложка и плейсхолдер при загрузке/ошибке — сплошной круг цвета клиента без иконки; без `logoUrl` кружка нет совсем;
/// - заголовок: 18 pt, `.semibold` (600), межбуквенный `-0.27 pt` (`-0.015em`), `#111827`, 1 строка с многоточием;
/// - крестик (если передан `onClose`): визуально круг 36×36 `#f3f4f8` (при нажатии `#e7e9f0`),
///   `Icons.close` 16×16 (`stroke 1.8`) `#5f5b6c` (при нажатии `#111827`), зона касания 44×44.
struct ChatHeader: View {
    static let leadingPadding: CGFloat = 18
    static let trailingPadding: CGFloat = 14
    static let bottomPadding: CGFloat = 10
    static let topPadding: CGFloat = 14
    static let itemGap: CGFloat = 10
    static let logoSize: CGFloat = 32
    static let titleFontSize: CGFloat = 18
    static let titleFontWeight: Font.Weight = .semibold
    static let titleTracking: CGFloat = -0.015 * 18
    static let closeButtonSize: CGFloat = 36
    static let closeIconSize: CGFloat = 16

    let state: ChatUiState
    let onClose: (() -> Void)?

    private var primaryColor: Color {
        Theme.color(hex: state.headerColorHex) ?? Theme.neutralHeader
    }

    private var trimmedLogoUrl: String? {
        guard let raw = state.logoUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    var body: some View {
        HStack(alignment: .center, spacing: Self.itemGap) {
            if let logoString = trimmedLogoUrl {
                HeaderLogoAvatar(urlString: logoString, primaryColor: primaryColor)
            }

            Text(state.headerTitle)
                .font(.system(size: Self.titleFontSize, weight: Self.titleFontWeight))
                .tracking(Self.titleTracking)
                .foregroundColor(Theme.panelInk)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let onClose {
                let overhang = (Theme.minHitTarget - Self.closeButtonSize) / 2
                Button(action: onClose) {
                    EmptyView()
                }
                .buttonStyle(HeaderCloseButtonStyle())
                .accessibilityLabel(state.strings.close)
                .padding(-overhang)
            }
        }
        .padding(.top, Self.topPadding)
        .padding(.bottom, Self.bottomPadding)
        .padding(.leading, Self.leadingPadding)
        .padding(.trailing, Self.trailingPadding)
        .background(Theme.panelBg)
    }
}

/// Стиль мягкой круглой кнопки закрытия в шапке (36×36 внутри зоны касания 44×44).
private struct HeaderCloseButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Circle()
                .fill(configuration.isPressed ? Theme.headerClosePressedBg : Theme.headerCloseBg)
                .frame(width: ChatHeader.closeButtonSize, height: ChatHeader.closeButtonSize)
            SvgIcon(
                d: Icons.close,
                size: ChatHeader.closeIconSize,
                color: configuration.isPressed ? Theme.panelInk : Theme.headerClose,
                strokeWidthInViewBox: Icons.closeStrokeInViewBox
            )
        }
        .frame(width: Theme.minHitTarget, height: Theme.minHitTarget)
        .contentShape(Rectangle())
    }
}

/// Чистый кружок логотипа 32×32 без внешнего кольца.
/// Пока логотип грузится или если он не загрузился — сплошной круг цвета клиента без иконки (§1.1, P-290).
private struct HeaderLogoAvatar: View {
    let urlString: String
    let primaryColor: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(primaryColor)
            if let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                }
                .frame(width: ChatHeader.logoSize, height: ChatHeader.logoSize)
                .clipShape(Circle())
            }
        }
        .frame(width: ChatHeader.logoSize, height: ChatHeader.logoSize)
        .accessibilityHidden(true)
    }
}
