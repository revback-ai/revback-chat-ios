import CoreGraphics
import Foundation

/// Состояние строки под пузырём (§1.8, карточка #319 п. 3, 4):
/// - `.none` — строки нет (например локальное приветствие);
/// - `.timeOnly` — только время (слева у чужих; справа у своих при первой отправке `Sending`);
/// - `.timeWithChecks` — время и две галочки внахлёст `2checks` (`read == false` → серые `#8a9bb0`, `true` → синие `#2f9be8`);
/// - `.sendingRetry` — «Отправляем…», пока идёт повтор (`id in retryingIds` при `Sending`);
/// - `.failedRetry` — «Не отправлено · Повторить» при `Failed`.
enum BubbleSubline: Equatable {
    case none
    case timeOnly(String)
    case timeWithChecks(time: String, read: Bool)
    case sendingRetry
    case failedRetry
}

/// Чистые правила сворачивания длинных ответов (§1.11) и состояния строки/прозрачности пузыря (§1.8).
enum BubbleState {

    /// §1.11: текст чужого неудалённого сообщения длиннее 25 строк сворачивается до 15 строк.
    static let collapseFromLines = 25
    static let collapseToLines = 15

    /// §1.8: прозрачность своего пузыря при `Failed` и во время повтора (`Sending` с `id in retryingIds`).
    static let failedBubbleAlpha: CGFloat = 0.6

    /// Есть ли у пузыря кнопка «Показать полностью» / «Свернуть» (§1.11, `widget.js` `syncCollapseMany`):
    /// только чужие неудалённые пузыри, чья полная раскладка занимает строго больше 25 строк.
    static func isCollapsible(lineCount: Int, isMine: Bool, isDeleted: Bool) -> Bool {
        !isMine && !isDeleted && lineCount > collapseFromLines
    }

    /// Должен ли текст пузыря быть свёрнут до 15 строк (§1.11):
    /// только чужие неудалённые с `lineCount > 25`; развёрнутое (`isExpanded`) никогда не сворачивается обратно.
    static func shouldCollapse(lineCount: Int, isExpanded: Bool, isMine: Bool, isDeleted: Bool) -> Bool {
        !isExpanded && isCollapsible(lineCount: lineCount, isMine: isMine, isDeleted: isDeleted)
    }

    /// Вычисляет строку под пузырём по `message` и набору `retryingIds` (отдельному от `sentHereIds`, §1.8).
    static func subline(
        for message: MessageRow,
        timeZone: TimeZone,
        retryingIds: Set<String> = []
    ) -> BubbleSubline {
        let time = formatHhMm(message.sentAt, timeZone: timeZone)
        if !message.isMine { return .timeOnly(time) }
        switch message.resolvedDeliveryStatus {
        case .failed:
            return .failedRetry
        case .sending:
            return retryingIds.contains(message.id) ? .sendingRetry : .timeOnly(time)
        case .sent:
            return .timeWithChecks(time: time, read: false)
        case .readByOperator:
            return .timeWithChecks(time: time, read: true)
        case .received:
            return .timeOnly(time)
        }
    }

    /// Прозрачность самого пузыря (§1.8, карточка #319 п. 4): `0.6` при `Failed` и во время повтора, иначе `1.0`.
    static func bubbleAlpha(
        for message: MessageRow,
        retryingIds: Set<String> = []
    ) -> CGFloat {
        guard message.isMine else { return 1.0 }
        let status = message.resolvedDeliveryStatus
        let failedOrRetrying = status == .failed || (status == .sending && retryingIds.contains(message.id))
        return failedOrRetrying ? failedBubbleAlpha : 1.0
    }

    /// Очищает `retryingIds` от id, чей статус уже ушёл из `Sending` (§1.8: успех, повторный отказ или удаление строки).
    static func pruneRetryingIds(
        _ retryingIds: Set<String>,
        messages: [MessageRow],
        inFlightRetryCalls: Set<String> = []
    ) -> Set<String> {
        guard !retryingIds.isEmpty else { return [] }
        let sendingMineIds = Set(
            messages
                .filter { $0.isMine && $0.resolvedDeliveryStatus == .sending }
                .map(\.id)
        )
        return retryingIds.filter { id in
            inFlightRetryCalls.contains(id) || sendingMineIds.contains(id)
        }
    }

    static func formatHhMm(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

/// Защита от двойного нажатия быстрой кнопки (§1.6, `widget.js` `QUICK_QUEUED`):
/// пока отправка текста кнопки находится в очереди, повторное нажатие той же кнопки второго сообщения не создаёт.
final class QuickReplyGuard {

    private let lock = NSLock()
    private var queued: Set<String> = []

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// `true` — кнопка `text` принята к отправке; `false` — этот текст уже в очереди отправки.
    func tryAcquire(_ text: String) -> Bool {
        withLock { queued.insert(text).inserted }
    }

    /// Снять блокировку кнопки `text` по завершении постановки/отправки.
    func release(_ text: String) {
        withLock { _ = queued.remove(text) }
    }

    /// Сбросить все ожидающие кнопки (`Reset` или закрытие экрана).
    func clear() {
        withLock { queued.removeAll() }
    }

    func isQueued(_ text: String) -> Bool {
        withLock { queued.contains(text) }
    }
}
