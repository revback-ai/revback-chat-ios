import Foundation

/// Хранилище черновика поля ввода поверх `UserDefaults` (§1.15, карточка #319 п. 6):
/// - ключ `"ai.revback.chat.draft.<widgetKey>"`;
/// - хранит текст вместе с отпечатком посетителя `visitorId` (`RevbackChat.visitorId`);
/// - пустой текст стирает запись;
/// - `readFor(widgetKey:visitorId:)` при `visitorId == nil` (первые миллисекунды после старта) черновик не отдаёт и не стирает;
/// - при несовпадении `visitorId` (посетитель сменился при закрытом экране) стирает запись и возвращает `nil`;
/// - при совпадении `visitorId` возвращает сохранённый текст;
/// - `clear(widgetKey:)` безусловно стирает запись канала (после отправки и по `ChatEvent.Reset`).
final class DraftStore {

    /// Задержка отложенной записи черновика после ввода: 300 мс (`widget.js` `saveDraftSoon`, §1.15).
    static let saveDelay: TimeInterval = 0.3

    static func key(for widgetKey: String) -> String {
        "ai.revback.chat.draft.\(widgetKey)"
    }

    private struct Record: Codable {
        let visitorId: String
        let text: String
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func write(widgetKey: String?, visitorId: String?, text: String) {
        guard let wk = nonBlank(widgetKey), let visitorId else { return }
        let k = Self.key(for: wk)
        if text.isEmpty {
            defaults.removeObject(forKey: k)
            return
        }
        guard let data = try? JSONEncoder().encode(Record(visitorId: visitorId, text: text)),
              let raw = String(data: data, encoding: .utf8) else {
            return
        }
        defaults.set(raw, forKey: k)
    }

    func readFor(widgetKey: String?, visitorId: String?) -> String? {
        guard let wk = nonBlank(widgetKey), let visitorId else { return nil }
        let k = Self.key(for: wk)
        guard let raw = defaults.string(forKey: k) else { return nil }
        guard let data = raw.data(using: .utf8),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.visitorId == visitorId,
              !record.text.isEmpty else {
            defaults.removeObject(forKey: k)
            return nil
        }
        return record.text
    }

    func clear(widgetKey: String?) {
        guard let wk = nonBlank(widgetKey) else { return }
        defaults.removeObject(forKey: Self.key(for: wk))
    }

    private func nonBlank(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }
}
