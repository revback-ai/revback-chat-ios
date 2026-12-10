import Combine
import Foundation
import UIKit

/// Состояние экрана: получает снимки от `ChatBackend`, держит локальное (черновик, чипы, очередь загрузок в пузырях,
/// повторы, копирование, тосты, диктовку, таймеры) и на каждом изменении пересобирает `ChatUiState`
/// чистой функцией `ChatUiState.make(_:)`.
///
/// КОНТРАКТ: все методы зовутся с главного потока. `LiveChatBackend` диспетчеризует туда
/// колбэки ядра сам (README «Известные ограничения»: делегат приходит НЕ с main).
final class ChatModel: ObservableObject, ChatBackendObserver {

    // MARK: константы поведения (§5, §6, §1.2–§1.24)

    /// §1.2 / §6 строка 124: `Connecting` дольше 3 с — «Нет соединения».
    static let connectingGrace: TimeInterval = 3
    /// §1.3 / §6 строка 126: полоса отказа вложения снимается через 4 с.
    static let transientErrorDuration: TimeInterval = 4
    /// §5 п. 4: дебаунс прочтения 500 мс.
    static let markReadDebounce: TimeInterval = 0.5
    /// §1.15: шаг и число попыток дождаться `visitorId` в первые мс после холодного старта.
    static let visitorPollInterval: TimeInterval = 0.05
    static let visitorPollAttempts = 80

    static let defaultCopyToPasteboard: (String) -> Bool = { text in
        UIPasteboard.general.string = text
        return true
    }

    // MARK: внутренние типы очереди доставки (§1.21) и диктовки (§1.17)

    private struct DraftOwner: Equatable {
        let widgetKey: String
        let visitorId: String
    }

    private final class TurnGate {
        private(set) var isCompleted: Bool
        private var waiters: [CheckedContinuation<Void, Never>] = []

        init(isCompleted: Bool = true) {
            self.isCompleted = isCompleted
        }

        func wait() async {
            guard !isCompleted else { return }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                if self.isCompleted {
                    cont.resume()
                } else {
                    self.waiters.append(cont)
                }
            }
        }

        func complete() {
            guard !isCompleted else { return }
            isCompleted = true
            let pending = waiters
            waiters.removeAll()
            for cont in pending {
                cont.resume()
            }
        }
    }

    private final class UploadWaiter {
        private var continuation: CheckedContinuation<Result<UploadedAttachment, UploadFailure>, Never>?
        private var earlyResult: Result<UploadedAttachment, UploadFailure>?
        private var resumed = false

        func install(_ cont: CheckedContinuation<Result<UploadedAttachment, UploadFailure>, Never>) {
            if let early = earlyResult {
                earlyResult = nil
                resumed = true
                cont.resume(returning: early)
            } else {
                continuation = cont
            }
        }

        func resume(_ result: Result<UploadedAttachment, UploadFailure>) {
            guard !resumed else { return }
            if let cont = continuation {
                continuation = nil
                resumed = true
                cont.resume(returning: result)
            } else {
                earlyResult = result
            }
        }
    }

    private final class PendingItem {
        let itemId: String
        let file: PickedFile
        var uploadedAttachment: UploadedAttachment?
        var activeUploadId: String?
        var activeWaiter: UploadWaiter?
        var progressPercent: Int = 0
        var failed: Bool = false
        var cancelled: Bool = false

        init(itemId: String, file: PickedFile) {
            self.itemId = itemId
            self.file = file
        }
    }

    private final class PendingSendJob {
        let localId: String
        let text: String
        let createdAt: Date
        let items: [PendingItem]
        var prevTurn: TurnGate?
        var myTurn: TurnGate?

        var delivering: Bool = false
        var deliveryTask: Task<Void, Never>?
        var failed: Bool = false
        var wasRetried: Bool = false
        var dispatchedToBackend: Bool = false
        var accepted: Bool = false
        var acceptedCoreId: String?

        init(localId: String, text: String, createdAt: Date, items: [PendingItem],
             prevTurn: TurnGate?, myTurn: TurnGate?) {
            self.localId = localId
            self.text = text
            self.createdAt = createdAt
            self.items = items
            self.prevTurn = prevTurn
            self.myTurn = myTurn
        }

        func releaseTurn() {
            myTurn?.complete()
            myTurn = nil
            prevTurn = nil
        }
    }

    private final class VoiceSession {
        let recorder: VoiceRecording
        var timerWork: DispatchWorkItem?
        var transcribeTask: Task<Void, Never>?
        var stopping: Bool = false
        var cancelled: Bool = false

        init(recorder: VoiceRecording) {
            self.recorder = recorder
        }
    }

    // MARK: публичное

    @Published private(set) var ui: ChatUiState
    /// Счётчик завершённых подгрузок истории (успешных и нет).
    @Published private(set) var loadMoreFinished = 0
    /// Счётчик возвратов связи (паритет Android `ChatViewModel.reconnects`, §12 пп. 58, 63, 66).
    @Published private(set) var reconnects = 0

    /// Пользовательский текст в поле композера. Внешнее присваивание (`$model.draft` или `model.draft = ...`)
    /// считается вводом пользователя: снимает полосу отказа вложения, зовёт `backend.setTyping` (§1.24)
    /// и планирует запись черновика через 300 мс (§1.15).
    /// Программная подстановка (восстановление черновика, диктовка, очистка при отправке и `Reset`) пишет в `_draft` напрямую.
    var draft: String {
        get { _draft }
        set { updateDraft(newValue) }
    }

    /// §5 п. 8: каталог временных файлов просмотрщика — свой у каждого экрана.
    let previewSession = UUID().uuidString

    // MARK: зависимости

    private let backend: ChatBackend
    private let language: String
    private let strings: Strings
    private let timeZone: TimeZone
    private let draftStore: DraftStore
    private let recorderFactory: () -> VoiceRecording
    private let voicePermissions: VoicePermissionProviding
    private let hostHasMicUsageDescription: () -> Bool
    private let copyToPasteboard: (String) -> Bool
    private let now: () -> Date

    private let images = ImageCache()
    private let bytesCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = AttachmentMemoryBudget.viewerFiles
        cache.totalCostLimit = AttachmentMemoryBudget.viewerBytes
        return cache
    }()

    // MARK: снимки ядра

    private var messages: [MessageRow] = []
    private var state: ConversationStateRow = .loading
    private var connection: ConnectionRow = .idle
    private var branding: BrandingRow?
    private var operatorTyping: OperatorTypingRow?
    private var hasMore = false

    // MARK: локальное состояние экрана

    private var _draft: String = ""
    private var draftCursorAtEndTick = 0
    private var chips: [ChipRow] = []
    /// Выбранные файлы над полем по `ChipRow.id`: хранятся до «Отправить» без старта загрузки (§1.12, §1.21).
    private var chipFiles: [String: PickedFile] = [:]
    private var chipSeq = 0

    private var pickGeneration = 0
    /// §12 п. 73: id строк, отправленных (или повторённых) с этого экрана.
    private var sentHereIds: Set<String> = []
    /// §1.8: отдельный набор id сообщений ядра, для которых пользователь нажал «Повторить».
    private var retryingIds: Set<String> = []
    private var sawSendingForRetry: Set<String> = []

    private let quickReplyGuard = QuickReplyGuard()

    /// §1.21: очередь отправок и локальных пузырей с файлами.
    private var activePendingJobs: [PendingSendJob] = []
    private var pendingBubbles: [PendingBubbleState] = []
    private var coreIdToLocalKey: [String: String] = [:]
    private var localKeyToCoreId: [String: String] = [:]
    private var ingestTurn = TurnGate(isCompleted: true)
    private var pendingSeq = 0
    private var uploadAttemptSeq = 0
    private var resetGeneration = 0

    /// §1.15: состояние синхронизации и отложенной записи черновика.
    private var draftSaveTimer: DispatchWorkItem?
    private var visitorPollTimer: DispatchWorkItem?
    private var hasPendingDraftSave = false
    private var userTouchedDraft = false
    private var syncedDraftOwner: DraftOwner?
    private var lastKnownVisitorId: String?

    /// §1.16, §1.17: копирование, тосты и диктовка.
    private var activeCopyMessageId: String?
    private var toast: ToastUiState?
    private var toastSeq = 0
    private var toastTimer: DispatchWorkItem?
    private var voiceState: VoiceUiState?
    private var activeVoiceSession: VoiceSession?
    private var cachedHostHasMic = false

    private var transientError: TransientError?
    private var connectingOverdue = false
    private var hadLink = false
    private var screenVisible = false
    private var loadingMore = false
    private var suspended = false

    private var connectingTimer: DispatchWorkItem?
    private var transientTimer: DispatchWorkItem?
    private var markReadTimer: DispatchWorkItem?

    private var inflightImages: [String: Task<UIImage?, Never>] = [:]
    private var failedImages: Set<String> = []
    private var inflightThumbnails: [String: Task<UIImage?, Never>] = [:]
    private var failedThumbnails: Set<String> = []
    private var failureGeneration = 0
    private var lifecycleObservers: [NSObjectProtocol] = []

    typealias Scheduler = (TimeInterval, DispatchWorkItem) -> Void
    static let mainScheduler: Scheduler = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    private let schedule: Scheduler

    init(backend: ChatBackend,
         language: String = L10n.languageCode(preferred: Locale.preferredLanguages),
         timeZone: TimeZone = .current,
         scheduler: @escaping Scheduler = ChatModel.mainScheduler,
         draftStore: DraftStore = DraftStore(),
         recorderFactory: @escaping () -> VoiceRecording = { AVVoiceRecorder() },
         voicePermissions: VoicePermissionProviding = SystemVoicePermissionProvider(),
         hostHasMicUsageDescription: @escaping () -> Bool = { VoiceConfig.isMicrophoneUsageDeclared() },
         copyToPasteboard: @escaping (String) -> Bool = ChatModel.defaultCopyToPasteboard,
         now: @escaping () -> Date = Date.init) {
        self.backend = backend
        self.language = language
        self.schedule = scheduler
        self.strings = L10n.strings(language: language)
        self.timeZone = timeZone
        self.draftStore = draftStore
        self.recorderFactory = recorderFactory
        self.voicePermissions = voicePermissions
        self.hostHasMicUsageDescription = hostHasMicUsageDescription
        self.copyToPasteboard = copyToPasteboard
        self.now = now
        self.cachedHostHasMic = hostHasMicUsageDescription()
        self.ui = ChatUiState.make(ChatUiInput(
            messages: [], state: .loading, connection: .idle, branding: nil, hasMore: false,
            draft: "", chips: [], transientError: nil, connectingOverdue: false,
            timeZone: timeZone, strings: strings, language: language,
            hostHasMicUsageDescription: cachedHostHasMic
        ))
        backend.observer = self
        syncDraftOwner()
        observeAppLifecycle()
    }

    deinit {
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        visitorPollTimer?.cancel()
        draftSaveTimer?.cancel()
        if let session = activeVoiceSession {
            session.cancelled = true
            session.timerWork?.cancel()
            session.transcribeTask?.cancel()
            session.recorder.cancel()
        }
        FilePreviewItem.cleanup(session: previewSession)
    }

    // MARK: фон и возврат приложения (§5 п. 1, §1.15)

    private func observeAppLifecycle(center: NotificationCenter = .default) {
        let resignActive = center.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.flushDraft()
        }
        let background = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.flushDraft()
            guard self.screenVisible else { return }
            self.closeScreen()
            self.suspended = true
        }
        let foreground = center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self, self.suspended else { return }
            self.suspended = false
            self.screenAppeared()
        }
        lifecycleObservers = [resignActive, background, foreground]
    }

    // MARK: жизненный цикл (§5 п. 1, §1.15, §1.17, §1.21, §1.24)

    func screenAppeared() {
        if !backend.isConfigured {
            NSLog("[RevbackChatUI] экран показан до RevbackChat.configure — подписка и беседа встанут сразу после него")
        }
        screenVisible = true
        cachedHostHasMic = hostHasMicUsageDescription()
        syncDraftOwner()
        startVisitorPollIfNeeded()
        backend.open()
        markReadSoon()
        rebuild()
    }

    func screenDisappeared() {
        suspended = false
        closeScreen()
    }

    /// §1.15, §1.17, §1.21, §1.24: немедленно записывает черновик, отменяет диктовку и сбрасывает троттл набора
    /// `setTyping(nil)` ДО `backend.close()`, но НЕ снимает идущие загрузки файлов в пузырях (§1.21).
    private func closeScreen() {
        screenVisible = false
        visitorPollTimer?.cancel()
        visitorPollTimer = nil
        flushDraft()
        cancelVoice()
        cancelTimers()
        backend.setTyping(nil)
        backend.close()
        rebuild()
    }

    private func cancelTimers() {
        markReadTimer?.cancel(); markReadTimer = nil
        connectingTimer?.cancel(); connectingTimer = nil
        toastTimer?.cancel(); toastTimer = nil
        toast = nil
        clearTransient()
    }

    // MARK: ChatBackendObserver

    func backendDidUpdateMessages(_ rows: [MessageRow], hasMore: Bool) {
        messages = rows
        self.hasMore = hasMore
        syncDraftOwner()
        onCoreMessagesUpdated(rows)
        rebuild()
    }

    func backendDidAddIncomingMessage() {
        markReadSoon()
    }

    func backendDidDropSendWithoutAttachments() {
        activePendingJobs.removeAll { $0.dispatchedToBackend && !$0.accepted }
        syncPendingBubblesState()
        showTransient(.attachFailed)
    }

    func backendDidUpdateState(_ state: ConversationStateRow) {
        self.state = state
        syncDraftOwner()
        rebuild()
    }

    func backendDidUpdateConnection(_ connection: ConnectionRow) {
        syncDraftOwner()
        let before = self.connection
        self.connection = connection
        switch connection {
        case .connected:
            if hadLink && before != .connected { reconnects &+= 1 }
            hadLink = true
        case .offline, .failed:
            hadLink = true
        case .idle, .connecting:
            break
        }
        connectingTimer?.cancel(); connectingTimer = nil

        switch connection {
        case .connecting:
            if before == .offline {
                connectingOverdue = true
                break
            }
            connectingOverdue = false
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.connection == .connecting else { return }
                self.connectingOverdue = true
                self.rebuild()
            }
            connectingTimer = work
            schedule(Self.connectingGrace, work)

        case .offline, .failed, .connected, .idle:
            connectingOverdue = false
        }
        rebuild()
    }

    func backendDidUpdateBranding(_ branding: BrandingRow?) {
        self.branding = branding
        syncDraftOwner()
        rebuild()
    }

    func didChangeOperatorTyping(_ typing: OperatorTypingRow?) {
        self.operatorTyping = typing
        rebuild()
    }

    /// §5 п. 2, §1.8, §1.15, §1.16, §1.17, §1.21: `ChatEvent.Reset` — очистить всё локальное.
    func backendDidReset() {
        cancelDraftTimer()
        visitorPollTimer?.cancel()
        visitorPollTimer = nil
        hasPendingDraftSave = false
        userTouchedDraft = false
        syncedDraftOwner = nil
        lastKnownVisitorId = nil
        draftStore.clear(widgetKey: backend.widgetKey)
        _draft = ""
        draftCursorAtEndTick = 0

        chips = []
        chipFiles.removeAll()
        pickGeneration &+= 1
        loadingMore = false

        sentHereIds.removeAll()
        retryingIds.removeAll()
        sawSendingForRetry.removeAll()
        quickReplyGuard.clear()
        operatorTyping = nil
        activeCopyMessageId = nil

        toastTimer?.cancel(); toastTimer = nil
        toast = nil

        cancelVoice()
        abortPendingJobs()
        coreIdToLocalKey.removeAll()
        localKeyToCoreId.removeAll()
        clearTransient()

        syncDraftOwner()
        if screenVisible { startVisitorPollIfNeeded() }
        rebuild()
    }

    private func onCoreMessagesUpdated(_ rows: [MessageRow]) {
        // 1. Очистка retryingIds (§1.8)
        if retryingIds.isEmpty {
            sawSendingForRetry.removeAll()
        } else {
            var kept: Set<String> = []
            for id in retryingIds {
                guard let msg = rows.first(where: { $0.id == id && $0.isMine }) else {
                    sawSendingForRetry.remove(id)
                    continue
                }
                switch msg.resolvedDeliveryStatus {
                case .sending:
                    sawSendingForRetry.insert(id)
                    kept.insert(id)
                case .failed:
                    if sawSendingForRetry.contains(id) {
                        // Переход Sending → Failed завершился новым отказом: снимаем, чтобы «Повторить» работал снова
                        sawSendingForRetry.remove(id)
                    } else {
                        // `backend.retry(id)` только что вызван, снимок `Sending` ещё в пути
                        kept.insert(id)
                    }
                case .sent, .readByOperator, .received:
                    sawSendingForRetry.remove(id)
                }
            }
            retryingIds = kept
        }

        // 2. Сброс кнопки «Копировать», если сообщение удалено или потеряло текст (§1.16)
        if let copyId = activeCopyMessageId,
           !rows.contains(where: { $0.id == copyId && $0.isCopyEligible }) {
            activeCopyMessageId = nil
        }

        // 3. Снятие локальных пузырей, чьи сообщения уже вышли в снимок ядра (§1.21)
        let coreIds = Set(rows.map(\.id))
        let beforeCount = activePendingJobs.count
        activePendingJobs.removeAll { job in
            guard job.accepted, let coreId = job.acceptedCoreId else { return false }
            return coreIds.contains(coreId)
        }
        if activePendingJobs.count != beforeCount {
            rebuildPendingSnapshots()
        }
    }

    // MARK: черновик (§1.15) и пользовательский ввод (§1.24)

    func updateDraft(_ value: String) {
        let capped = VoiceConfig.capDraft(value)
        guard capped != _draft else { return }
        _draft = capped
        userTouchedDraft = true
        clearTransient()
        backend.setTyping(capped)
        scheduleDraftSave()
        rebuild()
    }

    private func scheduleDraftSave() {
        cancelDraftTimer()
        hasPendingDraftSave = true
        let work = DispatchWorkItem { [weak self] in
            self?.persistDraftNow()
        }
        draftSaveTimer = work
        schedule(DraftStore.saveDelay, work)
    }

    func flushDraft() {
        cancelDraftTimer()
        if hasPendingDraftSave {
            persistDraftNow()
        }
    }

    private func persistDraftNow() {
        cancelDraftTimer()
        guard let wk = nonBlank(backend.widgetKey), let vid = backend.visitorId else { return }
        draftStore.write(widgetKey: wk, visitorId: vid, text: _draft)
        hasPendingDraftSave = false
        syncedDraftOwner = DraftOwner(widgetKey: wk, visitorId: vid)
        lastKnownVisitorId = vid
    }

    private func cancelDraftTimer() {
        draftSaveTimer?.cancel()
        draftSaveTimer = nil
    }

    private func syncDraftOwner() {
        guard let wk = nonBlank(backend.widgetKey), let vid = backend.visitorId else { return }
        var clearedStaleDraft = false
        if let lastVid = lastKnownVisitorId, lastVid != vid {
            cancelDraftTimer()
            hasPendingDraftSave = false
            userTouchedDraft = false
            if !_draft.isEmpty {
                _draft = ""
                clearedStaleDraft = true
            }
            syncedDraftOwner = nil
        }
        let owner = DraftOwner(widgetKey: wk, visitorId: vid)
        guard owner != syncedDraftOwner else {
            if clearedStaleDraft { rebuild() }
            return
        }
        syncedDraftOwner = owner
        lastKnownVisitorId = vid

        // `readFor` заодно стирает запись, если она принадлежала другому `visitorId`
        let stored = draftStore.readFor(widgetKey: wk, visitorId: vid)
        if !userTouchedDraft && _draft.isEmpty {
            if let stored, !stored.isEmpty {
                _draft = VoiceConfig.capDraft(stored)
                rebuild()
            } else if clearedStaleDraft {
                rebuild()
            }
        } else if hasPendingDraftSave {
            persistDraftNow()
        }
    }

    private func startVisitorPollIfNeeded() {
        if backend.visitorId != nil && nonBlank(backend.widgetKey) != nil { return }
        guard visitorPollTimer == nil else { return }
        scheduleNextVisitorPoll(remaining: Self.visitorPollAttempts)
    }

    private func scheduleNextVisitorPoll(remaining: Int) {
        guard remaining > 0, screenVisible else {
            visitorPollTimer = nil
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.screenVisible else { return }
            self.visitorPollTimer = nil
            self.syncDraftOwner()
            if self.backend.visitorId == nil || self.nonBlank(self.backend.widgetKey) == nil {
                self.scheduleNextVisitorPoll(remaining: remaining - 1)
            }
        }
        visitorPollTimer = work
        schedule(Self.visitorPollInterval, work)
    }

    // MARK: быстрые кнопки приветствия (§1.6)

    /// §1.6: отправляет текст кнопки обычным сообщением, НЕ трогая черновик, выбранные файлы и `setTyping`.
    /// Повторное нажатие той же кнопки, пока её отправка в очереди, второго сообщения не создаёт.
    func sendQuickReply(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard quickReplyGuard.tryAcquire(trimmed) else { return }

        let genAtStart = resetGeneration
        if ingestTurn.isCompleted {
            backend.send(text: trimmed, attachments: []) { [weak self] id in
                self?.quickReplyGuard.release(trimmed)
                guard let self, genAtStart == self.resetGeneration else { return }
                self.sentHereIds.insert(id)
                self.rebuild()
            }
            return
        }

        let prev = ingestTurn
        let next = TurnGate(isCompleted: false)
        ingestTurn = next
        Task { @MainActor [self] in
            await prev.wait()
            guard genAtStart == self.resetGeneration else {
                next.complete()
                self.quickReplyGuard.release(trimmed)
                return
            }
            self.backend.send(text: trimmed, attachments: []) { [weak self] id in
                self?.quickReplyGuard.release(trimmed)
                guard let self, genAtStart == self.resetGeneration else { return }
                self.sentHereIds.insert(id)
                self.rebuild()
            }
            next.complete()
        }
    }

    // MARK: отправка и очередь загрузок в пузыре (§1.21)

    /// §1.15, §1.21, §1.24: поле и чипы сразу очищаются, черновик стирается, `setTyping(nil)`;
    /// выбранные файлы грузятся в локальном пузыре в хвосте ленты, `backend.send` вызывается после загрузки всех
    /// не снятых файлов с сохранением порядка отправок (`turn`).
    func send() {
        guard ui.sendEnabled else { return }
        let text = _draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let pickedItems: [(ChipRow, PickedFile)] = chips.compactMap { chip in
            chipFiles.removeValue(forKey: chip.id).map { (chip, $0) }
        }
        chipFiles.removeAll()
        guard !text.isEmpty || !pickedItems.isEmpty else { return }

        cancelDraftTimer()
        hasPendingDraftSave = false
        userTouchedDraft = false
        draftStore.clear(widgetKey: backend.widgetKey)
        _draft = ""
        chips = []
        clearTransient()
        backend.setTyping(nil)

        // Без файлов и при свободной очереди впереди — прямая синхронная отправка в ядро
        if pickedItems.isEmpty && ingestTurn.isCompleted {
            let genAtStart = resetGeneration
            backend.send(text: text, attachments: []) { [weak self] id in
                guard let self, genAtStart == self.resetGeneration else { return }
                self.sentHereIds.insert(id)
                self.rebuild()
            }
            rebuild()
            return
        }

        pendingSeq += 1
        let localId = "pending-\(pendingSeq)"
        let prev = ingestTurn
        let next = TurnGate(isCompleted: false)
        ingestTurn = next
        let items = pickedItems.enumerated().map { idx, pair in
            PendingItem(itemId: "\(localId)-file-\(idx)-\(pair.0.id)", file: pair.1)
        }
        let job = PendingSendJob(
            localId: localId,
            text: text,
            createdAt: now(),
            items: items,
            prevTurn: prev,
            myTurn: next
        )
        activePendingJobs.append(job)
        syncPendingBubblesState()
        deliver(job)
    }

    private func nextUploadAttempt() -> Int {
        uploadAttemptSeq += 1
        return uploadAttemptSeq
    }

    private func deliver(_ job: PendingSendJob) {
        guard !job.delivering, !job.accepted, !job.dispatchedToBackend else { return }
        job.delivering = true
        job.failed = false
        for item in job.items where !item.cancelled && item.uploadedAttachment == nil {
            item.failed = false
        }
        syncPendingBubblesState()

        let genAtStart = resetGeneration
        // §1.21: сильный захват `self` на время активной задачи доводит загрузку и `backend.send` до конца,
        // даже если пользователь закрыл экран сразу после «Отправить».
        job.deliveryTask = Task { @MainActor [self] in
            defer {
                job.delivering = false
                job.deliveryTask = nil
                if genAtStart == self.resetGeneration {
                    self.syncPendingBubblesState()
                }
            }

            for item in job.items {
                if Task.isCancelled || genAtStart != self.resetGeneration || job.accepted || job.dispatchedToBackend {
                    return
                }
                if item.cancelled || item.uploadedAttachment != nil { continue }

                let uploadId = "\(item.itemId)-try-\(self.nextUploadAttempt())"
                item.activeUploadId = uploadId
                let waiter = UploadWaiter()
                item.activeWaiter = waiter

                let result: Result<UploadedAttachment, UploadFailure> = await withCheckedContinuation { cont in
                    waiter.install(cont)
                    self.backend.upload(
                        uploadId: uploadId,
                        fileName: item.file.name,
                        mime: item.file.mime,
                        data: item.file.data,
                        localUri: item.file.localUri,
                        preview: item.file.preview,
                        onProgress: { [weak self] progress in
                            guard let self,
                                  genAtStart == self.resetGeneration,
                                  !item.cancelled,
                                  item.activeUploadId == uploadId else { return }
                            let pct = uploadProgressPercent(progress)
                            if pct != item.progressPercent {
                                item.progressPercent = pct
                                self.syncPendingBubblesState()
                            }
                        },
                        completion: { outcome in
                            waiter.resume(outcome)
                        }
                    )
                }

                if item.activeUploadId == uploadId { item.activeUploadId = nil }
                if item.activeWaiter === waiter { item.activeWaiter = nil }

                if Task.isCancelled || genAtStart != self.resetGeneration || job.accepted || job.dispatchedToBackend {
                    return
                }
                if item.cancelled { continue }

                switch result {
                case .success(let uploaded):
                    item.uploadedAttachment = uploaded
                    item.progressPercent = 100
                    item.failed = false
                    self.syncPendingBubblesState()
                case .failure(.cancelled):
                    if !item.cancelled {
                        self.failPendingJob(job, tooBig: false)
                        return
                    }
                case .failure(.tooLarge):
                    self.failPendingJob(job, tooBig: true)
                    return
                case .failure(.failed):
                    self.failPendingJob(job, tooBig: false)
                    return
                }
            }

            if Task.isCancelled || genAtStart != self.resetGeneration || job.accepted || job.dispatchedToBackend {
                return
            }
            let readyAttachments = job.items.filter { !$0.cancelled }.compactMap(\.uploadedAttachment)
            if job.text.isEmpty && readyAttachments.isEmpty {
                job.releaseTurn()
                self.activePendingJobs.removeAll { $0 === job }
                self.syncPendingBubblesState()
                return
            }

            if let prev = job.prevTurn {
                await prev.wait()
            }
            if Task.isCancelled || genAtStart != self.resetGeneration || job.accepted || job.dispatchedToBackend {
                return
            }

            let finalAttachments = job.items.filter { !$0.cancelled }.compactMap(\.uploadedAttachment)
            if job.text.isEmpty && finalAttachments.isEmpty {
                job.releaseTurn()
                self.activePendingJobs.removeAll { $0 === job }
                self.syncPendingBubblesState()
                return
            }

            job.dispatchedToBackend = true
            self.backend.send(text: job.text, attachments: finalAttachments) { [weak self] coreId in
                guard let self, genAtStart == self.resetGeneration else { return }
                job.accepted = true
                job.acceptedCoreId = coreId
                self.sentHereIds.insert(coreId)
                self.coreIdToLocalKey[coreId] = job.localId
                self.localKeyToCoreId[job.localId] = coreId
                self.syncPendingBubblesState()
            }
            job.releaseTurn()
            self.syncPendingBubblesState()
        }
    }

    private func failPendingJob(_ job: PendingSendJob, tooBig: Bool) {
        job.releaseTurn()
        job.failed = true
        for item in job.items where !item.cancelled && item.uploadedAttachment == nil {
            item.failed = true
        }
        if tooBig && screenVisible {
            showTransient(.tooBig)
        }
        syncPendingBubblesState()
    }

    /// §1.21: «×» на плашке файла в локальном пузыре — отменяет загрузку файла и убирает его из пузыря;
    /// если не осталось ни текста, ни файлов — снимает пузырь целиком без вызова `backend.send`.
    func cancelPendingUpload(localMessageId: String, itemId: String) {
        guard let job = activePendingJobs.first(where: { $0.localId == localMessageId }),
              !job.accepted,
              !job.dispatchedToBackend,
              let item = job.items.first(where: { $0.itemId == itemId }),
              !item.cancelled else { return }
        item.cancelled = true
        if let uploadId = item.activeUploadId {
            item.activeUploadId = nil
            backend.cancelUpload(uploadId: uploadId)
        }
        if let waiter = item.activeWaiter {
            item.activeWaiter = nil
            waiter.resume(.failure(.cancelled))
        }

        let hasRemainingItems = job.items.contains { !$0.cancelled }
        if job.text.isEmpty && !hasRemainingItems {
            job.deliveryTask?.cancel()
            job.deliveryTask = nil
            job.delivering = false
            job.releaseTurn()
            activePendingJobs.removeAll { $0 === job }
        }
        syncPendingBubblesState()
    }

    /// §1.21: «Повторить» на плашке файла или под локальным пузырём с упавшей загрузкой —
    /// догружает ТОЛЬКО недогруженные файлы, защита от двойного тапа через `job.delivering`.
    func retryPending(localMessageId: String) {
        guard let job = activePendingJobs.first(where: { $0.localId == localMessageId }),
              !job.delivering,
              !job.accepted,
              !job.dispatchedToBackend else { return }
        clearTransient()
        job.wasRetried = true
        deliver(job)
    }

    private func abortPendingJobs() {
        resetGeneration &+= 1
        for job in activePendingJobs {
            for item in job.items {
                item.cancelled = true
                if let uploadId = item.activeUploadId {
                    item.activeUploadId = nil
                    backend.cancelUpload(uploadId: uploadId)
                }
                if let waiter = item.activeWaiter {
                    item.activeWaiter = nil
                    waiter.resume(.failure(.cancelled))
                }
            }
            job.deliveryTask?.cancel()
            job.deliveryTask = nil
            job.delivering = false
            job.releaseTurn()
        }
        activePendingJobs.removeAll()
        pendingBubbles.removeAll()
        ingestTurn = TurnGate(isCompleted: true)
    }

    private func rebuildPendingSnapshots() {
        let coreIds = Set(messages.map(\.id))
        activePendingJobs.removeAll { job in
            guard job.accepted, let coreId = job.acceptedCoreId else { return false }
            return coreIds.contains(coreId)
        }
        pendingBubbles = activePendingJobs.map { job in
            PendingBubbleState(
                localId: job.localId,
                text: job.text.isEmpty ? nil : job.text,
                createdAt: job.createdAt,
                items: job.items.filter { !$0.cancelled }.map { item in
                    PendingUploadItemState(
                        itemId: item.itemId,
                        fileName: item.file.name,
                        mime: item.file.mime,
                        localUri: item.file.localUri,
                        media: item.file.media,
                        width: item.file.preview?.width,
                        height: item.file.preview?.height,
                        durationMs: item.file.preview?.durationMs ?? item.file.media.durationMs,
                        hasThumbnail: item.file.preview?.thumbnail != nil,
                        progressPercent: item.progressPercent,
                        uploaded: item.uploadedAttachment != nil,
                        failed: item.failed
                    )
                },
                failed: job.failed,
                retrying: job.wasRetried && job.delivering && !job.accepted && !job.dispatchedToBackend,
                acceptedCoreId: job.acceptedCoreId
            )
        }
    }

    private func syncPendingBubblesState() {
        rebuildPendingSnapshots()
        rebuild()
    }

    // MARK: повтор и отмена сообщений ядра (§1.8)

    private func resolveCoreId(_ id: String) -> String {
        localKeyToCoreId[id] ?? id
    }

    /// §1.8: если `id` — локальный пузырь с упавшей загрузкой (§1.21), повторяет загрузку его файлов;
    /// иначе заносит `coreId` в `retryingIds` (отдельно от `sentHereIds`) и один раз зовёт `backend.retry(messageId:)`.
    func retry(id: String) {
        if activePendingJobs.contains(where: { $0.localId == id && !$0.accepted && !$0.dispatchedToBackend }) {
            retryPending(localMessageId: id)
            return
        }
        let coreId = resolveCoreId(id)
        guard !retryingIds.contains(coreId) else { return }
        clearTransient()
        let currentlySending = messages.contains {
            $0.id == coreId && $0.isMine && $0.resolvedDeliveryStatus == .sending
        }
        if currentlySending {
            sawSendingForRetry.insert(coreId)
        } else {
            sawSendingForRetry.remove(coreId)
        }
        sentHereIds.insert(coreId)
        retryingIds.insert(coreId)
        backend.retry(messageId: coreId)
        rebuild()
    }

    func cancel(id: String) {
        if let job = activePendingJobs.first(where: { $0.localId == id && !$0.accepted && !$0.dispatchedToBackend }) {
            for item in job.items where !item.cancelled {
                item.cancelled = true
                if let uploadId = item.activeUploadId {
                    item.activeUploadId = nil
                    backend.cancelUpload(uploadId: uploadId)
                }
                if let waiter = item.activeWaiter {
                    item.activeWaiter = nil
                    waiter.resume(.failure(.cancelled))
                }
            }
            job.deliveryTask?.cancel()
            job.deliveryTask = nil
            job.delivering = false
            job.releaseTurn()
            activePendingJobs.removeAll { $0 === job }
            syncPendingBubblesState()
            return
        }
        let coreId = resolveCoreId(id)
        clearTransient()
        sawSendingForRetry.remove(coreId)
        retryingIds.remove(coreId)
        backend.cancel(messageId: coreId)
        rebuild()
    }

    // MARK: копирование ответа и тосты (§1.16)

    /// §1.16: тап по чужому неудалённому пузырю с непустым `text` переключает показ внешней кнопки «Копировать».
    func toggleCopy(messageId: String) {
        let coreId = resolveCoreId(messageId)
        guard let msg = messages.first(where: { $0.id == coreId }), msg.isCopyEligible else { return }
        activeCopyMessageId = (activeCopyMessageId == coreId) ? nil : coreId
        rebuild()
    }

    /// §1.16: кладёт в буфер обмена именно `Message.text` (НЕ `formatted.text`), прячет кнопку «Копировать»
    /// и показывает тост «Скопировано» на `1.0 с`.
    func copyMessage(_ id: String) {
        let coreId = resolveCoreId(id)
        guard let msg = messages.first(where: { $0.id == coreId }),
              msg.isCopyEligible,
              let rawText = msg.text else { return }
        activeCopyMessageId = nil
        if copyToPasteboard(rawText) {
            showToast(strings.copied, duration: ToastUiState.shortDuration)
        } else {
            rebuild()
        }
    }

    private func showToast(_ message: String, duration: TimeInterval) {
        toastSeq &+= 1
        let id = toastSeq
        toast = ToastUiState(id: id, message: message, duration: duration)
        toastTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.toast?.id == id else { return }
            self.toast = nil
            self.rebuild()
        }
        toastTimer = work
        schedule(duration, work)
        rebuild()
    }

    // MARK: микрофон — диктовка в поле (§1.17)

    /// §1.17: нажатие кнопки микрофона в карточке композера.
    func startVoice() {
        guard ui.micVisible else { return }
        guard voiceState == nil, activeVoiceSession == nil else { return }
        if voicePermissions.permissionStatus() == .granted {
            beginRecording()
        } else {
            voiceState = .awaitingPermission
            rebuild()
            voicePermissions.requestPermission { [weak self] granted in
                self?.handleVoicePermissionResult(granted)
            }
        }
    }

    func handleVoicePermissionResult(_ granted: Bool) {
        guard voiceState == .awaitingPermission else { return }
        voiceState = nil
        if !granted {
            showToast(strings.micDenied, duration: ToastUiState.longDuration)
            return
        }
        beginRecording()
    }

    private func beginRecording() {
        guard activeVoiceSession == nil, voiceState == nil else { return }
        let recorder = recorderFactory()
        guard recorder.start() else {
            recorder.cancel()
            showToast(strings.micFailed, duration: ToastUiState.longDuration)
            return
        }
        let session = VoiceSession(recorder: recorder)
        activeVoiceSession = session
        voiceState = .recording(elapsedSeconds: 0)
        rebuild()
        scheduleNextVoiceTick(session: session, nextSecond: 1)
    }

    private func scheduleNextVoiceTick(session: VoiceSession, nextSecond: Int) {
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.activeVoiceSession === session,
                  !session.stopping,
                  !session.cancelled else { return }
            self.voiceState = .recording(elapsedSeconds: nextSecond)
            self.rebuild()
            if nextSecond >= VoiceConfig.maxSeconds {
                self.finishVoice()
            } else {
                self.scheduleNextVoiceTick(session: session, nextSecond: nextSecond + 1)
            }
        }
        session.timerWork = work
        schedule(1.0, work)
    }

    /// §1.17: кнопка «Готово» полосы записи голоса или авто-остановка на `2:00` (`120 с`).
    func finishVoice() {
        guard let session = activeVoiceSession, !session.stopping, !session.cancelled else { return }
        guard case .recording(let frozenSeconds) = voiceState else { return }
        session.stopping = true
        session.timerWork?.cancel()
        session.timerWork = nil
        voiceState = .transcribing(elapsedSeconds: frozenSeconds)
        rebuild()

        let currentLang = language
        session.transcribeTask = Task { @MainActor [weak self] in
            let audioData = await session.recorder.stop()
            if Task.isCancelled || session.cancelled {
                session.recorder.cancel()
                return
            }
            guard let self, self.activeVoiceSession === session, !session.cancelled else { return }
            guard let audioData else {
                self.endVoiceSession(session)
                self.showToast(self.strings.micFailed, duration: ToastUiState.longDuration)
                return
            }
            let result = await self.backend.transcribe(
                audio: audioData,
                mimeType: VoiceConfig.mimeType,
                lang: currentLang
            )
            if Task.isCancelled || session.cancelled { return }
            guard self.activeVoiceSession === session, !session.cancelled else { return }
            self.endVoiceSession(session)
            switch result {
            case .text(let raw):
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    self.showToast(self.strings.micUnheard, duration: ToastUiState.longDuration)
                } else {
                    self.insertDictation(trimmed)
                }
            case .tooLong:
                self.showToast(self.strings.micTooLong, duration: ToastUiState.longDuration)
            case .failed:
                self.showToast(self.strings.micFailed, duration: ToastUiState.longDuration)
            }
        }
    }

    /// §1.17: кнопка «✕» во время записи или расшифровки, закрытие экрана или `Reset`.
    func cancelVoice() {
        let session = activeVoiceSession
        activeVoiceSession = nil
        if let session {
            session.cancelled = true
            session.timerWork?.cancel()
            session.timerWork = nil
            session.transcribeTask?.cancel()
            session.transcribeTask = nil
            session.recorder.cancel()
        }
        if voiceState != nil {
            voiceState = nil
            rebuild()
        }
    }

    private func endVoiceSession(_ session: VoiceSession) {
        session.timerWork?.cancel()
        session.timerWork = nil
        if activeVoiceSession === session {
            activeVoiceSession = nil
            voiceState = nil
            rebuild()
        }
    }

    private func insertDictation(_ transcribed: String) {
        let kept = VoiceConfig.trimTrailingWhitespace(_draft)
        let joined = kept.isEmpty ? transcribed : "\(kept) \(transcribed)"
        _draft = VoiceConfig.capDraft(joined)
        draftCursorAtEndTick &+= 1
        userTouchedDraft = true
        clearTransient()
        scheduleDraftSave()
        rebuild()
    }

    // MARK: подгрузка истории, прочтение и обновление (§5 пп. 3, 4, §6 строка 123, §1.20)

    @discardableResult
    func loadMore() -> Bool {
        guard hasMore, !loadingMore else { return false }
        loadingMore = true
        rebuild()
        backend.loadMore { [weak self] in
            guard let self else { return }
            self.loadingMore = false
            self.loadMoreFinished &+= 1
            self.rebuild()
        }
        return true
    }

    func markReadSoon() {
        guard screenVisible else { return }
        markReadTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.screenVisible else { return }
            self.backend.markRead()
        }
        markReadTimer = work
        schedule(Self.markReadDebounce, work)
    }

    func refresh() {
        guard screenVisible else {
            screenAppeared()
            return
        }
        backend.refresh()
        markReadSoon()
    }

    // MARK: выбор файлов над полем (§1.12, §1.21)

    var maxFileSize: Int64 { branding?.maxFileSize ?? CoreConvert.defaultMaxFileSize }

    /// §1.12, §1.21: проверяет лимит 10 файлов и `maxFileSize`; выбранный файл встаёт чипом над полем с локальным
    /// превью и НЕ начинает грузиться до нажатия «Отправить».
    func attach(fileName: String, mime: String, data: Data, localUri: String? = nil,
                media: ChipMedia? = nil, preview: UploadPreview? = nil) {
        guard chips.count < ChatUiState.maxAttachmentsPerMessage else {
            showTransient(.limit)
            return
        }
        guard Int64(data.count) <= maxFileSize else {
            showTransient(.tooBig)
            return
        }
        clearTransient()
        chipSeq += 1
        let chipId = "chip-\(chipSeq)"
        let chipMedia = media ?? ChipMedia(kind: ChipKind.of(mime: mime), tile: nil,
                                           byteCount: Int64(data.count), durationMs: nil)
        let picked = PickedFile(name: fileName, mime: mime, data: data, localUri: localUri,
                                media: chipMedia, preview: preview)
        chipFiles[chipId] = picked
        chips.append(ChipRow(id: chipId, fileName: fileName, uploading: false, uploaded: nil, media: chipMedia))
        rebuild()
    }

    func attach(_ file: PickedFile) {
        attach(fileName: file.name, mime: file.mime, data: file.data, localUri: file.localUri,
               media: file.media, preview: file.preview)
    }

    func beginPick() -> PickSink {
        let generation = pickGeneration
        return PickSink(
            writeCopy: backend.persistHistory == true,
            picked: { [weak self] file in
                guard let self, generation == self.pickGeneration else {
                    if let localUri = file.localUri { CacheUri.deleteCopy(localUri) }
                    return
                }
                self.attach(file)
            },
            rejected: { [weak self] error in
                guard let self, generation == self.pickGeneration else { return }
                self.showTransient(error)
            }
        )
    }

    func removeChip(id: String) {
        chipFiles.removeValue(forKey: id)
        chips.removeAll { $0.id == id }
        clearTransient()
        rebuild()
    }

    // MARK: картинки и обложки видео (§5 пп. 7, 8)

    @MainActor
    func image(messageId: String, index: Int32) async -> UIImage? {
        let coreId = resolveCoreId(messageId)
        if let cached = images.image(messageId: coreId, index: index) { return cached }
        let key = "\(coreId)#\(index)"
        if let running = inflightImages[key] { return await running.value }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            let backend = self.backend
            let loaded: (image: UIImage, cost: Int)? = await Task.detached(priority: .userInitiated) {
                let data: Data? = await withCheckedContinuation { cont in
                    backend.attachmentBytes(messageId: coreId, index: index) { cont.resume(returning: $0) }
                }
                guard let data else { return nil }
                return ImageCache.decodeSampled(data)
            }.value
            guard let loaded else { return nil }
            self.images.store(loaded.image, messageId: coreId, index: index, cost: loaded.cost)
            self.failedImages.remove(key)
            return loaded.image
        }
        inflightImages[key] = task
        let result = await task.value
        inflightImages.removeValue(forKey: key)
        return result
    }

    @MainActor
    func cachedImage(messageId: String, index: Int32) -> UIImage? {
        images.image(messageId: resolveCoreId(messageId), index: index)
    }

    @MainActor
    func rememberImageFailure(messageId: String, index: Int32) {
        failedImages.insert(ImageCache.key(messageId: resolveCoreId(messageId), index: index) as String)
    }

    @MainActor
    func imageFailed(messageId: String, index: Int32) -> Bool {
        failedImages.contains(ImageCache.key(messageId: resolveCoreId(messageId), index: index) as String)
    }

    @MainActor
    func forgetImageFailures() {
        failedImages.removeAll()
        failedThumbnails.removeAll()
        failureGeneration += 1
    }

    func cachedLocalImage(uri: String) -> UIImage? {
        images.localImage(uri: uri)
    }

    @MainActor
    func cachedThumbnail(messageId: String, index: Int32) -> UIImage? {
        images.thumbnail(messageId: resolveCoreId(messageId), index: index)
    }

    @MainActor
    func thumbnail(messageId: String, index: Int32) async -> UIImage? {
        let coreId = resolveCoreId(messageId)
        if let cached = images.thumbnail(messageId: coreId, index: index) { return cached }
        let key = ImageCache.thumbnailKey(messageId: coreId, index: index) as String
        if failedThumbnails.contains(key) { return nil }
        if let running = inflightThumbnails[key] { return await running.value }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            let backend = self.backend
            let fetch = { () async -> (image: UIImage, cost: Int)? in
                await Task.detached(priority: .userInitiated) {
                    let data: Data? = await withCheckedContinuation { cont in
                        backend.attachmentThumbnail(messageId: coreId, index: index) { cont.resume(returning: $0) }
                    }
                    guard let data else { return nil }
                    return ImageCache.decodeSampled(data)
                }.value
            }
            var generation = self.failureGeneration
            var loaded = await fetch()
            if loaded == nil, generation != self.failureGeneration {
                generation = self.failureGeneration
                loaded = await fetch()
            }
            guard let loaded else {
                if generation == self.failureGeneration { self.failedThumbnails.insert(key) }
                return nil
            }
            self.images.storeThumbnail(loaded.image, messageId: coreId, index: index, cost: loaded.cost)
            return loaded.image
        }
        inflightThumbnails[key] = task
        let result = await task.value
        inflightThumbnails.removeValue(forKey: key)
        return result
    }

    @MainActor
    func thumbnailFailed(messageId: String, index: Int32) -> Bool {
        failedThumbnails.contains(ImageCache.thumbnailKey(messageId: resolveCoreId(messageId), index: index) as String)
    }

    func localImage(uri: String) async -> UIImage? {
        if let cached = images.localImage(uri: uri) { return cached }
        guard let url = CacheUri.resolve(uri) else { return nil }
        let images = self.images
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url),
                  let decoded = ImageCache.decodeSampled(data)
            else { return nil }
            images.storeLocal(decoded.image, uri: uri, cost: decoded.cost)
            return decoded.image
        }.value
    }

    @MainActor
    func bytes(messageId: String, index: Int32) async -> Data? {
        let coreId = resolveCoreId(messageId)
        let key = ImageCache.key(messageId: coreId, index: index)
        if let cached = bytesCache.object(forKey: key) { return cached as Data }
        let backend = self.backend
        let data: Data? = await Task.detached(priority: .userInitiated) {
            await withCheckedContinuation { cont in
                backend.attachmentBytes(messageId: coreId, index: index) { cont.resume(returning: $0) }
            }
        }.value
        if let data { bytesCache.setObject(data as NSData, forKey: key, cost: data.count) }
        return data
    }

    // MARK: транзиентные полосы (§1.3 / §6 строка 126)

    private func showTransient(_ error: TransientError) {
        transientError = error
        transientTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.transientError = nil
            self?.rebuild()
        }
        transientTimer = work
        schedule(Self.transientErrorDuration, work)
        rebuild()
    }

    private func clearTransient() {
        transientTimer?.cancel(); transientTimer = nil
        transientError = nil
    }

    private func nonBlank(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: пересборка

    private func rebuild() {
        ui = ChatUiState.make(ChatUiInput(
            messages: messages,
            state: state,
            connection: connection,
            branding: branding,
            hasMore: hasMore,
            draft: _draft,
            chips: chips,
            transientError: transientError,
            connectingOverdue: connectingOverdue,
            timeZone: timeZone,
            strings: strings,
            language: language,
            sentHereIds: sentHereIds,
            retryingIds: retryingIds,
            operatorTyping: operatorTyping,
            activeCopyMessageId: activeCopyMessageId,
            toast: toast,
            hostHasMicUsageDescription: cachedHostHasMic,
            voiceState: voiceState,
            draftCursorAtEndTick: draftCursorAtEndTick,
            loadingMore: loadingMore,
            pendingBubbles: pendingBubbles,
            coreIdToLocalKey: coreIdToLocalKey
        ))
    }
}
