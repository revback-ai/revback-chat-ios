import SwiftUI
import UIKit

/// §§1.4–1.6, 1.9, 1.18–1.20: лента чата на перевёрнутой `UITableView` (`InvertedTableView`),
/// фон `#ffffff` (`Theme.panelBg`), отступы `8 / 18 / 14`, зазор `10`.
/// Пока элементов меньше экрана, они прижаты к низу у поля ввода (индекс `0` перевёрнутой таблицы).
struct MessageList: View {
    let state: ChatUiState
    @ObservedObject var model: ChatModel
    @Binding var preview: FilePreviewItem?
    var animatesScrollToEnd: Bool = true
    var onScrollToEndDecided: (() -> Void)? = nil
    var onTopTouch: (() -> Void)? = nil
    var onNewMessagePillChange: ((Bool) -> Void)? = nil
    var externalLink: MessageListLink? = nil

    @State private var internalLink = MessageListLink()

    private var activeLink: MessageListLink {
        externalLink ?? internalLink
    }

    var body: some View {
        let binding = $preview
        let link = activeLink
        MessageTableRepresentable(
            input: MessageListInput(
                rows: state.rows,
                headerColorHex: state.headerColorHex,
                strings: state.strings,
                hasMore: state.hasMore,
                loadMoreFinished: model.loadMoreFinished,
                reconnects: model.reconnects,
                model: model,
                openPreview: { item in DispatchQueue.main.async { binding.wrappedValue = item } },
                animatesScrollToEnd: animatesScrollToEnd,
                onScrollToEndDecided: onScrollToEndDecided,
                onTopTouch: onTopTouch,
                isLoadingMore: state.isLoadingMore,
                welcome: state.welcome,
                operatorTyping: state.operatorTyping,
                language: state.language,
                timeZone: state.timeZone,
                onNewMessagePillChange: onNewMessagePillChange
            ),
            link: link
        )
        .background(Theme.panelBg)
        .onAppear { link.coordinator?.screenShown() }
    }
}

/// Слабая ссылка `MessageList` / `RevbackChatView` → координатор его таблицы.
final class MessageListLink {
    weak var coordinator: MessageTableCoordinator?

    func scrollToBottomFromNewMessagePill() {
        coordinator?.scrollToBottomFromNewMessagePill()
    }
}

/// Обёртка таблицы. Контейнер без трансформа (ему `UIViewRepresentable` ставит `frame`), таблица и
/// прокси статус-бара — внутри (`MessageListContainerView`).
struct MessageTableRepresentable: UIViewRepresentable {
    let input: MessageListInput
    let link: MessageListLink

    func makeUIView(context: Context) -> MessageListContainerView {
        let container = MessageListContainerView(orientation: .inverted)
        let coordinator = MessageTableCoordinator(table: container.table)
        container.table.host = coordinator
        context.coordinator.list = coordinator
        link.coordinator = coordinator
        return container
    }

    func updateUIView(_ container: MessageListContainerView, context: Context) {
        link.coordinator = context.coordinator.list
        context.coordinator.list?.update(input: input)
    }

    func makeCoordinator() -> Holder { Holder() }

    final class Holder {
        var list: MessageTableCoordinator?
    }
}
