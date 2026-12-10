import SwiftUI
import UIKit

private struct RootGlobalMaxYKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() {
            value = next
        }
    }
}

/// Встраиваемый экран чата. `onClose == nil` → крестика в шапке нет (спека §3, строка 53).
public struct RevbackChatView: View {

    static let newPillBaseBottom: CGFloat = 84
    static let toastBaseBottom: CGFloat = 86
    static let overlayAboveComposerGap: CGFloat = 8

    private let onClose: (() -> Void)?
    @StateObject private var model: ChatModel
    /// Какой пикер открыт листом (§5 п. 6): `nil` — ни один.
    @State private var picker: PickerKind?
    @State private var preview: FilePreviewItem?
    @State private var containerSafeAreaBottom: CGFloat = 0
    @State private var keyboardOverlap: CGFloat = 0
    @State private var rootGlobalMaxY: CGFloat? = nil
    @State private var composerCardGlobalMinY: CGFloat? = nil
    @State private var showNewMessagePill = false
    @State private var lastToastMessage = ""
    @State private var lastAnnouncedToastId: Int? = nil
    @State private var listLink = MessageListLink()

    /// Пункты меню скрепки (§12 п. 51).
    enum PickerKind: Identifiable {
        case media, file
        var id: Self { self }
    }

    public init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
        _model = StateObject(wrappedValue: ChatModel(backend: LiveChatBackend()))
    }

    /// Точка входа для тестов и превью с подменённым бэкендом.
    init(onClose: (() -> Void)?, model: ChatModel) {
        self.onClose = onClose
        _model = StateObject(wrappedValue: model)
    }

    /// Высота от физического низа контейнера до точки на `8 pt` выше верхнего края карточки композера (§1.16, §1.19).
    static func aboveComposerOffset(
        composerVisible: Bool,
        rootGlobalMaxY: CGFloat?,
        composerCardGlobalMinY: CGFloat?
    ) -> CGFloat {
        guard composerVisible,
              let rootMaxY = rootGlobalMaxY,
              let cardMinY = composerCardGlobalMinY,
              rootMaxY > 0 else {
            return 0
        }
        return max(0, rootMaxY - cardMinY) + overlayAboveComposerGap
    }

    static func newPillBottomOffset(
        keyboardOverlap: CGFloat,
        aboveComposer: CGFloat
    ) -> CGFloat {
        max(max(0, keyboardOverlap) + newPillBaseBottom, aboveComposer)
    }

    static func toastBottomOffset(
        keyboardOverlap: CGFloat,
        aboveComposer: CGFloat
    ) -> CGFloat {
        max(max(0, keyboardOverlap) + toastBaseBottom, aboveComposer)
    }

    public var body: some View {
        let state = model.ui
        let aboveComposer = Self.aboveComposerOffset(
            composerVisible: state.composerVisible,
            rootGlobalMaxY: rootGlobalMaxY,
            composerCardGlobalMinY: composerCardGlobalMinY
        )
        let newPillBottom = Self.newPillBottomOffset(
            keyboardOverlap: keyboardOverlap,
            aboveComposer: aboveComposer
        )
        let toastBottom = Self.toastBottomOffset(
            keyboardOverlap: keyboardOverlap,
            aboveComposer: aboveComposer
        )

        VStack(spacing: 0) {
            ChatHeader(
                state: state,
                onClose: onClose
            )
            .background(Theme.panelBg.ignoresSafeArea(edges: .top))

            if state.offlineVisible {
                OfflineBar(text: state.strings.offline)
            }

            // §1.3: ошибки вложений и «Чат временно недоступен»
            if let error = state.errorBar {
                ErrorBar(text: error)
            }

            content(state)
        }
        .background(
            ContainerSafeAreaProbe { insets, kbOverlap in
                if abs(containerSafeAreaBottom - insets.bottom) > 0.5 {
                    containerSafeAreaBottom = insets.bottom
                }
                if abs(keyboardOverlap - kbOverlap) > 0.5 {
                    keyboardOverlap = kbOverlap
                }
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
        .background(
            GeometryReader { fullGeo in
                Color.clear.preference(
                    key: RootGlobalMaxYKey.self,
                    value: fullGeo.frame(in: .global).maxY
                )
            }
            .ignoresSafeArea()
        )
        .background(Theme.panelBg.ignoresSafeArea())
        // §1.13: композер над нижней safe-area / клавиатурой
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if state.composerVisible {
                Composer(
                    state: state,
                    model: model,
                    onAttachMedia: { picker = .media },
                    onAttachFile: { picker = .file },
                    containerSafeAreaBottom: containerSafeAreaBottom,
                    keyboardOverlap: keyboardOverlap
                )
            }
        }
        .overlay(alignment: .bottom) {
            overlaysLayer(
                state: state,
                newPillBottom: newPillBottom,
                toastBottom: toastBottom
            )
        }
        .onPreferenceChange(RootGlobalMaxYKey.self) { maxY in
            if let maxY, abs((rootGlobalMaxY ?? -1) - maxY) > 0.5 {
                rootGlobalMaxY = maxY
            }
        }
        .onPreferenceChange(ComposerCardMinYKey.self) { minY in
            if let minY {
                if abs((composerCardGlobalMinY ?? -1) - minY) > 0.5 {
                    composerCardGlobalMinY = minY
                }
            } else if composerCardGlobalMinY != nil {
                composerCardGlobalMinY = nil
            }
        }
        .onChange(of: state.mode == .unavailable) { isUnavailable in
            if isUnavailable && showNewMessagePill {
                showNewMessagePill = false
            }
        }
        .onChange(of: state.toast) { toast in
            if let toast {
                lastToastMessage = toast.message
                if lastAnnouncedToastId != toast.id {
                    lastAnnouncedToastId = toast.id
                    UIAccessibility.post(notification: .announcement, argument: toast.message)
                }
            }
        }
        .onAppear {
            if let toast = state.toast {
                lastToastMessage = toast.message
                if lastAnnouncedToastId != toast.id {
                    lastAnnouncedToastId = toast.id
                    UIAccessibility.post(notification: .announcement, argument: toast.message)
                }
            }
            model.screenAppeared()
        }
        .onDisappear { model.screenDisappeared() }
        .sheet(item: $picker) { kind in
            let begin: () -> PickSink = { model.beginPick() }
            let remaining = ChatUiState.maxAttachmentsPerMessage - state.chips.count
            switch kind {
            case .media:
                PhotoPicker(
                    begin: begin,
                    onFinish: { picker = nil },
                    remaining: remaining,
                    maxFileSize: model.maxFileSize
                )
            case .file:
                DocumentPicker(
                    begin: begin,
                    onFinish: { picker = nil },
                    remaining: remaining,
                    maxFileSize: model.maxFileSize
                )
            }
        }
        .sheet(item: $preview) { item in
            FilePreview(item: item)
        }
    }

    @ViewBuilder
    private func content(_ state: ChatUiState) -> some View {
        switch state.mode {
        case .unavailable:
            UnavailableScreen(state: state) { model.refresh() }
        case .empty, .list:
            MessageList(
                state: state,
                model: model,
                preview: $preview,
                onNewMessagePillChange: { visible in
                    if showNewMessagePill != visible {
                        showNewMessagePill = visible
                    }
                },
                externalLink: listLink
            )
        }
    }

    @ViewBuilder
    private func overlaysLayer(
        state: ChatUiState,
        newPillBottom: CGFloat,
        toastBottom: CGFloat
    ) -> some View {
        let primaryColor = Theme.color(hex: state.headerColorHex) ?? Theme.neutralHeader
        let onPrimaryColor = Theme.onPrimary(hex: state.headerColorHex)
        let pillVisible = showNewMessagePill && state.mode != .unavailable
        let toastVisible = state.toast != nil
        let displayToastText = state.toast?.message ?? lastToastMessage

        ZStack(alignment: .bottom) {
            Color.clear
                .allowsHitTesting(false)

            NewMessagePillOverlay(
                visible: pillVisible,
                text: state.strings.newMessage,
                primaryColor: primaryColor,
                onPrimaryColor: onPrimaryColor,
                bottomOffset: newPillBottom,
                onTap: {
                    showNewMessagePill = false
                    listLink.scrollToBottomFromNewMessagePill()
                }
            )

            ToastOverlay(
                visible: toastVisible,
                text: displayToastText,
                bottomOffset: toastBottom
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea()
    }
}

/// §1.19 Плашка «↓ Новое сообщение» (`.newpill`):
/// по центру, `84 pt` над низом видимой области (над клавиатурой, если открыта, и не ниже верха карточки поля + `8 pt`),
/// фон `primary`, текст `onPrimary`, `12 pt` `.bold`, отступы `7 / 14`, скругление `999`, тень `0 8 20 rgba(0,0,0,.18)`,
/// появление/скрытие alpha `0↔1` и Y `10↔0` за `0.2 с` (без анимации при `isReduceMotionEnabled`).
private struct NewMessagePillOverlay: View {
    static let fontSize: CGFloat = 12
    static let verticalPadding: CGFloat = 7
    static let horizontalPadding: CGFloat = 14
    static let slideY: CGFloat = 10
    static let shadowOpacity: Double = 0.18
    static let shadowRadius: CGFloat = 10
    static let shadowY: CGFloat = 8
    static let animationDuration: Double = 0.2

    let visible: Bool
    let text: String
    let primaryColor: Color
    let onPrimaryColor: Color
    let bottomOffset: CGFloat
    let onTap: () -> Void

    private var pillEstimatedHeight: CGFloat {
        ceil(UIFont.systemFont(ofSize: Self.fontSize, weight: .bold).lineHeight) + 2 * Self.verticalPadding
    }

    var body: some View {
        let touchExtra = max(0, (Theme.minHitTarget - pillEstimatedHeight) / 2)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled

        Button(action: onTap) {
            Text(text)
                .font(.system(size: Self.fontSize, weight: .bold))
                .foregroundColor(onPrimaryColor)
                .lineLimit(1)
                .padding(.vertical, Self.verticalPadding)
                .padding(.horizontal, Self.horizontalPadding)
                .background(
                    Capsule()
                        .fill(primaryColor)
                        .shadow(
                            color: Color.black.opacity(Self.shadowOpacity),
                            radius: Self.shadowRadius,
                            x: 0,
                            y: Self.shadowY
                        )
                )
                .padding(.vertical, touchExtra)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityHidden(!visible)
        .allowsHitTesting(visible)
        .opacity(visible ? 1 : 0)
        .offset(y: visible ? 0 : (reduceMotion ? 0 : Self.slideY))
        .animation(reduceMotion ? nil : .easeOut(duration: Self.animationDuration), value: visible)
        .padding(.bottom, max(0, bottomOffset - touchExtra))
    }
}

/// §§1.16, 1.17 Плашка тоста (`.toast`):
/// по центру, `86 pt` над низом видимой области (над клавиатурой, если открыта, и не ниже верха карточки поля + `8 pt`),
/// фон `#111827`, белый текст `12 pt`, отступы `6 / 12`, скругление `999`, fade `0.2 с`.
private struct ToastOverlay: View {
    static let fontSize: CGFloat = 12
    static let verticalPadding: CGFloat = 6
    static let horizontalPadding: CGFloat = 12
    static let animationDuration: Double = 0.2

    let visible: Bool
    let text: String
    let bottomOffset: CGFloat

    var body: some View {
        let reduceMotion = UIAccessibility.isReduceMotionEnabled

        Text(text)
            .font(.system(size: Self.fontSize))
            .foregroundColor(.white)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.vertical, Self.verticalPadding)
            .padding(.horizontal, Self.horizontalPadding)
            .background(
                Capsule()
                    .fill(Theme.toastBg)
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .opacity(visible ? 1 : 0)
            .animation(reduceMotion ? nil : .easeInOut(duration: Self.animationDuration), value: visible)
            .padding(.bottom, max(0, bottomOffset))
    }
}

/// Читает `safeAreaInsets` корневого `UIView` хостингового контроллера и перекрытие клавиатурой,
/// чтобы капсула композера (§1.13 `max(14, bottomSafeArea)` / `14` над клавиатурой),
/// плашка нового сообщения (§1.19) и тост (§1.16) не задваивали системные отступы.
private struct ContainerSafeAreaProbe: UIViewRepresentable {
    let onChange: (UIEdgeInsets, CGFloat) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.onChange = onChange
        uiView.reportIfNeeded()
    }

    final class ProbeView: UIView {
        var onChange: ((UIEdgeInsets, CGFloat) -> Void)?
        private var lastReportedInsets: UIEdgeInsets?
        private var lastReportedKeyboard: CGFloat = -1
        private var keyboardScreenFrame: CGRect = .null
        private var observers: [NSObjectProtocol] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            backgroundColor = .clear
            let center = NotificationCenter.default
            let willChange = center.addObserver(
                forName: UIResponder.keyboardWillChangeFrameNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                if let endValue = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue {
                    self.keyboardScreenFrame = endValue.cgRectValue
                }
                self.reportIfNeeded()
            }
            let willHide = center.addObserver(
                forName: UIResponder.keyboardWillHideNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.keyboardScreenFrame = .null
                self.reportIfNeeded()
            }
            observers = [willChange, willHide]
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

        deinit {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportIfNeeded()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            reportIfNeeded()
        }

        func reportIfNeeded() {
            guard window != nil else { return }
            let root = enclosingHostingRootView()
            let targetInsets = root?.safeAreaInsets ?? window?.safeAreaInsets ?? .zero
            let overlap: CGFloat
            if let root, !keyboardScreenFrame.isNull, !keyboardScreenFrame.isEmpty {
                let localKb = root.convert(keyboardScreenFrame, from: nil)
                overlap = max(0, root.bounds.maxY - localKb.minY)
            } else {
                overlap = 0
            }
            if lastReportedInsets == targetInsets && abs(lastReportedKeyboard - overlap) <= 0.5 {
                return
            }
            lastReportedInsets = targetInsets
            lastReportedKeyboard = overlap
            let callback = onChange
            DispatchQueue.main.async {
                callback?(targetInsets, overlap)
            }
        }

        private func enclosingHostingRootView() -> UIView? {
            var current: UIView? = self
            while let view = current {
                if view.next is UIViewController {
                    return view
                }
                current = view.superview
            }
            return nil
        }
    }
}
