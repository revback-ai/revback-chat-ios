import UIKit

/// Журнал ленты для отладки — `NSLog` под флагом. Включается аргументом запуска sample
/// `-RevbackListTrace 1` и только в отладочной сборке: в боевой флаг — константа `false`, аргументы процесса не
/// читаются. Sample — не публичный API.
enum ListTrace {
    #if DEBUG
    static let enabled = isRequested(arguments: ProcessInfo.processInfo.arguments)

    /// `-RevbackListTrace 1` (или `YES`/`true`) среди аргументов запуска.
    static func isRequested(arguments: [String]) -> Bool {
        guard let i = arguments.firstIndex(of: "-RevbackListTrace"), i + 1 < arguments.count else { return false }
        return ["1", "yes", "true"].contains(arguments[i + 1].lowercased())
    }
    #else
    static let enabled = false
    #endif

    static func log(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        NSLog("[RevbackList] %@", message())
    }
}

/// Всё, что `MessageList` отдаёт таблице на каждой отрисовке, — ЗНАЧЕНИЯМИ (без устаревших
/// замыканий, §12 п. 53), плюс тестовые крючки и состояния §§1.5, 1.9, 1.18, 1.19, 1.20.
struct MessageListInput {
    var rows: [BubbleRow]
    var headerColorHex: String
    var strings: Strings
    var hasMore: Bool
    /// `ChatModel.loadMoreFinished` — смена значения = повод проверки.
    var loadMoreFinished: Int
    /// `ChatModel.reconnects` — связь вернулась (§12 п. 66).
    var reconnects: Int
    var model: ChatModel
    /// Открыть просмотрщик (привязка `preview`; `MessageList` сам откладывает на `main.async`).
    var openPreview: (FilePreviewItem) -> Void
    /// Анимированная прокрутка к новой строке (`.anchorThenEnd`). Выключают тесты ленты.
    var animatesScrollToEnd: Bool = true
    /// Тест: лента решила докрутить к концу (`NewRowScroll`).
    var onScrollToEndDecided: (() -> Void)? = nil
    /// Тест: прокрутка к началу без жеста засчитана касанием (`LoadMoreGate.topObserved`).
    var onTopTouch: (() -> Void)? = nil
    /// §1.20: идёт подгрузка более ранних сообщений (`loadMore()`).
    var isLoadingMore: Bool = false
    /// §§1.5, 1.6: приветствие с быстрыми кнопками на пустой ленте (или при новом старте §1.22).
    var welcome: WelcomeUiState? = nil
    /// §1.9: пузырь «Печатает» в самом низу ленты.
    var operatorTyping: OperatorTypingUiState? = nil
    /// §1.18: язык и часовой пояс для разделителей дней.
    var language: String = "ru"
    var timeZone: TimeZone = .current
    var now: () -> Date = Date.init
    /// §1.19: видимость плашки «↓ Новое сообщение» по решению автомата ленты.
    var onNewMessagePillChange: ((Bool) -> Void)? = nil
}

/// Координатор ленты — данные таблицы (diffable), делегат таблицы и
/// прокрутки, применение снимков строк по планам автомата `ListScrollState`, кэш высот, состояние картинок строк,
/// поводы подгрузки истории (`LoadMoreGate`), разделители дней, `.older`, `.typing`, `.intro` и плашка «↓ Новое сообщение».
///
/// КРИТИЧНО для iOS 16: прямой `table.performBatchUpdates` при diffable data source запрещён — пересчёт высот и
/// обновление ячеек идут только через `snapshot.reconfigureItems` + `dataSource.apply(snapshot, animatingDifferences: false)`.
final class MessageTableCoordinator: NSObject, UITableViewDelegate, InvertedTableHost {

    let table: InvertedTableView
    private var dataSource: UITableViewDiffableDataSource<Int, String>!

    /// Автомат ленты. Internal — для тестов (`ListProbe`).
    private(set) var scrollState = ListScrollState()
    /// Поводы подгрузки истории.
    private(set) var gate = LoadMoreGate()
    let heights = RowHeightCache()

    // MARK: входные значения

    private weak var model: ChatModel?
    private var openPreview: (FilePreviewItem) -> Void = { _ in }
    private var animatesScrollToEnd = true
    private var onScrollToEndDecided: (() -> Void)?
    private var onTopTouch: (() -> Void)?
    private var onNewMessagePillChange: ((Bool) -> Void)?

    /// Строки-пузыри ленты сверху вниз (без повторов id) и по id.
    private(set) var rows: [BubbleRow] = []
    private var rowsById: [String: BubbleRow] = [:]
    /// Все элементы таблицы в визуальном порядке сверху вниз (`.older`, `.day`, `.message`, `.intro`, `.typing`).
    private(set) var feedItems: [FeedItem] = []
    private var feedItemsById: [String: FeedItem] = [:]

    private var tail = RowsTail([])
    /// Обработанный хвост (`RowsTail.remembered(after:)`), `nil` — снимка ещё не было.
    private var seenTail: RowsTail?
    private var primaryHex = Theme.neutralHeaderHex
    private var strings: Strings?
    private var hasMore = false
    private var isLoadingMore = false
    private var welcome: WelcomeUiState?
    private var operatorTyping: OperatorTypingUiState?
    private var language: String = "ru"
    private var timeZone: TimeZone = .current
    private(set) var isNewMessagePillVisible = false

    private var lastLoadMoreFinished: Int?
    private var lastReconnects: Int?
    private var appliedOnce = false
    private var shownOnce = false
    private var statusBarTouchCounted = false
    private var statusBarTapFirstId: String?
    private var startingScrollAnimation = false

    /// Состояние картинок строки по позиции в `row.attachments` — часть ключа кэша высот.
    private var imageStates: [String: [ImageSlotState]] = [:]
    /// §1.11: набор id развёрнутых пользователем длинных ответов (живёт, пока жив экран; очищается при опустошении ленты).
    private(set) var expandedIds: Set<String> = []
    private var actions: CellActions?
    private var actionsModel: ObjectIdentifier?

    /// Объявитель VoiceOver (`.announcement`) для `.older` (§1.20) и `.typing` (§1.9); подменяем в тестах.
    var announceVoiceOver: (String) -> Void = { text in
        guard !text.isEmpty else { return }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private var updating = 0
    private var viewportChange: AnchorSnapshot?
    private var preResize: (size: CGSize, anchor: AnchorSnapshot)?
    private var lastContentHeight: CGFloat?
    private var lastLegibility: UILegibilityWeight?
    private var lastSizeCategory: UIContentSizeCategory?
    private var rowResizeScheduled = false
    private var pendingResizeIds: Set<String> = []
    private var traitsCheckScheduled = false

    private(set) var abortedDecelerations = 0
    var onWillDisplayRow: ((IndexPath) -> Void)?

    var orientation: ListOrientation { table.orientation }
    var unownedOffsetCount: Int { scrollState.unownedOffsetCount }

    init(table: InvertedTableView) {
        self.table = table
        super.init()
        table.register(MessageCell.self, forCellReuseIdentifier: MessageCell.reuseIdentifier)
        table.register(DaySeparatorCell.self, forCellReuseIdentifier: DaySeparatorCell.reuseIdentifier)
        table.register(OlderHistoryCell.self, forCellReuseIdentifier: OlderHistoryCell.reuseIdentifier)
        table.register(OperatorTypingCell.self, forCellReuseIdentifier: OperatorTypingCell.reuseIdentifier)
        table.register(WelcomeIntroCell.self, forCellReuseIdentifier: WelcomeIntroCell.reuseIdentifier)

        dataSource = UITableViewDiffableDataSource<Int, String>(tableView: table) { [weak self] table, indexPath, id in
            guard let self, let item = self.feedItemsById[id] else {
                return table.dequeueReusableCell(withIdentifier: MessageCell.reuseIdentifier, for: indexPath)
            }
            return self.dequeueAndConfigureCell(in: table, at: indexPath, item: item)
        }
        dataSource.defaultRowAnimation = .none
        table.delegate = self
        table.host = self
    }

    func indexPath(forRowId id: String) -> IndexPath? {
        dataSource.indexPath(for: id)
    }

    // MARK: - Обновление

    /// Порядок фиксирован — (1) страховка жеста; (2) цвет/локаль; (3) строки и вспомогательные элементы таблицы
    /// (план, `apply`, восстановление); (4) `hasMore`, `loadMoreFinished`, `reconnects` и проверка повода.
    func update(input: MessageListInput) {
        updating += 1
        defer { updating -= 1 }
        if actionsModel != ObjectIdentifier(input.model) { actions = nil }
        model = input.model
        actionsModel = ObjectIdentifier(input.model)
        openPreview = input.openPreview
        animatesScrollToEnd = input.animatesScrollToEnd
        onScrollToEndDecided = input.onScrollToEndDecided
        onTopTouch = input.onTopTouch
        onNewMessagePillChange = input.onNewMessagePillChange

        // (1)
        runGestureLost()

        // (2) Цвет канала высоты не меняет; локаль/таймзона — меняет тексты и кэш высот.
        var reconfigureVisible = false
        if input.headerColorHex != primaryHex {
            primaryHex = input.headerColorHex
            reconfigureVisible = appliedOnce
        }
        if input.strings != strings || input.language != language || input.timeZone != timeZone {
            if strings != nil { heights.removeAll() }
            strings = input.strings
            language = input.language
            timeZone = input.timeZone
            reconfigureVisible = appliedOnce
        }

        let oldHasMore = hasMore
        let oldLoadingMore = isLoadingMore
        let oldWelcome = welcome
        let oldTyping = operatorTyping

        isLoadingMore = input.isLoadingMore
        welcome = input.welcome
        operatorTyping = input.operatorTyping

        // §1.20: во время подгрузки объявить текст строки для VoiceOver.
        if input.hasMore, input.isLoadingMore, !oldLoadingMore, !input.strings.loadingEarlier.isEmpty {
            announceVoiceOver(input.strings.loadingEarlier)
        }
        // §1.9: объявление «… печатает…» при появлении или смене подписи отправителя.
        if let typingLabel = input.operatorTyping?.accessibilityLabel,
           !typingLabel.isEmpty,
           typingLabel != oldTyping?.accessibilityLabel {
            announceVoiceOver(typingLabel)
        }

        // (3)
        let newRows = Self.deduplicated(input.rows)
        let newFeedItems = Self.makeFeedItems(
            rows: newRows,
            hasMore: input.hasMore,
            isLoadingMore: input.isLoadingMore,
            welcome: input.welcome,
            operatorTyping: input.operatorTyping,
            language: input.language,
            timeZone: input.timeZone,
            now: input.now(),
            strings: input.strings
        )
        let typingAppeared = (oldTyping == nil && input.operatorTyping != nil)
        let bottomAuxChanged = (oldTyping != input.operatorTyping) || (oldWelcome != input.welcome)

        if !appliedOnce || newRows != rows {
            applyRows(
                newRows,
                newFeedItems: newFeedItems,
                bottomAuxChanged: bottomAuxChanged,
                reconfigureVisible: reconfigureVisible
            )
        } else if newFeedItems != feedItems {
            let onlyOlderLoadingToggled = Self.isOnlyOlderLoadingToggle(old: feedItems, new: newFeedItems)
            if onlyOlderLoadingToggled && !reconfigureVisible {
                updateOlderLoadingInPlace(newFeedItems: newFeedItems, isLoading: input.isLoadingMore)
            } else {
                applyAuxiliaryChange(
                    newFeedItems: newFeedItems,
                    typingAppeared: typingAppeared,
                    reconfigureVisible: reconfigureVisible
                )
            }
        } else if reconfigureVisible {
            reconfigureRows(ids: visibleIds())
        }

        // (4) Повод подгрузки проверяется СТРОГО после применения строк к таблице.
        var check = false
        if input.hasMore != oldHasMore {
            hasMore = input.hasMore
            gate.hasMoreChanged()
            check = true
        }
        if let last = lastLoadMoreFinished, last != input.loadMoreFinished { check = true }
        lastLoadMoreFinished = input.loadMoreFinished
        if let last = lastReconnects, last != input.reconnects {
            gate.connectionReturned()
            reloadFailedImages()
            check = true
        }
        lastReconnects = input.reconnects
        if check { checkLoadMore() }
    }

    /// §12 п. 52: новый показ (и повторный `onAppear` того же вью) — гейт заново, `followsEnd`, лента в конец без анимации.
    func screenShown() {
        gate = LoadMoreGate()
        statusBarTouchCounted = false
        shownOnce = true
        scrollState.shown()
        setNewMessagePillVisible(false)
        if !rows.isEmpty { seenTail = RowsTail(rows) }
        updating += 1
        table.layoutIfNeeded()
        settleAtEnd()
        updating -= 1
        let g = geometry()
        observeTop(g, byScroll: false)
        checkLoadMore(g)
    }

    /// §1.19: нажатие на плашку «↓ Новое сообщение» — плашка гаснет, лента прокручивается к концу.
    func scrollToBottomFromNewMessagePill() {
        setNewMessagePillVisible(false)
        let g = geometry()
        let shouldAnimate = animatesScrollToEnd && !UIAccessibility.isReduceMotionEnabled
        if scrollState.requestUserScrollToEnd(geometry: g, animated: shouldAnimate) {
            startScrollAnimation(to: g.endOffset)
        } else {
            settleAtEnd()
        }
    }

    private func setNewMessagePillVisible(_ visible: Bool) {
        guard isNewMessagePillVisible != visible else { return }
        isNewMessagePillVisible = visible
        let callback = onNewMessagePillChange
        if let callback {
            DispatchQueue.main.async {
                callback(visible)
            }
        }
    }

    private func dismissNewMessagePillIfNearBottom(_ g: ListGeometry? = nil) {
        guard isNewMessagePillVisible else { return }
        if scrollState.followsEnd || (g ?? geometry()).nearBottom {
            setNewMessagePillVisible(false)
        }
    }

    // MARK: - Сборка и применение строк

    static func deduplicated(_ rows: [BubbleRow]) -> [BubbleRow] {
        var seen = Set<String>()
        var out: [BubbleRow] = []
        out.reserveCapacity(rows.count)
        var dropped = 0
        for r in rows {
            if seen.insert(r.id).inserted { out.append(r) } else { dropped += 1 }
        }
        if dropped > 0 { NSLog("[RevbackChatUI] лента: повтор id в снимке строк — отброшено %d", dropped) }
        return out
    }

    /// Собирает все строки таблицы в визуальном порядке сверху вниз (§§1.4–1.6, 1.9, 1.18, 1.20):
    /// `.older` (при `hasMore`) → `.day` + `.message` → `.intro` (`welcome`) → `.typing` (`operatorTyping`).
    static func makeFeedItems(
        rows: [BubbleRow],
        hasMore: Bool,
        isLoadingMore: Bool,
        welcome: WelcomeUiState?,
        operatorTyping: OperatorTypingUiState?,
        language: String,
        timeZone: TimeZone,
        now: Date,
        strings: Strings
    ) -> [FeedItem] {
        var items: [FeedItem] = []
        items.reserveCapacity(rows.count + 6)
        if hasMore && !rows.isEmpty {
            items.append(.older(isLoading: isLoadingMore))
        }
        let todayLabel = strings.today.isEmpty ? L10n.string(.today, language: language) : strings.today
        let yesterdayLabel = strings.yesterday.isEmpty ? L10n.string(.yesterday, language: language) : strings.yesterday
        let dayEntries = DaySeparators.withDaySeparators(
            items: rows,
            sentAtOf: \.sentAt,
            now: now,
            locale: DaySeparators.locale(for: language),
            timeZone: timeZone,
            todayStr: todayLabel,
            yesterdayStr: yesterdayLabel
        )
        for entry in dayEntries {
            switch entry {
            case .separator(let key, _, let label):
                items.append(.day(id: "__revback_day_\(key)__", label: label))
            case .item(let bubble):
                items.append(.message(bubble))
            }
        }
        if let welcome {
            items.append(.intro(welcome))
        }
        if let operatorTyping {
            items.append(.typing(operatorTyping))
        }
        return items
    }

    /// Идентификаторы в порядке таблицы: у `.inverted` индекс 0 — самый нижний визуально элемент (`.typing` или последнее сообщение),
    /// максимальный индекс — самый верхний визуально элемент (`.older` или верхняя плашка дня).
    private func tableIds(_ items: [FeedItem]) -> [String] {
        orientation == .inverted ? items.reversed().map(\.id) : items.map(\.id)
    }

    private func applyRows(
        _ newRows: [BubbleRow],
        newFeedItems: [FeedItem],
        bottomAuxChanged: Bool,
        reconfigureVisible: Bool
    ) {
        let oldRows = rows
        let oldRowsById = rowsById
        let oldFeedById = feedItemsById
        let oldSeen = seenTail
        let newTail = RowsTail(newRows)
        let before = geometry()
        let anchor = anchorSnapshot()
        let onlyPrepended = ListScrollState.onlyPrepended(old: oldRows, new: newRows)
        let decision = scrollState.planRows(
            seen: oldSeen,
            tail: newTail,
            whole: before.wholeListVisible,
            onlyPrepended: onlyPrepended,
            animates: animatesScrollToEnd
        )

        if newTail.firstMessageId == nil, tail.firstMessageId != nil {
            gate.listEmptied()
            seenTail = nil
            expandedIds.removeAll()
            setNewMessagePillVisible(false)
        } else if !(seenTail == nil && newRows.isEmpty) {
            seenTail = newTail.remembered(after: seenTail)
        }

        // §1.19 Плашка «↓ Новое сообщение» вешается на решение автомата ленты:
        // у низа или своё сообщение → докрутка без плашки; новый чужой ответ не у низа → плашка без рывка ленты.
        if newRows.isEmpty || decision.decidedScroll || decision.plan == .end || scrollState.followsEnd {
            setNewMessagePillVisible(false)
        } else if let oldSeen,
                  let lastRow = newRows.last,
                  !lastRow.isMine,
                  !oldSeen.ids.contains(lastRow.id) {
            setNewMessagePillVisible(true)
        }

        if decision.decidedScroll { onScrollToEndDecided?() }
        if decision.abortDeceleration { abortDeceleration() }

        var byId: [String: BubbleRow] = [:]
        byId.reserveCapacity(newRows.count)
        for r in newRows { byId[r.id] = r }
        rows = newRows
        rowsById = byId
        tail = newTail
        imageStates = Self.keptImageStates(imageStates, old: oldRowsById, new: byId)

        var feedById: [String: FeedItem] = [:]
        feedById.reserveCapacity(newFeedItems.count)
        for item in newFeedItems { feedById[item.id] = item }
        feedItems = newFeedItems
        feedItemsById = feedById

        applyDiffableSnapshot(
            items: newFeedItems,
            oldById: oldFeedById,
            newById: feedById,
            reconfigureVisible: reconfigureVisible
        )
        appliedOnce = true
        ListTrace.log("rows \(oldRows.count)→\(newRows.count) plan=\(decision.plan) follows=\(scrollState.followsEnd)")

        let effectivePlan: UpdatePlan = (decision.plan == .keep && bottomAuxChanged) ? .anchor : decision.plan
        execute(effectivePlan, anchor: anchor)
        storeVisibleHeights()
        handle(decision.gate)
        let g = geometry()
        dismissNewMessagePillIfNearBottom(g)
        observeTop(g, byScroll: false)
        checkLoadMore(g)
    }

    /// Обновление вспомогательных строк (`.older`, `.typing`, `.intro`, `.day`) при неизменных сообщениях `rows`:
    /// - появление `.typing` у низа (`followsEnd`) докручивает к нему, а при чтении выше — сохраняет якорь чтения и не зовёт плашку;
    /// - изменение/исчезновение `.older` при `hasMore == false` сохраняет якорь чтения без скачка.
    private func applyAuxiliaryChange(
        newFeedItems: [FeedItem],
        typingAppeared: Bool,
        reconfigureVisible: Bool
    ) {
        let oldFeedById = feedItemsById
        let anchor = anchorSnapshot()

        var feedById: [String: FeedItem] = [:]
        feedById.reserveCapacity(newFeedItems.count)
        for item in newFeedItems { feedById[item.id] = item }
        feedItems = newFeedItems
        feedItemsById = feedById

        applyDiffableSnapshot(
            items: newFeedItems,
            oldById: oldFeedById,
            newById: feedById,
            reconfigureVisible: reconfigureVisible
        )
        appliedOnce = true

        if typingAppeared {
            if !scrollState.interacting && scrollState.followsEnd {
                execute(.anchorThenEnd(animated: animatesScrollToEnd), anchor: anchor)
            } else {
                execute(.anchor, anchor: anchor)
            }
        } else if scrollState.statusBarScrolling {
            execute(.keep, anchor: anchor)
        } else {
            let plan = scrollState.planRowResize()
            execute(plan, anchor: anchor)
        }
        storeVisibleHeights()
        let g = geometry()
        dismissNewMessagePillIfNearBottom(g)
        observeTop(g, byScroll: false)
        checkLoadMore(g)
    }

    private static func isOnlyOlderLoadingToggle(old: [FeedItem], new: [FeedItem]) -> Bool {
        guard old.count == new.count, !old.isEmpty else { return false }
        guard case .older(let a) = old[0], case .older(let b) = new[0], a != b else { return false }
        return Array(old.dropFirst()) == Array(new.dropFirst())
    }

    /// Переключает видимость спиннера и текста в `.older` без изменения высоты строки и без обрыва идущих анимаций прокрутки.
    private func updateOlderLoadingInPlace(newFeedItems: [FeedItem], isLoading: Bool) {
        var feedById: [String: FeedItem] = [:]
        feedById.reserveCapacity(newFeedItems.count)
        for item in newFeedItems { feedById[item.id] = item }
        feedItems = newFeedItems
        feedItemsById = feedById

        let activeStrings = strings ?? L10n.strings(language: language)
        if let ip = dataSource.indexPath(for: FeedItem.olderRowId),
           let cell = table.cellForRow(at: ip) as? OlderHistoryCell {
            cell.configure(isLoading: isLoading, text: activeStrings.loadingEarlier, primaryHex: primaryHex)
        }
    }

    private func applyDiffableSnapshot(
        items: [FeedItem],
        oldById: [String: FeedItem],
        newById: [String: FeedItem],
        reconfigureVisible: Bool
    ) {
        let widthBefore = effectiveTableWidth
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(tableIds(items), toSection: 0)
        var reconfigure = Set(items.compactMap { item -> String? in
            guard let old = oldById[item.id], old != item else { return nil }
            return item.id
        })
        if reconfigureVisible {
            reconfigure.formUnion(visibleIds().filter { newById[$0] != nil })
        }
        if !reconfigure.isEmpty {
            snapshot.reconfigureItems(Array(reconfigure))
        }

        scrollState.beginProgrammatic()
        UIView.performWithoutAnimation {
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        table.layoutIfNeeded()
        scrollState.endProgrammatic()
        if abs(effectiveTableWidth - widthBefore) > 0.5, effectiveTableWidth > 0 {
            remeasureForWidth()
        }
    }

    /// Перенастроить строки на месте (цвет, локаль, картинки после возврата связи) и перемерить.
    private func reconfigureRows(ids: [String]) {
        let present = ids.filter { feedItemsById[$0] != nil }
        guard !present.isEmpty else { return }
        updating += 1
        defer { updating -= 1 }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(present)
        let anchor = anchorSnapshot()
        let plan = scrollState.planRowResize()
        scrollState.beginProgrammatic()
        UIView.performWithoutAnimation {
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        table.layoutIfNeeded()
        scrollState.endProgrammatic()
        execute(plan, anchor: anchor)
        storeVisibleHeights()
        let g = geometry()
        dismissNewMessagePillIfNearBottom(g)
        observeTop(g, byScroll: false)
        checkLoadMore(g)
    }

    // MARK: - Исполнение планов

    private func execute(_ plan: UpdatePlan, anchor: AnchorSnapshot?) {
        switch plan {
        case .keep:
            if orientation == .normal {
                restoreAnchor(anchor, assign: scrollState.interacting)
            } else {
                // Если исчезла верхняя строка `.older` и смещение вышло за новый `startOffset`, поджимаем в пределы.
                let g = geometry()
                let clamped = g.clamped(g.offsetY)
                if abs(clamped - g.offsetY) > 0.5 {
                    setOffset(clamped, assign: scrollState.interacting)
                }
            }
            scrollState.contentSettled(geometry: geometry())
        case .anchor:
            if !scrollState.statusBarScrolling { restoreAnchor(anchor, assign: scrollState.interacting) }
            scrollState.contentSettled(geometry: geometry())
        case .end:
            settleAtEnd()
        case .anchorThenEnd(let animated):
            restoreAnchor(anchor, assign: false)
            scrollToEnd(animated: animated)
        }
    }

    private func restoreAnchor(_ anchor: AnchorSnapshot?, assign: Bool) {
        guard let anchor, let pick = anchor.pickAnchor(surviving: Set(feedItemsById.keys)),
              let indexPath = dataSource.indexPath(for: pick.id) else {
            let g = geometry()
            let clamped = g.clamped(g.offsetY)
            if abs(clamped - g.offsetY) > 0.5 { setOffset(clamped, assign: assign) }
            return
        }
        for _ in 0..<2 {
            let g = geometry()
            let target = g.restoredOffset(anchorFrame: table.rectForRow(at: indexPath), distance: pick.distance)
            guard abs(target - g.offsetY) > 0.5 else { break }
            setOffset(target, assign: assign)
            scrollState.beginProgrammatic()
            table.layoutIfNeeded()
            scrollState.endProgrammatic()
        }
    }

    private func setOffset(_ y: CGFloat, assign: Bool) {
        scrollState.beginProgrammatic()
        let point = CGPoint(x: table.contentOffset.x, y: y)
        if assign {
            table.contentOffset = point
        } else {
            table.setContentOffset(point, animated: false)
        }
        scrollState.endProgrammatic()
    }

    private func settleAtEnd() {
        for _ in 0..<2 {
            let end = geometry().endOffset
            guard abs(table.contentOffset.y - end) > 0.01 else { break }
            setOffset(end, assign: false)
            scrollState.beginProgrammatic()
            table.layoutIfNeeded()
            scrollState.endProgrammatic()
        }
    }

    private func scrollToEnd(animated: Bool) {
        let g = geometry()
        guard animated else {
            settleAtEnd()
            return
        }
        if scrollState.beginAnimatedScrollToEnd(geometry: g) {
            startScrollAnimation(to: g.endOffset)
        }
    }

    private func startScrollAnimation(to y: CGFloat) {
        startingScrollAnimation = true
        table.setContentOffset(CGPoint(x: table.contentOffset.x, y: y), animated: true)
        startingScrollAnimation = false
    }

    private func abortDeceleration() {
        abortedDecelerations += 1
        setOffset(table.contentOffset.y, assign: false)
    }

    // MARK: - Геометрия

    func geometry() -> ListGeometry {
        var g = table.geometry
        let count = table.numberOfSections > 0 ? table.numberOfRows(inSection: 0) : 0
        if count > 0 {
            let oldest = orientation == .inverted ? count - 1 : 0
            g.oldestRowFrame = table.rectForRow(at: IndexPath(row: oldest, section: 0))
        }
        return g
    }

    private func anchorSnapshot(boundsHeight: CGFloat? = nil) -> AnchorSnapshot {
        let frames: [AnchorSnapshot.RowFrame] = (table.indexPathsForVisibleRows ?? []).compactMap { ip in
            guard let id = dataSource.itemIdentifier(for: ip), let item = feedItemsById[id] else { return nil }
            return AnchorSnapshot.RowFrame(
                id: id,
                isWelcome: item.isAuxiliaryForAnchor,
                frame: table.rectForRow(at: ip)
            )
        }
        return AnchorSnapshot(
            orientation: orientation,
            offsetY: table.contentOffset.y,
            boundsHeight: boundsHeight ?? table.bounds.height,
            rows: frames
        )
    }

    private func visibleIds() -> [String] {
        (table.indexPathsForVisibleRows ?? []).compactMap { dataSource.itemIdentifier(for: $0) }
    }

    // MARK: - Подгрузка истории

    private func observeTop(_ g: ListGeometry, byScroll: Bool, statusBar: Bool = false) {
        let spent = byScroll && statusBar && statusBarTouchCounted
        if spent {
            var probe = gate
            if probe.topObserved(visible: g.topVisible, firstMessageId: tail.firstMessageId, byScroll: true) {
                ListTrace.log("top by status bar again — tap already counted, first=\(tail.firstMessageId ?? "nil")")
            }
        }
        if gate.topObserved(visible: g.topVisible, firstMessageId: tail.firstMessageId, byScroll: byScroll && !spent) {
            if statusBar { statusBarTouchCounted = true }
            onTopTouch?()
        }
    }

    func checkLoadMore(_ geometry: ListGeometry? = nil) {
        guard shownOnce, !rows.isEmpty else { return }
        let g = geometry ?? self.geometry()
        guard gate.shouldLoad(
            topVisible: g.topVisible,
            wholeListVisible: g.wholeListVisible,
            hasMore: hasMore,
            firstMessageId: tail.firstMessageId
        ) else { return }
        ListTrace.log("loadMore first=\(tail.firstMessageId ?? "nil")")
        DispatchQueue.main.async { [weak self] in
            guard let self, let model = self.model else { return }
            if !model.loadMore() { self.gate.requestDropped() }
        }
    }

    private func handle(_ events: [GateEvent]) {
        for event in events {
            switch event {
            case .gestureChanged:
                if gate.gestureChanged() { checkLoadMore() }
            case .gestureEnded:
                gate.gestureEnded()
            case .checkLoadMore:
                checkLoadMore()
            }
        }
    }

    // MARK: - Жест и страховка

    private func runGestureLost() {
        guard scrollState.interacting else { return }
        perform(scrollState.gestureLost(live: table.gestureLive, geometry: geometry()))
    }

    private func perform(_ action: DragEndAction) {
        if action.abortDeceleration { abortDeceleration() }
        if let plan = action.plan { execute(plan, anchor: anchorSnapshot()) }
        dismissNewMessagePillIfNearBottom()
        handle(action.gate)
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === table else { return }
        handle(scrollState.dragBegan(geometry: geometry()))
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard scrollView === table else { return }
        if scrollState.dragWillEnd() {
            targetContentOffset.pointee.y = geometry().clamped(table.contentOffset.y)
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === table else { return }
        perform(scrollState.dragEnded(willDecelerate: decelerate, geometry: geometry()))
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === table else { return }
        scrollState.decelerationBegan()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === table else { return }
        perform(scrollState.decelerationEnded(geometry: geometry()))
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === table else { return }
        runGestureLost()
        let g = geometry()
        let unownedBefore = scrollState.unownedOffsetCount
        let kind: ScrollKind = table.isInLayoutPass || table.isResizing
            ? .programmatic : scrollState.scrolled(geometry: g)
        if scrollState.unownedOffsetCount != unownedBefore {
            ListTrace.log("unowned offset #\(scrollState.unownedOffsetCount) y=\(g.offsetY) h=\(g.boundsHeight)")
        }
        if kind != .programmatic, g.nearBottom {
            setNewMessagePillVisible(false)
        }
        observeTop(g, byScroll: kind == .withoutGesture,
                   statusBar: kind == .withoutGesture && scrollState.statusBarScrolling)
        guard updating == 0 else { return }
        checkLoadMore(g)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === table else { return }
        guard !startingScrollAnimation else {
            ListTrace.log("scroll animation interrupted by a new one — flags kept")
            return
        }
        if scrollState.statusBarScrolling {
            let g = geometry()
            if tail.firstMessageId != statusBarTapFirstId {
                if !g.topVisible { ListTrace.log("status bar: page arrived mid-animation — top not re-sent") }
            } else if !g.topVisible, abs(g.startOffset - g.offsetY) > 0.5 {
                table.setContentOffset(CGPoint(x: table.contentOffset.x, y: g.startOffset), animated: false)
            }
        }
        let g = geometry()
        let ended = scrollState.scrollAnimationEnded(geometry: g)
        ListTrace.log("scroll animation ended kind=\(String(describing: ended)) y=\(g.offsetY) top=\(g.topVisible)")
        dismissNewMessagePillIfNearBottom(g)
        if ended == .withoutGesture {
            observeTop(g, byScroll: true, statusBar: true)
        }
        checkLoadMore(g)
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool { false }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        guard let id = dataSource.itemIdentifier(for: indexPath), let item = feedItemsById[id] else {
            return Theme.photoPlaceholderHeight
        }
        let rowStates = item.bubbleRow.map(states(for:)) ?? []
        let expanded = item.bubbleRow.map { expandedIds.contains($0.id) } ?? false
        return heights.estimatedHeight(
            item: item,
            width: contentWidth,
            imageStates: rowStates,
            legibilityWeight: legibility,
            isExpanded: expanded
        )
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        onWillDisplayRow?(indexPath)
        guard let id = dataSource.itemIdentifier(for: indexPath), let item = feedItemsById[id] else { return }
        store(height: cell.bounds.height, item: item)
    }

    // MARK: - InvertedTableHost

    func tableSizeWillChange(to new: CGSize) {
        if let pending = preResize, pending.size == table.lastLayoutSize { return }
        let size = table.bounds.size
        guard size == table.lastLayoutSize else {
            preResize = nil
            return
        }
        preResize = (size, anchorSnapshot())
    }

    func tableViewportWillChange(from old: CGSize, to new: CGSize) {
        if let pending = preResize, pending.size == old {
            viewportChange = pending.anchor
        } else {
            viewportChange = anchorSnapshot(boundsHeight: old.height)
        }
        preResize = nil
    }

    func tableViewportDidChange(from old: CGSize, to new: CGSize) {
        guard let anchor = viewportChange else { return }
        viewportChange = nil
        updating += 1
        defer { updating -= 1 }
        guard appliedOnce else { return }
        let hadAnimation = scrollState.animatingToEnd || scrollState.statusBarScrolling
        let fresh = old.height <= 0 || old.width <= 0
        if old.width != new.width { remeasureForWidth() }
        let plan = scrollState.planResize(
            viewportShrank: !fresh && new.height < old.height,
            viewportGrew: !fresh && new.height > old.height
        )
        ListTrace.log("viewport \(old)→\(new) plan=\(plan) follows=\(scrollState.followsEnd) "
                      + "unowned=\(scrollState.unownedOffsetCount)")
        switch plan {
        case .end:
            setOffset(geometry().endOffset, assign: !hadAnimation)
        case .anchor:
            restoreAnchor(anchor, assign: scrollState.interacting || !hadAnimation)
            scrollState.contentSettled(geometry: geometry())
        case .keep, .anchorThenEnd:
            execute(plan, anchor: anchor)
        }
        storeVisibleHeights()
        let g = geometry()
        dismissNewMessagePillIfNearBottom(g)
        observeTop(g, byScroll: false)
        checkLoadMore(g)
    }

    func tableLayoutPassFinished() {
        let h = table.contentSize.height
        if lastContentHeight != h {
            lastContentHeight = h
            if updating == 0, viewportChange == nil, !scrollState.isProgrammatic, appliedOnce { checkLoadMore() }
        }
        scheduleTraitsCheckIfNeeded()
    }

    func tableAccessibilityScrollWillBegin() {
        scrollState.beginAccessibilityScroll()
    }

    func tableAccessibilityScrolled() {
        let g = geometry()
        scrollState.accessibilityScrolled(geometry: g)
        dismissNewMessagePillIfNearBottom(g)
        observeTop(g, byScroll: true)
        checkLoadMore(g)
    }

    func statusBarTapped() {
        let g = geometry()
        ListTrace.log("status bar tap y=\(g.offsetY) start=\(g.startOffset) animating=\(scrollState.statusBarScrolling)")
        if scrollState.beginStatusBarScroll(geometry: g) {
            statusBarTouchCounted = false
            statusBarTapFirstId = tail.firstMessageId
            startScrollAnimation(to: g.startOffset)
        }
    }

    // MARK: - Доступность: фокус элемента

    func accessibilityFocused(rowId: String) {
        guard let ip = dataSource.indexPath(for: rowId) else { return }
        let visible = (table.indexPathsForVisibleRows ?? []).map(\.row)
        guard let lo = visible.min(), let hi = visible.max() else { return }
        let count = table.numberOfSections > 0 ? table.numberOfRows(inSection: 0) : 0
        guard (ip.row == lo && lo > 0) || (ip.row == hi && hi < count - 1) else { return }
        scrollState.cancelScrollAnimations()
        scrollState.beginFocusScroll()
        table.scrollToRow(at: ip, at: .middle, animated: false)
        table.layoutIfNeeded()
        let g = geometry()
        scrollState.focusScrolled(geometry: g)
        dismissNewMessagePillIfNearBottom(g)
        observeTop(g, byScroll: true)
        checkLoadMore(g)
    }

    // MARK: - Ячейки, картинки, кэш высот

    private var sideInsets: UIEdgeInsets {
        (table.superview as? MessageListContainerView)?.sideSafeInsets ?? .zero
    }

    private var effectiveTableWidth: CGFloat {
        if table.bounds.width > 0 { return table.bounds.width }
        return table.superview?.bounds.width ?? 0
    }

    var contentWidth: CGFloat {
        let s = sideInsets
        return max(0, effectiveTableWidth - s.left - s.right)
    }

    private var legibility: UILegibilityWeight { BubbleStyle.legibility(table.traitCollection) }

    private func states(for row: BubbleRow) -> [ImageSlotState] {
        if let s = imageStates[row.id] { return s }
        guard row.attachments.contains(where: { $0.kind != .file }) else { return [] }
        return MessageCell.initialImageStates(row: row, actions: cellActions)
    }

    private func store(height: CGFloat, item: FeedItem) {
        guard height > 0, contentWidth > 0 else { return }
        switch item {
        case .message(let row):
            let key = RowHeightCache.contentKey(
                row: row,
                imageStates: states(for: row),
                legibilityWeight: legibility,
                isExpanded: expandedIds.contains(row.id)
            )
            heights.store(id: row.id, width: contentWidth, key: key, height: height)
        case .older, .day, .intro, .typing:
            heights.storeAuxiliary(item: item, width: contentWidth, legibilityWeight: legibility, height: height)
        }
    }

    private func storeVisibleHeights() {
        for ip in table.indexPathsForVisibleRows ?? [] {
            guard let cell = table.cellForRow(at: ip),
                  let id = dataSource.itemIdentifier(for: ip),
                  let item = feedItemsById[id] else { continue }
            store(height: cell.bounds.height, item: item)
        }
    }

    private func cellSideHorizontalInsets() -> (leading: CGFloat, trailing: CGFloat) {
        let s = sideInsets
        let rtl = table.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let leading = MessageCell.listHorizontalPadding + (rtl ? s.right : s.left)
        let trailing = MessageCell.listHorizontalPadding + (rtl ? s.left : s.right)
        return (leading, trailing)
    }

    private func dequeueAndConfigureCell(
        in table: UITableView,
        at indexPath: IndexPath,
        item: FeedItem
    ) -> UITableViewCell {
        let mirror: CGAffineTransform = orientation == .inverted ? InvertedTableView.mirrorY : .identity
        let (leading, trailing) = cellSideHorizontalInsets()
        let activeStrings = strings ?? L10n.strings(language: language)

        switch item {
        case .message(let row):
            let cell = table.dequeueReusableCell(withIdentifier: MessageCell.reuseIdentifier, for: indexPath)
            if let messageCell = cell as? MessageCell {
                configureMessageCell(messageCell, row: row, leading: leading, trailing: trailing, strings: activeStrings)
            }
            return cell

        case .day(_, let label):
            let cell = table.dequeueReusableCell(withIdentifier: DaySeparatorCell.reuseIdentifier, for: indexPath)
            cell.contentView.transform = mirror
            (cell as? DaySeparatorCell)?.configure(label: label)
            return cell

        case .older(let isLoading):
            let cell = table.dequeueReusableCell(withIdentifier: OlderHistoryCell.reuseIdentifier, for: indexPath)
            cell.contentView.transform = mirror
            (cell as? OlderHistoryCell)?.configure(
                isLoading: isLoading,
                text: activeStrings.loadingEarlier,
                primaryHex: primaryHex
            )
            return cell

        case .typing(let typing):
            let cell = table.dequeueReusableCell(withIdentifier: OperatorTypingCell.reuseIdentifier, for: indexPath)
            cell.contentView.transform = mirror
            (cell as? OperatorTypingCell)?.configure(
                typing: typing,
                leadingInset: leading,
                trailingInset: trailing
            )
            return cell

        case .intro(let welcome):
            let cell = table.dequeueReusableCell(withIdentifier: WelcomeIntroCell.reuseIdentifier, for: indexPath)
            cell.contentView.transform = mirror
            let modelRef = model
            (cell as? WelcomeIntroCell)?.configure(
                welcome: welcome,
                primaryHex: primaryHex,
                listWidth: effectiveTableWidth,
                leadingInset: leading,
                trailingInset: trailing,
                onQuickReply: { [weak modelRef] reply in
                    DispatchQueue.main.async {
                        modelRef?.sendQuickReply(reply)
                    }
                }
            )
            return cell
        }
    }

    private func configureMessageCell(
        _ cell: MessageCell,
        row: BubbleRow,
        leading: CGFloat,
        trailing: CGFloat,
        strings: Strings
    ) {
        cell.contentView.transform = orientation == .inverted ? InvertedTableView.mirrorY : .identity
        let actions = cellActions
        let states = MessageCell.initialImageStates(row: row, actions: actions)
        if cell.bubble.row?.id == row.id,
           Self.failureForgotten(previous: cell.bubble.attachmentsView.slots.map(\.state), now: states) {
            var blank = row
            blank.attachments = []
            cell.configure(
                row: blank,
                primaryHex: primaryHex,
                strings: strings,
                listWidth: effectiveTableWidth,
                leadingInset: leading,
                trailingInset: trailing,
                actions: actions
            )
        }
        cell.configure(
            row: row,
            primaryHex: primaryHex,
            strings: strings,
            listWidth: effectiveTableWidth,
            leadingInset: leading,
            trailingInset: trailing,
            actions: actions
        )
        imageStates[row.id] = cell.bubble.attachmentsView.slots.map(\.state)
    }

    static func keptImageStates(_ states: [String: [ImageSlotState]], old: [String: BubbleRow],
                                new: [String: BubbleRow]) -> [String: [ImageSlotState]] {
        states.filter { id, _ in
            guard let row = new[id] else { return false }
            return old[id]?.attachments == row.attachments
        }
    }

    static func failureForgotten(previous: [ImageSlotState], now: [ImageSlotState]) -> Bool {
        zip(previous, now).contains { $0 == .failed && $1 != .failed }
    }

    private func remeasureForWidth() {
        var snapshot = dataSource.snapshot()
        guard !snapshot.itemIdentifiers.isEmpty else { return }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        scrollState.beginProgrammatic()
        UIView.performWithoutAnimation {
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        table.layoutIfNeeded()
        scrollState.endProgrammatic()
    }

    private func reloadFailedImages() {
        model?.forgetImageFailures()
        let failed = imageStates.filter { $0.value.contains(.failed) }.map(\.key)
        guard !failed.isEmpty else { return }
        for id in failed { imageStates[id] = nil }
        reconfigureRows(ids: failed)
    }

    private func imageSettled(rowId: String, index: Int32, state: ImageSlotState) {
        guard let row = rowsById[rowId] else { return }
        let old = states(for: row)
        let new = MessageCell.settling(old, row: row, index: index, state: state)
        imageStates[rowId] = new
        guard new != old else { return }
        resizeRows(ids: [rowId])
    }

    func resizeRows(ids: [String]? = nil) {
        reconfigureRows(ids: ids ?? visibleIds())
    }

    private func scheduleRowResize(id: String) {
        pendingResizeIds.insert(id)
        guard !rowResizeScheduled else { return }
        rowResizeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.rowResizeScheduled = false
            let ids = Array(self.pendingResizeIds.union(self.visibleIds()))
            self.pendingResizeIds.removeAll()
            self.resizeRows(ids: ids)
        }
    }

    private func scheduleTraitsCheckIfNeeded() {
        let weight = legibility
        let category = table.traitCollection.preferredContentSizeCategory
        guard lastLegibility != nil else {
            lastLegibility = weight
            lastSizeCategory = category
            return
        }
        guard weight != lastLegibility || category != lastSizeCategory, !traitsCheckScheduled else { return }
        traitsCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.traitsCheckScheduled = false
            let weight = self.legibility
            let category = self.table.traitCollection.preferredContentSizeCategory
            if category != self.lastSizeCategory { self.heights.contentSizeCategoryDidChange() }
            self.lastLegibility = weight
            self.lastSizeCategory = category
            self.reconfigureRows(ids: self.visibleIds())
        }
    }

    private var cellActions: CellActions {
        if let actions { return actions }
        let made = makeActions()
        actions = made
        return made
    }

    private func makeActions() -> CellActions {
        let model = self.model
        var a = CellActions(
            retry: { [weak model] id in DispatchQueue.main.async { model?.retry(id: id) } },
            cancel: { [weak model] id in DispatchQueue.main.async { model?.cancel(id: id) } },
            cachedImage: { [weak model] id, index in model?.cachedImage(messageId: id, index: index) },
            cachedLocalImage: { [weak model] uri in model?.cachedLocalImage(uri: uri) },
            image: { [weak model] id, index in await model?.image(messageId: id, index: index) },
            localImage: { [weak model] uri in await model?.localImage(uri: uri) },
            bytes: { [weak model] id, index in await model?.bytes(messageId: id, index: index) },
            previewSession: model?.previewSession ?? "",
            openPreview: { [weak self] item in self?.openPreview(item) },
            imageSettled: { [weak self] id, index, state in self?.imageSettled(rowId: id, index: index, state: state) },
            accessibilityFocused: { [weak self] id in self?.accessibilityFocused(rowId: id) }
        )
        a.imageFailed = { [weak model] id, index in model?.imageFailed(messageId: id, index: index) ?? false }
        a.rememberImageFailure = { [weak model] id, index in
            model?.rememberImageFailure(messageId: id, index: index)
        }
        a.contentHeightChanged = { [weak self] id in self?.scheduleRowResize(id: id) }
        a.cachedThumbnail = { [weak model] id, index in model?.cachedThumbnail(messageId: id, index: index) }
        a.thumbnail = { [weak model] id, index in await model?.thumbnail(messageId: id, index: index) }
        a.thumbnailFailed = { [weak model] id, index in model?.thumbnailFailed(messageId: id, index: index) ?? false }
        a.toggleCopy = { [weak model] id in DispatchQueue.main.async { model?.toggleCopy(messageId: id) } }
        a.copyMessage = { [weak model] id in DispatchQueue.main.async { model?.copyMessage(id) } }
        a.retryPending = { [weak model] localId in DispatchQueue.main.async { model?.retryPending(localMessageId: localId) } }
        a.cancelPendingUpload = { [weak model] localId, itemId in
            DispatchQueue.main.async { model?.cancelPendingUpload(localMessageId: localId, itemId: itemId) }
        }
        a.isExpanded = { [weak self] id in self?.expandedIds.contains(id) ?? false }
        a.setExpanded = { [weak self] id, expanded in
            DispatchQueue.main.async {
                guard let self else { return }
                if expanded {
                    self.expandedIds.insert(id)
                } else {
                    self.expandedIds.remove(id)
                }
                self.resizeRows(ids: [id])
            }
        }
        return a
    }
}
