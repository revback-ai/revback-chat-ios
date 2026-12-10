import Foundation

/// Строки экрана — внутренняя спецификация UI, §8 и §1.23 плана #319.
/// Выбор языка: `en*` системы → `"en"`, `kk*` → `"kk"`, иначе `"ru"`.
/// Стандартный фолбэк `Bundle.module` тут не годится: он отдал бы ru только для
/// development region, а нужен ru для любого неподдерживаемого языка и для ключей `KK_PENDING`.
enum L10n {

    enum Key: String, CaseIterable {
        case title = "rb_title"
        case placeholder = "rb_placeholder"
        case send = "rb_send"
        case close = "rb_close"
        case notConfigured = "rb_not_configured"
        case attachment = "rb_attachment"
        case deleted = "rb_deleted"
        case attach = "rb_attach"
        case attachRemove = "rb_attach_remove"
        /// Меню скрепки (ui-спека §5 п. 6): «Фото и видео» и «Файл».
        case attachMedia = "rb_attach_media"
        case attachFile = "rb_attach_file"
        case download = "rb_download"
        case attachTooBig = "rb_attach_too_big"
        case attachFailed = "rb_attach_failed"
        case attachLimit = "rb_attach_limit"
        /// Ярлык действия «отменить отправку» у недоставленного пузыря (§12 пп. 40/42).
        case cancelSending = "rb_cancel_sending"
        case offline = "rb_offline"
        case refresh = "rb_refresh"
        /// Сообщение пришло в форме, которой эта версия SDK не знает.
        case unreadable = "rb_unreadable"
        /// Вложение, которое не разобралось.
        case attachmentUnsupported = "rb_attachment_unsupported"
        /// Объявление VoiceOver после прокрутки ленты тремя пальцами («Страница N из M»).
        case pageOf = "rb_page_of"
        /// Ярлык доступности плитки и обложки видео — «Видео, <длительность>, <имя>».
        case video = "rb_video"
        /// Хвост ярлыка доступности плашки, пока файл грузится («IMG_0001.jpg, загружается»).
        case uploading = "rb_uploading"

        // План #319 (§1.5, §1.8, §1.9, §1.11, §1.16, §1.17, §1.18, §1.19, §1.20, §1.21)
        case welcomeDefault = "rb_welcome_default"
        case sent = "rb_sent"
        case read = "rb_read"
        case notSent = "rb_not_sent"
        case retry = "rb_retry"
        case sending = "rb_sending"
        case typing = "rb_typing"
        case typingNamed = "rb_typing_named"
        case typingAssistant = "rb_typing_assistant"
        case showMore = "rb_show_more"
        case showLess = "rb_show_less"
        case copy = "rb_copy"
        case copied = "rb_copied"
        case mic = "rb_mic"
        case micDone = "rb_mic_done"
        case micCancel = "rb_mic_cancel"
        case micTranscribing = "rb_mic_transcribing"
        case micDenied = "rb_mic_denied"
        case micUnheard = "rb_mic_unheard"
        case micFailed = "rb_mic_failed"
        case micTooLong = "rb_mic_too_long"
        case today = "rb_today"
        case yesterday = "rb_yesterday"
        case newMessage = "rb_new_message"
        case loadingEarlier = "rb_loading_earlier"
        case uploadingPercent = "rb_uploading_percent"
        case uploadCancel = "rb_upload_cancel"
    }

    static func languageCode(preferred: [String]) -> String {
        guard let first = preferred.first?.lowercased() else { return "ru" }
        if first.hasPrefix("en") { return "en" }
        if first.hasPrefix("kk") { return "kk" }
        return "ru"
    }

    static let currentLanguage: String = languageCode(preferred: Locale.preferredLanguages)

    private static let missingSentinel = "\u{0000}__RB_MISSING__\u{0000}"

    /// Неизменяемый `let`: словарь собирается один раз лениво, дальше только читается.
    private static let bundles: [String: Bundle] = {
        var map: [String: Bundle] = [:]
        for language in ["ru", "en", "kk"] {
            if let bundle = Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) {
                map[language] = bundle
            }
        }
        return map
    }()

    /// Чтение строки напрямую из `<language>.lproj` без фолбэка на русский (`nil` — ключа в этой локали нет).
    static func directString(_ key: Key, language: String) -> String? {
        guard let bundle = bundles[language] else { return nil }
        let value = bundle.localizedString(forKey: key.rawValue, value: missingSentinel, table: nil)
        return value == missingSentinel ? nil : value
    }

    /// Чтение строки для экрана: если ключ в `language` отсутствует (`KK_PENDING` у `"kk"` или неизвестный язык),
    /// возвращается русская строка из `ru.lproj` (§1.23 п. 4).
    static func string(_ key: Key, language: String) -> String {
        if let direct = directString(key, language: language) {
            return direct
        }
        if language != "ru", let fallbackRu = directString(key, language: "ru") {
            return fallbackRu
        }
        return key.rawValue
    }

    static func t(_ key: Key) -> String { string(key, language: currentLanguage) }

    /// «Файлов в одном сообщении — не больше N» (§1.23).
    static func attachLimit(
        maxCount: Int = ChatUiState.maxAttachmentsPerMessage,
        language: String = currentLanguage
    ) -> String {
        String(format: string(.attachLimit, language: language), maxCount)
    }

    /// «{name} печатает…» (§1.9).
    static func typingNamed(_ name: String, language: String = currentLanguage) -> String {
        String(format: string(.typingNamed, language: language), name)
    }

    /// «Загружается {n} %» (§1.21).
    static func uploadingPercent(_ percent: Int, language: String = currentLanguage) -> String {
        String(format: string(.uploadingPercent, language: language), percent)
    }

    /// «Страница N из M» для `UIAccessibility.post(.pageScrolled, …)`.
    static func pageAnnouncement(page: Int, of count: Int, language: String = currentLanguage) -> String {
        String(format: string(.pageOf, language: language), page, count)
    }

    /// Полный снимок строк — передаётся в чистый маппер `ChatUiState.make(_:)`.
    static func strings(language: String = currentLanguage) -> Strings {
        Strings(
            title: string(.title, language: language),
            placeholder: string(.placeholder, language: language),
            send: string(.send, language: language),
            close: string(.close, language: language),
            notConfigured: string(.notConfigured, language: language),
            attachment: string(.attachment, language: language),
            deleted: string(.deleted, language: language),
            attach: string(.attach, language: language),
            attachRemove: string(.attachRemove, language: language),
            attachMedia: string(.attachMedia, language: language),
            attachFile: string(.attachFile, language: language),
            attachTooBig: string(.attachTooBig, language: language),
            attachFailed: string(.attachFailed, language: language),
            attachLimit: attachLimit(maxCount: ChatUiState.maxAttachmentsPerMessage, language: language),
            cancelSending: string(.cancelSending, language: language),
            offline: string(.offline, language: language),
            refresh: string(.refresh, language: language),
            unreadable: string(.unreadable, language: language),
            attachmentUnsupported: string(.attachmentUnsupported, language: language),
            video: string(.video, language: language),
            uploading: string(.uploading, language: language),
            welcomeDefault: string(.welcomeDefault, language: language),
            sent: string(.sent, language: language),
            read: string(.read, language: language),
            notSent: string(.notSent, language: language),
            retry: string(.retry, language: language),
            sending: string(.sending, language: language),
            typing: string(.typing, language: language),
            typingNamed: string(.typingNamed, language: language),
            typingAssistant: string(.typingAssistant, language: language),
            showMore: string(.showMore, language: language),
            showLess: string(.showLess, language: language),
            copy: string(.copy, language: language),
            copied: string(.copied, language: language),
            mic: string(.mic, language: language),
            micDone: string(.micDone, language: language),
            micCancel: string(.micCancel, language: language),
            micTranscribing: string(.micTranscribing, language: language),
            micDenied: string(.micDenied, language: language),
            micUnheard: string(.micUnheard, language: language),
            micFailed: string(.micFailed, language: language),
            micTooLong: string(.micTooLong, language: language),
            today: string(.today, language: language),
            yesterday: string(.yesterday, language: language),
            newMessage: string(.newMessage, language: language),
            loadingEarlier: string(.loadingEarlier, language: language),
            uploadingPercent: string(.uploadingPercent, language: language),
            uploadCancel: string(.uploadCancel, language: language)
        )
    }
}

/// Снимок строк для чистой функции маппинга.
struct Strings: Equatable {
    var title: String
    var placeholder: String
    var send: String
    var close: String
    var notConfigured: String
    var attachment: String
    var deleted: String
    var attach: String
    var attachRemove: String
    /// Пункты меню скрепки (§5 п. 6).
    var attachMedia: String
    var attachFile: String
    var attachTooBig: String
    var attachFailed: String
    var attachLimit: String
    var cancelSending: String
    var offline: String
    var refresh: String
    /// Подпись нечитаемого сообщения.
    var unreadable: String
    /// Подпись вложения-заглушки.
    var attachmentUnsupported: String
    /// Ярлык доступности видео.
    var video: String
    /// Хвост ярлыка доступности плашки, пока файл грузится.
    var uploading: String = ""

    // План #319
    var welcomeDefault: String = ""
    var sent: String = ""
    var read: String = ""
    var notSent: String = ""
    var retry: String = ""
    var sending: String = ""
    var typing: String = ""
    var typingNamed: String = ""
    var typingAssistant: String = ""
    var showMore: String = ""
    var showLess: String = ""
    var copy: String = ""
    var copied: String = ""
    var mic: String = ""
    var micDone: String = ""
    var micCancel: String = ""
    var micTranscribing: String = ""
    var micDenied: String = ""
    var micUnheard: String = ""
    var micFailed: String = ""
    var micTooLong: String = ""
    var today: String = ""
    var yesterday: String = ""
    var newMessage: String = ""
    var loadingEarlier: String = ""
    var uploadingPercent: String = ""
    var uploadCancel: String = ""
}
