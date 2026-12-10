import CoreGraphics
import Foundation

/// Один файл внутри локального неотправленного пузыря (§1.21).
struct PendingUploadItemState: Equatable {
    var itemId: String
    var fileName: String?
    var mime: String
    var localUri: String?
    var media: ChipMedia
    var width: Int?
    var height: Int?
    var durationMs: Int64?
    var hasThumbnail: Bool
    var progressPercent: Int = 0
    var uploaded: Bool = false
    var failed: Bool = false
}

/// Локальный свой пузырь до (или во время) передачи в `backend.send` (§1.21).
struct PendingBubbleState: Equatable {
    var localId: String
    var text: String?
    var createdAt: Date
    var items: [PendingUploadItemState]
    var failed: Bool = false
    var retrying: Bool = false
    /// Не-`nil`, когда `backend.send` уже вернул `coreId`, но снимок `messages` ядра его ещё не принёс.
    var acceptedCoreId: String? = nil
}

/// Состояние приветствия и быстрых кнопок на пустой ленте (§1.5, §1.6, `.intro` + `.quick`).
struct WelcomeUiState: Equatable {
    /// Порог длины приветствия (§1.5, `widget.js` `WELCOME_LONG`): строго больше 60 знаков → кегль 17 вместо 25.
    static let longThreshold = 60

    var text: String
    var isDefaultText: Bool
    var isLong: Bool
    var quickReplies: [String]
}

/// Состояние пузыря «печатает» оператора / ассистента (§1.9, `.typing`).
/// Имя `senderName` показывается над точками ТОЛЬКО для `.agent` (включая `Sender.Other`, смаппленный в `.agent`)
/// с непустым именем; у `.assistant`, `.system`, `.unknown` и `nil` подписи над точками нет (`widget.js` `showOperatorTyping`).
struct OperatorTypingUiState: Equatable {
    var senderName: String?
    var accessibilityLabel: String

    static func make(from row: OperatorTypingRow, strings: Strings) -> OperatorTypingUiState {
        switch row.sender {
        case .assistant:
            return OperatorTypingUiState(senderName: nil, accessibilityLabel: strings.typingAssistant)
        case .agent(let name):
            let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty {
                return OperatorTypingUiState(
                    senderName: trimmed,
                    accessibilityLabel: String(format: strings.typingNamed, trimmed)
                )
            }
            return OperatorTypingUiState(senderName: nil, accessibilityLabel: strings.typing)
        case .mine, .system, .unknown, .none:
            return OperatorTypingUiState(senderName: nil, accessibilityLabel: strings.typing)
        }
    }
}

/// Состояние диктовки микрофона в композере (§1.17, `.compose.voice` / `.compose.transcribing`).
enum VoiceUiState: Equatable {
    /// Ждём ответа системного запроса разрешения на микрофон: повторное нажатие игнорируется.
    case awaitingPermission
    /// Идёт запись голоса (`0..120` с): таймер обновляется каждую секунду, кнопки «✕» и «Готово».
    case recording(elapsedSeconds: Int)
    /// Идёт расшифровка записи на сервере: таймер замёрз на последнем значении, «Готово» скрыто, «✕» отменяет.
    case transcribing(elapsedSeconds: Int)

    var elapsedSeconds: Int? {
        switch self {
        case .awaitingPermission: return nil
        case .recording(let sec), .transcribing(let sec): return sec
        }
    }

    var formattedTime: String? {
        elapsedSeconds.map(VoiceConfig.formatTimer(_:))
    }
}

/// Плашка тоста поверх ленты (§1.16 «Скопировано» на `1.0 с`, §1.17 ошибки микрофона на `3.0 с`).
struct ToastUiState: Equatable {
    static let shortDuration: TimeInterval = 1.0
    static let longDuration: TimeInterval = 3.0

    var id: Int
    var message: String
    var duration: TimeInterval
}

/// Вход чистой функции маппинга: снимок всего, что влияет на экран.
struct ChatUiInput: Equatable {
    var messages: [MessageRow]
    var state: ConversationStateRow
    var connection: ConnectionRow
    var branding: BrandingRow?
    var hasMore: Bool
    var draft: String
    var chips: [ChipRow]
    var transientError: TransientError?
    /// §1.2 / §6 строка 124: `Connecting` держится дольше 3 с (или идёт сразу после `Offline`).
    var connectingOverdue: Bool
    var timeZone: TimeZone
    var strings: Strings
    var language: String = "ru"
    /// §12 п. 73: id строк, отправленных (или повторённых) с этого экрана (`ChatModel.sentHereIds`).
    var sentHereIds: Set<String> = []
    /// §1.8: отдельный от `sentHereIds` набор id сообщений ядра, для которых нажали «Повторить».
    var retryingIds: Set<String> = []
    /// §1.9: состояние индикатора «оператор печатает».
    var operatorTyping: OperatorTypingRow? = nil
    /// §1.16: выбранный касанием чужой пузырь, у которого показана внешняя кнопка «Копировать».
    var activeCopyMessageId: String? = nil
    /// §1.16, §1.17: активная плашка тоста.
    var toast: ToastUiState? = nil
    /// §1.17: объявлен ли `NSMicrophoneUsageDescription` в `Info.plist` хоста.
    var hostHasMicUsageDescription: Bool = false
    /// §1.17: состояние диктовки микрофона; `nil` — обычное поле ввода.
    var voiceState: VoiceUiState? = nil
    /// §1.17: счётчик программных переносов курсора в конец поля (после вставки диктовки).
    var draftCursorAtEndTick: Int = 0
    /// §1.20: идёт подгрузка более ранних сообщений (`loadMore()`).
    var loadingMore: Bool = false
    /// §1.21: локальные свои пузыри с загружающимися файлами (или ожидающие очереди `turn`).
    var pendingBubbles: [PendingBubbleState] = []
    /// §1.21: таблица `coreMessageId -> localId` для сохранения ключа строки в `InvertedTableView` без мигания.
    var coreIdToLocalKey: [String: String] = [:]
}

/// Строка ленты — пузырь сообщения ядра или локальный пузырь с загружающимися файлами (§1.7, §1.8, §1.10, §1.16, §1.18, §1.21).
struct BubbleRow: Equatable, Identifiable {
    /// Ключ строки в diffable data source (`localId` для локальных и унаследовавших его сообщений ядра, иначе `Message.id`).
    var id: String
    var isMine: Bool
    /// Текст к показу; у удалённого подменён на «Сообщение удалено», у нечитаемого — на «Не удалось отобразить сообщение».
    var text: String?
    var deleted: Bool
    /// §1.7: только у чужих с `Agent`/`Assistant`/`Other`, только непустое имя.
    var senderName: String?
    var time: String?
    var failed: Bool
    var attachments: [AttachmentRow]
    var isWelcome: Bool = false
    var unreadable: Bool = false
    /// Своя, отправленная с этого устройства: id из возврата `send()`/`retry` этого экрана (§12 п. 73) или статус очереди.
    var sentHere: Bool = false
    /// Настоящий `Message.id` ядра (`nil` у ещё не отправленного локального пузыря с файлами §1.21).
    var messageId: String? = nil
    /// Локальный id неотправленного пузыря с файлами (§1.21); `nil` у обычного сообщения ядра.
    var localId: String? = nil
    /// Исходный `Message.text` ядра для копирования (§1.16: копируется именно он, а НЕ `formatted.text`).
    var rawText: String? = nil
    /// Строка под пузырём (§1.8): время, время с `2checks`, «Отправляем…» или «Не отправлено · Повторить».
    var subline: BubbleSubline = .none
    /// Прозрачность самого пузыря (§1.8): `0.6` при `Failed` и во время повтора, иначе `1.0`.
    var alpha: CGFloat = 1.0
    /// Оформление текста и ссылки для чужих неудалённых сообщений (§1.10).
    var formatted: FormattedRow? = nil
    /// Время сообщения для разделителей дней (§1.18).
    var sentAt: Date? = nil
    /// Доступна ли у пузыря кнопка «Копировать» (§1.16: только чужие неудалённые с непустым `Message.text`).
    var canCopy: Bool = false
    /// Показана ли сейчас кнопка «Копировать» у этого пузыря по касанию (§1.16).
    var copyVisible: Bool = false

    /// Строка под пузырём к отрисовке (§1.8). У строк из `ChatUiState.make` берётся `subline` напрямую;
    /// фолбэк из `failed`/`time` поддерживает прямые тестовые фикстуры `BubbleRow`.
    var effectiveSubline: BubbleSubline {
        if subline != .none { return subline }
        if isWelcome { return .none }
        if isMine && failed { return .failedRetry }
        if let time, !time.isEmpty {
            return .timeOnly(time)
        }
        return .none
    }

    /// Прозрачность тела пузыря (§1.8: `0.6` при `Failed` и во время повтора, иначе `1.0`).
    var effectiveAlpha: CGFloat {
        if alpha != 1.0 { return alpha }
        if isMine && failed { return BubbleState.failedBubbleAlpha }
        return 1.0
    }
}

/// Готовый снимок экрана. Вьюхи не знают ни про ядро, ни про правила — только про это.
struct ChatUiState: Equatable {

    enum Mode: Equatable {
        /// Лента пузырей.
        case list
        /// Пустая беседа (приветствие и быстрые кнопки в `welcome`).
        case empty
        /// «Чат временно недоступен» с кнопкой «Обновить».
        case unavailable
    }

    var headerColorHex: String
    var headerTitle: String
    var logoUrl: String?
    /// §1.2: отдельная жёлтая полоса «Нет соединения» (`.offline`).
    var offlineVisible: Bool = false
    /// §1.3: полоса ошибки (только недоступность чата и отказы вложений; полоса «Не доставлено» убрана).
    var errorBar: String?
    var mode: Mode
    var rows: [BubbleRow]
    /// §1.5, §1.6: приветствие и быстрые кнопки на пустой ленте; `nil`, когда есть сообщения или чат недоступен.
    var welcome: WelcomeUiState? = nil
    /// §1.9: пузырь «печатает» в самом низу ленты.
    var operatorTyping: OperatorTypingUiState? = nil
    var composerVisible: Bool
    var attachVisible: Bool
    /// §1.13: есть хотя бы один выбранный чип → глиф скрепки красится в `primary`.
    var attachActive: Bool = false
    /// §1.17: кнопка микрофона видна (`composerVisible && branding.voiceInput && hostHasMicUsageDescription`).
    var micVisible: Bool = false
    /// §1.17: состояние диктовки микрофона; `nil` — обычное поле ввода.
    var voiceState: VoiceUiState? = nil
    var sendEnabled: Bool
    var refreshVisible: Bool
    var refreshColorHex: String
    var draft: String = ""
    /// §1.17: счётчик переносов курсора в конец поля после вставки диктовки.
    var draftCursorAtEndTick: Int = 0
    var chips: [ChipRow]
    var hasMore: Bool
    /// §1.20: идёт подгрузка более ранних сообщений (`loadMore()`).
    var isLoadingMore: Bool = false
    /// §1.16: id чужого сообщения с показанной внешней кнопкой «Копировать».
    var activeCopyMessageId: String? = nil
    /// §1.16, §1.17: плашка тоста («Скопировано» 1 с / ошибки микрофона 3 с).
    var toast: ToastUiState? = nil
    var language: String = "ru"
    var timeZone: TimeZone = .current
    var strings: Strings

    var awaitingMicPermission: Bool {
        voiceState == .awaitingPermission
    }

    /// §5 п. 6 и §4 строка 103: `MAX_MESSAGE_ATTACHMENTS = 10` (`widget.js:72`).
    static let maxAttachmentsPerMessage = 10

    /// §6 строка 123 + §12 п. 41: терминальные причины беседы — общий с Android набор (`TERMINAL_REASONS`).
    static let terminalReasons: Set<String> = ["widget_not_found", "not_configured"]

    /// Идентификатор не-сообщения в тестах геометрии ленты (`ListScrollStateTests`, `AutoScrollRuleTests`).
    static let welcomeRowId = "__revback_welcome__"

    static func make(_ input: ChatUiInput) -> ChatUiState {
        let s = input.strings

        // --- брендинг (§1.1, §7) ---
        let primaryHex: String? = input.branding
            .flatMap { $0.primaryColor }
            .flatMap { Theme.normalizedHex($0) }
        let headerColorHex = primaryHex ?? Theme.neutralHeaderHex
        let brandTitle = input.branding?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let headerTitle = (brandTitle?.isEmpty == false) ? brandTitle! : s.title
        let logoUrl = nonBlank(input.branding?.logoUrl)

        // --- терминальные отказы (§6 строка 123) ---
        let terminalReason: Bool = {
            if case .failed(let reason) = input.state { return terminalReasons.contains(reason) }
            return false
        }()
        let connectionTerminal: Bool = {
            if case .failed = input.connection { return true }
            return false
        }()
        let unavailable = terminalReason || connectionTerminal

        let coreIds = Set(input.messages.map(\.id))
        let visiblePending = input.pendingBubbles.filter { pending in
            guard let acceptedId = pending.acceptedCoreId else { return true }
            return !coreIds.contains(acceptedId)
        }

        let feedEmpty = input.messages.isEmpty && visiblePending.isEmpty
        let otherFailureOnEmptyFeed: Bool = {
            guard !unavailable, case .failed = input.state else { return false }
            return feedEmpty
        }()

        let effectiveCopyId: String? = {
            guard let targetId = input.activeCopyMessageId else { return nil }
            return input.messages.contains(where: { $0.id == targetId && $0.isCopyEligible }) ? targetId : nil
        }()

        // --- лента (§1.7, §1.8, §1.10, §1.16, §1.21) ---
        var rows: [BubbleRow] = []
        if !unavailable {
            let formatter = timeFormatter(input.timeZone)
            rows.reserveCapacity(input.messages.count + visiblePending.count)
            for m in input.messages {
                let rowKey = input.coreIdToLocalKey[m.id] ?? m.id
                let failedOwn = m.isMine && m.resolvedDeliveryStatus == .failed
                let eligibleForCopy = m.isCopyEligible
                rows.append(BubbleRow(
                    id: rowKey,
                    isMine: m.isMine,
                    text: m.deleted ? s.deleted : (m.unreadable ? s.unreadable : m.text),
                    deleted: m.deleted,
                    senderName: senderCaption(m.sender),
                    time: failedOwn ? nil : formatter.string(from: m.sentAt),
                    failed: failedOwn,
                    attachments: m.deleted ? [] : m.attachments,
                    isWelcome: false,
                    unreadable: m.unreadable,
                    sentHere: m.isMine && (input.sentHereIds.contains(m.id) || m.sentHere),
                    messageId: m.id,
                    localId: nil,
                    rawText: m.deleted ? nil : m.text,
                    subline: BubbleState.subline(for: m, timeZone: input.timeZone, retryingIds: input.retryingIds),
                    alpha: BubbleState.bubbleAlpha(for: m, retryingIds: input.retryingIds),
                    formatted: (!m.isMine && !m.deleted) ? m.formatted : nil,
                    sentAt: m.sentAt,
                    canCopy: eligibleForCopy,
                    copyVisible: eligibleForCopy && m.id == effectiveCopyId
                ))
            }
            for pending in visiblePending {
                rows.append(makePendingRow(pending, formatter: formatter))
            }
        }

        // --- режим экрана ---
        let mode: Mode = unavailable ? .unavailable : (rows.isEmpty ? .empty : .list)

        // --- §1.2: отдельная полоса «Нет соединения» (без «Снова в сети») ---
        let offlineVisible = !unavailable && (
            input.connection == .offline ||
            (input.connection == .connecting && input.connectingOverdue)
        )

        // --- §1.3: полоса ошибки — только недоступность чата и отказы вложений (полосы «Не доставлено» нет) ---
        var errorBar: String?
        if unavailable {
            errorBar = s.notConfigured
        } else if let t = input.transientError {
            switch t {
            case .tooBig: errorBar = s.attachTooBig
            case .attachFailed: errorBar = s.attachFailed
            case .limit: errorBar = s.attachLimit
            }
        } else if otherFailureOnEmptyFeed {
            errorBar = s.notConfigured
        }

        // --- §1.5, §1.6: приветствие и быстрые кнопки на пустой ленте ---
        let welcome: WelcomeUiState? = {
            guard !unavailable, !otherFailureOnEmptyFeed, feedEmpty else { return nil }
            let custom = nonBlank(input.branding?.welcomeText)
            let resolvedText = custom ?? s.welcomeDefault
            return WelcomeUiState(
                text: resolvedText,
                isDefaultText: custom == nil,
                isLong: resolvedText.count > WelcomeUiState.longThreshold,
                quickReplies: input.branding?.quickReplies ?? []
            )
        }()

        // --- §1.9: «печатает» оператора ---
        let typingUi: OperatorTypingUiState? = {
            guard !unavailable, let typing = input.operatorTyping else { return nil }
            return OperatorTypingUiState.make(from: typing, strings: s)
        }()

        // --- композер (§1.13, §1.17, §1.21) ---
        let composerVisible = !unavailable
        let attachmentsEnabled = input.branding?.attachmentsEnabled ?? true
        let hasText = !input.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let sendEnabled = composerVisible && (hasText || !input.chips.isEmpty)
        let micVisible = composerVisible &&
            input.branding?.voiceInput == true &&
            input.hostHasMicUsageDescription

        return ChatUiState(
            headerColorHex: headerColorHex,
            headerTitle: headerTitle,
            logoUrl: logoUrl,
            offlineVisible: offlineVisible,
            errorBar: errorBar,
            mode: mode,
            rows: rows,
            welcome: welcome,
            operatorTyping: typingUi,
            composerVisible: composerVisible,
            attachVisible: composerVisible && attachmentsEnabled,
            attachActive: !input.chips.isEmpty,
            micVisible: micVisible,
            voiceState: composerVisible ? input.voiceState : nil,
            sendEnabled: sendEnabled,
            refreshVisible: unavailable,
            refreshColorHex: headerColorHex,
            draft: input.draft,
            draftCursorAtEndTick: input.draftCursorAtEndTick,
            chips: input.chips,
            hasMore: input.hasMore && !unavailable,
            isLoadingMore: input.loadingMore && !unavailable,
            activeCopyMessageId: unavailable ? nil : effectiveCopyId,
            toast: input.toast,
            language: input.language,
            timeZone: input.timeZone,
            strings: s
        )
    }

    private static func makePendingRow(_ pending: PendingBubbleState, formatter: DateFormatter) -> BubbleRow {
        let formattedTime = formatter.string(from: pending.createdAt)
        let subline: BubbleSubline
        if pending.failed {
            subline = .failedRetry
        } else if pending.retrying {
            subline = .sendingRetry
        } else {
            subline = .timeOnly(formattedTime)
        }
        let alpha: CGFloat = (pending.failed || pending.retrying) ? BubbleState.failedBubbleAlpha : 1.0
        let attachments = pending.items.enumerated().map { idx, item -> AttachmentRow in
            let kind: AttachmentDisplayKind
            if item.media.kind == .photo {
                kind = .photo
            } else if item.media.kind == .video || MediaRules.isVideo(kindWire: "", mime: item.mime) {
                kind = .video
            } else {
                kind = .file
            }
            let plate: UploadPlateUiState?
            if item.uploaded {
                plate = nil
            } else if item.failed {
                plate = .failed(localMessageId: pending.localId, itemId: item.itemId)
            } else {
                plate = .uploading(
                    localMessageId: pending.localId,
                    itemId: item.itemId,
                    progressPercent: item.progressPercent
                )
            }
            return AttachmentRow(
                index: Int32(idx),
                kind: kind,
                fileName: nonBlank(item.fileName),
                localUri: item.localUri,
                unsupported: false,
                mime: item.mime,
                hasThumbnail: item.hasThumbnail,
                durationMs: item.durationMs,
                width: item.width,
                height: item.height,
                onServer: false,
                uploadPlate: plate,
                previewTile: item.media.tile
            )
        }
        let cleanText = nonBlank(pending.text)
        return BubbleRow(
            id: pending.localId,
            isMine: true,
            text: cleanText,
            deleted: false,
            senderName: nil,
            time: pending.failed ? nil : formattedTime,
            failed: pending.failed,
            attachments: attachments,
            isWelcome: false,
            unreadable: false,
            sentHere: true,
            messageId: pending.acceptedCoreId,
            localId: pending.localId,
            rawText: cleanText,
            subline: subline,
            alpha: alpha,
            formatted: nil,
            sentAt: pending.createdAt,
            canCopy: false,
            copyVisible: false
        )
    }

    private static func senderCaption(_ sender: SenderRow) -> String? {
        switch sender {
        case .agent(let name), .assistant(let name):
            return nonBlank(name)
        case .mine, .system, .unknown:
            return nil
        }
    }

    private static func nonBlank(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static var formatters: [String: DateFormatter] = [:]

    private static func timeFormatter(_ tz: TimeZone) -> DateFormatter {
        if let cached = formatters[tz.identifier] { return cached }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "HH:mm"
        formatters[tz.identifier] = f
        return f
    }
}
