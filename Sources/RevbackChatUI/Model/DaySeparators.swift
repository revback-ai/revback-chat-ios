import Foundation

/// Местная календарная дата сообщения (`month` — 1...12) для группировки по дням (§1.18).
struct DayKey: Equatable, Hashable {
    let year: Int
    let month: Int
    let day: Int

    var baseListKey: String { "day:\(year)-\(month)-\(day)" }
}

/// Элемент ленты с расставленными разделителями дней (§1.18, `widget.js` `syncDays`):
/// плашка `.separator` встаёт перед первым сообщением каждого дня; сообщения без даты плашку не создают.
enum DayFeedEntry<T> {
    case separator(key: String, dayKey: DayKey, label: String)
    case item(T)
}

extension DayFeedEntry: Equatable where T: Equatable {}

/// Форматирование текста плашек дней и их расстановка в ленте (§1.18, §1.23).
enum DaySeparators {

    static func locale(for language: String) -> Locale {
        switch language.lowercased() {
        case let code where code.hasPrefix("en"):
            return Locale(identifier: "en_US")
        case let code where code.hasPrefix("kk"):
            return Locale(identifier: "kk_KZ")
        default:
            return Locale(identifier: "ru_RU")
        }
    }

    static func dayKey(of date: Date, timeZone: TimeZone) -> DayKey {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return DayKey(
            year: comps.year ?? 0,
            month: comps.month ?? 1,
            day: comps.day ?? 1
        )
    }

    /// Текст плашки разделителя дня по коду языка экрана (`"ru"`, `"en"`, `"kk"`), со строками «Сегодня»/«Вчера» из `L10n`.
    static func formatDayLabel(
        sentAt: Date,
        now: Date,
        language: String,
        timeZone: TimeZone = .current
    ) -> String {
        formatDayLabel(
            sentAt: sentAt,
            now: now,
            locale: locale(for: language),
            timeZone: timeZone,
            todayStr: L10n.string(.today, language: language),
            yesterdayStr: L10n.string(.yesterday, language: language)
        )
    }

    /// Текст плашки разделителя дня (§1.18, `widget.js` `dayLabel`):
    /// - сегодня → `todayStr` («Сегодня» / "Today" / «Бүгін»);
    /// - вчера → `yesterdayStr` («Вчера» / "Yesterday" / «Кеше»);
    /// - тот же год → число и месяц словом на языке `locale` (`setLocalizedDateFormatFromTemplate("dMMMM")`);
    /// - другой год → с годом (`"dMMMMy"`).
    static func formatDayLabel(
        sentAt: Date,
        now: Date,
        locale: Locale,
        timeZone: TimeZone,
        todayStr: String,
        yesterdayStr: String
    ) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let sentKey = dayKey(of: sentAt, timeZone: timeZone)
        let nowKey = dayKey(of: now, timeZone: timeZone)
        if sentKey == nowKey { return todayStr }

        if let yesterdayDate = cal.date(byAdding: .day, value: -1, to: now),
           sentKey == dayKey(of: yesterdayDate, timeZone: timeZone) {
            return yesterdayStr
        }

        let withYear = sentKey.year != nowKey.year
        let formatter = DateFormatter()
        formatter.calendar = cal
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(withYear ? "dMMMMy" : "dMMMM")
        return formatter.string(from: sentAt)
    }

    /// Расставляет плашки `.separator` перед первым сообщением каждого местного дня с `today`/`yesterday` из `L10n`.
    static func withDaySeparators<T>(
        items: [T],
        sentAtOf: (T) -> Date?,
        now: Date,
        language: String,
        timeZone: TimeZone = .current
    ) -> [DayFeedEntry<T>] {
        withDaySeparators(
            items: items,
            sentAtOf: sentAtOf,
            now: now,
            locale: locale(for: language),
            timeZone: timeZone,
            todayStr: L10n.string(.today, language: language),
            yesterdayStr: L10n.string(.yesterday, language: language)
        )
    }

    /// Расставляет плашки `.separator` перед первым сообщением каждого местного дня в порядке `items` (§1.18):
    /// - элементы с `sentAtOf(item) == nil` (без даты, приветствие и т. п.) плашку не создают и текущий день не сбивают;
    /// - при удалении последнего сообщения дня плашка этого дня исчезает при следующем вызове;
    /// - ключи `.separator(key:)` уникальны (`"day:YYYY-M-D"`, при повторе дня в немонотонном хвосте — `"day:YYYY-M-D#2"`).
    static func withDaySeparators<T>(
        items: [T],
        sentAtOf: (T) -> Date?,
        now: Date,
        locale: Locale,
        timeZone: TimeZone,
        todayStr: String,
        yesterdayStr: String
    ) -> [DayFeedEntry<T>] {
        guard !items.isEmpty else { return [] }
        var out: [DayFeedEntry<T>] = []
        out.reserveCapacity(items.count + 4)
        var keyCounts: [DayKey: Int] = [:]
        var prevDay: DayKey?

        for item in items {
            if let sentAt = sentAtOf(item) {
                let day = dayKey(of: sentAt, timeZone: timeZone)
                if day != prevDay {
                    prevDay = day
                    let occurrence = (keyCounts[day] ?? 0) + 1
                    keyCounts[day] = occurrence
                    let listKey = occurrence == 1 ? day.baseListKey : "\(day.baseListKey)#\(occurrence)"
                    let label = formatDayLabel(
                        sentAt: sentAt,
                        now: now,
                        locale: locale,
                        timeZone: timeZone,
                        todayStr: todayStr,
                        yesterdayStr: yesterdayStr
                    )
                    out.append(.separator(key: listKey, dayKey: day, label: label))
                }
            }
            out.append(.item(item))
        }
        return out
    }
}
