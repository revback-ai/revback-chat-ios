import SwiftUI
import UIKit

/// Координатное пространство корневого контейнера `RevbackChatView` и `PreferenceKey` рамки карточки `.compose`
/// — для точного позиционирования плашки «↓ Новое сообщение» (§1.19) и тоста (§1.16, §1.17).
enum ComposerCardSpace {
    static let name = "revback.chat.root"
}

struct ComposerCardMinYKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() {
            value = next
        }
    }
}

/// §§1.12, 1.13, 1.17 Выбранные файлы над полем и лёгкая капсула ввода (`.attach-chip` + `.compose`, P-290):
/// - без верхней разделительной линии и без тени;
/// - внешние отступы карточки по бокам `14 pt`, снизу `max(14, bottomSafeArea)` без клавиатуры
///   и `14 pt` над клавиатурой при открытой клавиатуре (без задвоения инсетов);
/// - внутри карточки `6 / 6 / 6 / 8 pt`, белый фон, рамка `1 pt` (`#c9cbd2` в фокусе поля, иначе `#e5e7eb`),
///   скругление `24 pt`;
/// - обычный ряд по нижнему краю, зазор `4 pt`: скрепка → поле → микрофон (если `state.micVisible`) → отправка;
/// - все кнопки круглые `34×34` (зона касания `44×44`); кнопка отправки при `!state.sendEnabled` — спокойный круг `#f3f4f8` со стрелкой `#a0a0ab`, при `state.sendEnabled` — `primary` + `onPrimary`;
/// - в `.recording` и `.transcribing` весь ряд внутри карточки заменяется полосой голоса `.rec` (§1.17).
struct Composer: View {
    static let cardMarginHorizontal: CGFloat = 14
    static let cardMinBottomMargin: CGFloat = 14
    static let cardInnerInsets = EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 6)
    static let cardRadius: CGFloat = 24
    static let cardBorderWidth: CGFloat = 1
    static let rowGap: CGFloat = 4

    static let buttonSize: CGFloat = 34
    static let attachIconSize: CGFloat = 18.5
    static let micIconSize: CGFloat = 18.5
    static let sendIconSize: CGFloat = 17

    static let voiceMinHeight: CGFloat = 34
    static let voiceLeadingPadding: CGFloat = 6
    static let voiceGap: CGFloat = 8
    static let voiceFontSize: CGFloat = 13.5
    static let voiceDotSize: CGFloat = 10
    static let voiceSpinnerSize: CGFloat = 12
    static let voiceSpinnerStroke: CGFloat = 2
    static let voiceIconSize: CGFloat = 17

    let state: ChatUiState
    @ObservedObject var model: ChatModel
    let onAttachMedia: () -> Void
    let onAttachFile: () -> Void
    var containerSafeAreaBottom: CGFloat = 0
    var keyboardOverlap: CGFloat = 0

    @State private var fieldHeight: CGFloat = GrowingTextView.defaultMinHeight
    @State private var fieldFocused = false
    @State private var showAttachMenu = false

    /// Дополнительный отступ снизу внутри `.safeAreaInset(edge: .bottom)` без задвоения системной полосы и клавиатуры:
    /// - без клавиатуры: от низа контейнера до карточки `max(14, bottomSafeArea)`;
    /// - при открытой клавиатуре: от верхнего края клавиатуры до карточки `14 pt`.
    static func additionalBottomPadding(containerSafeAreaBottom: CGFloat, keyboardOverlap: CGFloat) -> CGFloat {
        let safeBottom = max(0, containerSafeAreaBottom)
        let kb = max(0, keyboardOverlap)
        let swiftUIInset = max(safeBottom, kb)
        let targetFromBottom = max(
            max(cardMinBottomMargin, safeBottom),
            kb > 0.5 ? (kb + cardMinBottomMargin) : 0
        )
        return max(0, targetFromBottom - swiftUIInset)
    }

    private var primaryColor: Color {
        Theme.color(hex: state.headerColorHex) ?? Theme.neutralHeader
    }

    private var primaryUIColor: UIColor {
        Theme.uiColor(hex: state.headerColorHex) ?? Theme.uiColor(hex: Theme.neutralHeaderHex)!
    }

    private var onPrimaryColor: Color {
        Theme.onPrimary(hex: state.headerColorHex)
    }

    private var isVoiceBarActive: Bool {
        switch state.voiceState {
        case .recording, .transcribing:
            return true
        case .awaitingPermission, .none:
            return false
        }
    }

    static func borderColor(focused: Bool, isVoiceBarActive: Bool) -> Color {
        (focused && !isVoiceBarActive) ? Theme.composerFocusBorder : Theme.composerBorder
    }

    static func sendButtonColors(
        enabled: Bool,
        primary: Color,
        onPrimary: Color
    ) -> (background: Color, icon: Color) {
        enabled ? (primary, onPrimary) : (Theme.sendDisabledBg, Theme.sendDisabledInk)
    }

    private var cardBorderColor: Color {
        Self.borderColor(focused: fieldFocused, isVoiceBarActive: isVoiceBarActive)
    }

    private var hasAttachedFiles: Bool {
        state.attachActive || !state.chips.isEmpty
    }

    private var attachIconColor: Color {
        hasAttachedFiles ? primaryColor : Theme.composerIcon
    }

    private var buttonTouchOverhang: CGFloat {
        max(0, (Theme.minHitTarget - Self.buttonSize) / 2)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !state.chips.isEmpty {
                AttachChips(chips: state.chips, strings: state.strings) { model.removeChip(id: $0) }
            }

            composerCard
                .padding(.horizontal, Self.cardMarginHorizontal)
                .padding(
                    .bottom,
                    Self.additionalBottomPadding(
                        containerSafeAreaBottom: containerSafeAreaBottom,
                        keyboardOverlap: keyboardOverlap
                    )
                )
        }
        .onChange(of: isVoiceBarActive) { active in
            if active && fieldFocused {
                fieldFocused = false
            }
        }
    }

    private var composerCard: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cardRadius)
        return Group {
            switch state.voiceState {
            case .recording(let seconds):
                voiceBar(formattedTime: VoiceConfig.formatTimer(seconds), transcribing: false)
            case .transcribing(let seconds):
                voiceBar(formattedTime: VoiceConfig.formatTimer(seconds), transcribing: true)
            case .awaitingPermission, .none:
                inputRow
            }
        }
        .padding(Self.cardInnerInsets)
        .background(
            shape
                .fill(Theme.surface)
        )
        .overlay(
            shape.strokeBorder(cardBorderColor, lineWidth: Self.cardBorderWidth)
        )
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ComposerCardMinYKey.self,
                    value: proxy.frame(in: .global).minY
                )
            }
        )
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: Self.rowGap) {
            if state.attachVisible {
                attachButton
            }
            field
            if state.micVisible {
                micButton
            }
            sendButton
        }
    }

    private var attachButton: some View {
        Button { showAttachMenu = true } label: {
            EmptyView()
        }
        .buttonStyle(
            ComposerIconButtonStyle(
                iconPath: Icons.attach,
                iconSize: Self.attachIconSize,
                strokeWidthInViewBox: Icons.strokeInViewBox,
                normalColor: attachIconColor,
                pressedColor: hasAttachedFiles ? primaryColor : Theme.panelInk
            )
        )
        .accessibilityLabel(state.strings.attach)
        .confirmationDialog("", isPresented: $showAttachMenu, titleVisibility: .hidden) {
            Button(state.strings.attachMedia, action: onAttachMedia)
            Button(state.strings.attachFile, action: onAttachFile)
        }
        .padding(-buttonTouchOverhang)
    }

    private var field: some View {
        GrowingTextView(
            text: $model.draft,
            height: $fieldHeight,
            placeholder: state.strings.placeholder,
            fontSize: GrowingTextView.defaultFontSize,
            minHeight: GrowingTextView.defaultMinHeight,
            maxLines: GrowingTextView.defaultMaxLines,
            paddingVertical: GrowingTextView.defaultPaddingVertical,
            paddingHorizontal: GrowingTextView.defaultPaddingHorizontal,
            lineHeightRatio: GrowingTextView.defaultLineHeightRatio,
            tintColor: primaryUIColor,
            cursorAtEndTick: state.draftCursorAtEndTick,
            onFocusChange: { focused in
                if fieldFocused != focused {
                    fieldFocused = focused
                }
            }
        )
        .frame(maxWidth: .infinity)
        .frame(height: max(GrowingTextView.defaultMinHeight, fieldHeight))
    }

    private var micButton: some View {
        Button { model.startVoice() } label: {
            EmptyView()
        }
        .buttonStyle(
            ComposerIconButtonStyle(
                iconPath: Icons.mic,
                iconSize: Self.micIconSize,
                strokeWidthInViewBox: Icons.strokeInViewBox,
                normalColor: Theme.composerIcon,
                pressedColor: Theme.panelInk
            )
        )
        .accessibilityLabel(state.strings.mic)
        .padding(-buttonTouchOverhang)
    }

    private var sendButton: some View {
        let colors = Self.sendButtonColors(
            enabled: state.sendEnabled,
            primary: primaryColor,
            onPrimary: onPrimaryColor
        )
        return SendButtonRepresentable(
            enabled: state.sendEnabled,
            backgroundColor: UIColor(colors.background),
            iconColor: UIColor(colors.icon),
            accessibilityLabel: state.strings.send,
            onTap: { model.send() }
        )
        .frame(width: Theme.minHitTarget, height: Theme.minHitTarget)
        .disabled(!state.sendEnabled)
        .padding(-buttonTouchOverhang)
    }

    // MARK: - §1.17 Полоса записи и расшифровки голоса (`.compose .rec`)

    private func voiceBar(formattedTime: String, transcribing: Bool) -> some View {
        HStack(alignment: .center, spacing: Self.voiceGap) {
            if transcribing {
                ChatSpinnerRepresentable(
                    size: Self.voiceSpinnerSize,
                    strokeWidth: Self.voiceSpinnerStroke,
                    trackColor: Theme.spinnerTrackUIColor,
                    arcColor: primaryUIColor
                )
                .frame(width: Self.voiceSpinnerSize, height: Self.voiceSpinnerSize)
                .accessibilityHidden(true)
            } else {
                RecPulseDotRepresentable(
                    size: Self.voiceDotSize,
                    color: Theme.uiColor(hex: Theme.recDotHex)!
                )
                .frame(width: Self.voiceDotSize, height: Self.voiceDotSize)
                .accessibilityHidden(true)
            }

            Text(formattedTime)
                .font(.system(size: Self.voiceFontSize).monospacedDigit())
                .foregroundColor(Theme.panelInk)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if transcribing {
                Text(state.strings.micTranscribing)
                    .font(.system(size: Self.voiceFontSize))
                    .foregroundColor(Theme.placeholderInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 0)
            }

            voiceCancelButton

            if !transcribing {
                voiceDoneButton
            }
        }
        .padding(.leading, Self.voiceLeadingPadding)
        .frame(maxWidth: .infinity, minHeight: Self.voiceMinHeight)
    }

    private var voiceCancelButton: some View {
        Button { model.cancelVoice() } label: {
            EmptyView()
        }
        .buttonStyle(
            ComposerIconButtonStyle(
                iconPath: Icons.close,
                iconSize: Self.voiceIconSize,
                strokeWidthInViewBox: Icons.closeStrokeInViewBox,
                normalColor: Theme.composerIcon,
                pressedColor: Theme.panelInk
            )
        )
        .accessibilityLabel(state.strings.micCancel)
        .padding(-buttonTouchOverhang)
    }

    private var voiceDoneButton: some View {
        Button { model.finishVoice() } label: {
            ZStack {
                Circle()
                    .fill(primaryColor)
                    .frame(width: Self.buttonSize, height: Self.buttonSize)
                SvgIcon(
                    d: Icons.check,
                    size: Self.voiceIconSize,
                    color: onPrimaryColor,
                    strokeWidthInViewBox: Icons.checkStrokeInViewBox
                )
            }
            .frame(width: Theme.minHitTarget, height: Theme.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.strings.micDone)
        .padding(-buttonTouchOverhang)
    }
}

/// Круглая кнопка отправки `34×34` (зона касания `44×44`) на `UIButton`:
/// - рисует точные цвета `#f3f4f8` / `#a0a0ab` при `!enabled` и `primary` / `onPrimary` при `enabled` без системного приглушения (P-290);
/// - выставляет `isEnabled` и `accessibilityLabel` напрямую в UIKit, поэтому трейт `.notEnabled` доступен и VoiceOver, и unit-тестам.
private final class SendCircleButton: UIButton {
    private let circleView = UIView()
    private let arrowView = UIImageView()
    private var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        circleView.isUserInteractionEnabled = false
        arrowView.isUserInteractionEnabled = false
        arrowView.contentMode = .center
        addSubview(circleView)
        circleView.addSubview(arrowView)
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { isEnabled ? .button : [.button, .notEnabled] }
        set { super.accessibilityTraits = newValue }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    func configure(
        enabled: Bool,
        backgroundColor: UIColor,
        iconColor: UIColor,
        label: String,
        onTap: @escaping () -> Void
    ) {
        self.isEnabled = enabled
        self.accessibilityLabel = label
        self.onTap = onTap
        circleView.backgroundColor = backgroundColor
        arrowView.image = Icons.uiImage(
            d: Icons.sendArrow,
            size: CGSize(width: Composer.sendIconSize, height: Composer.sendIconSize),
            color: iconColor,
            strokeWidthInViewBox: Icons.sendArrowStrokeInViewBox
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = Composer.buttonSize
        circleView.frame = CGRect(
            x: (bounds.width - size) / 2,
            y: (bounds.height - size) / 2,
            width: size,
            height: size
        )
        circleView.layer.cornerRadius = size / 2
        let iconSize = Composer.sendIconSize
        arrowView.frame = CGRect(
            x: (size - iconSize) / 2,
            y: (size - iconSize) / 2,
            width: iconSize,
            height: iconSize
        )
    }

    @objc private func handleTap() {
        onTap?()
    }
}

private struct SendButtonRepresentable: UIViewRepresentable {
    let enabled: Bool
    let backgroundColor: UIColor
    let iconColor: UIColor
    let accessibilityLabel: String
    let onTap: () -> Void

    func makeUIView(context: Context) -> SendCircleButton {
        let button = SendCircleButton(frame: .zero)
        button.configure(
            enabled: enabled,
            backgroundColor: backgroundColor,
            iconColor: iconColor,
            label: accessibilityLabel,
            onTap: onTap
        )
        return button
    }

    func updateUIView(_ uiView: SendCircleButton, context: Context) {
        uiView.configure(
            enabled: enabled,
            backgroundColor: backgroundColor,
            iconColor: iconColor,
            label: accessibilityLabel,
            onTap: onTap
        )
    }
}

/// Круглая вспомогательная кнопка композера `34×34` (зона касания `44×44`):
/// в покое прозрачная, при нажатии — круг `#f3f4f8` (`Theme.theirsBg`) и иконка `pressedColor`.
private struct ComposerIconButtonStyle: ButtonStyle {
    let iconPath: String
    let iconSize: CGFloat
    let strokeWidthInViewBox: CGFloat
    let normalColor: Color
    let pressedColor: Color

    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Circle()
                .fill(configuration.isPressed ? Theme.theirsBg : Color.clear)
                .frame(width: Composer.buttonSize, height: Composer.buttonSize)
            SvgIcon(
                d: iconPath,
                size: iconSize,
                color: configuration.isPressed ? pressedColor : normalColor,
                strokeWidthInViewBox: strokeWidthInViewBox
            )
        }
        .frame(width: Theme.minHitTarget, height: Theme.minHitTarget)
        .contentShape(Rectangle())
    }
}

// MARK: - Общие UIKit-анимации волны точки (§1.9, §1.17) и спиннера (§1.17, §1.20)

/// Кадры анимации `@keyframes dot` (`widget.js:4582`, §1.9, §1.17):
/// цикл `1.2 с`, `0%, 60%, 100%` → Y `0`, alpha `0.5`; `30%` → Y `-4 pt`, alpha `1.0`.
enum DotWaveAnimation {
    static let duration: CFTimeInterval = 1.2
    static let animationKey = "revback.dot.wave"

    static func apply(
        to layer: CALayer,
        delay: CFTimeInterval = 0,
        reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled,
        reduceMotionOpacity: Float
    ) {
        layer.removeAnimation(forKey: animationKey)
        if reduceMotion {
            layer.opacity = reduceMotionOpacity
            layer.transform = CATransform3DIdentity
            return
        }

        layer.opacity = 0.5
        layer.transform = CATransform3DIdentity

        let ease = CAMediaTimingFunction(name: .easeInEaseOut)
        let hold = CAMediaTimingFunction(name: .linear)

        let yAnim = CAKeyframeAnimation(keyPath: "transform.translation.y")
        yAnim.values = [0.0, -4.0, 0.0, 0.0]
        yAnim.keyTimes = [0.0, 0.3, 0.6, 1.0]
        yAnim.timingFunctions = [ease, ease, hold]

        let alphaAnim = CAKeyframeAnimation(keyPath: "opacity")
        alphaAnim.values = [0.5, 1.0, 0.5, 0.5]
        alphaAnim.keyTimes = [0.0, 0.3, 0.6, 1.0]
        alphaAnim.timingFunctions = [ease, ease, hold]

        let group = CAAnimationGroup()
        group.animations = [yAnim, alphaAnim]
        group.duration = duration
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        if delay > 0 {
            let phase = (duration - (delay.truncatingRemainder(dividingBy: duration)))
                .truncatingRemainder(dividingBy: duration)
            group.timeOffset = phase
        }
        layer.add(group, forKey: animationKey)
    }
}

/// Красная точка записи `10×10` (`#e53935`) с анимацией `DotWaveAnimation` (§1.17).
final class RecPulseDotView: UIView {
    private let dotLayer = CALayer()
    private var dotSize: CGFloat = 10
    private var reduceObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        layer.addSublayer(dotLayer)
        reduceObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshAnimation()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    deinit {
        if let reduceObserver {
            NotificationCenter.default.removeObserver(reduceObserver)
        }
    }

    func configure(size: CGFloat, color: UIColor) {
        dotSize = size
        dotLayer.backgroundColor = color.cgColor
        setNeedsLayout()
        refreshAnimation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            refreshAnimation()
        } else {
            dotLayer.removeAnimation(forKey: DotWaveAnimation.animationKey)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dotLayer.frame = CGRect(
            x: (bounds.width - dotSize) / 2,
            y: (bounds.height - dotSize) / 2,
            width: dotSize,
            height: dotSize
        )
        dotLayer.cornerRadius = dotSize / 2
    }

    func refreshAnimation() {
        guard window != nil else { return }
        DotWaveAnimation.apply(to: dotLayer, delay: 0, reduceMotionOpacity: 1.0)
    }
}

private struct RecPulseDotRepresentable: UIViewRepresentable {
    let size: CGFloat
    let color: UIColor

    func makeUIView(context: Context) -> RecPulseDotView {
        let view = RecPulseDotView()
        view.configure(size: size, color: color)
        return view
    }

    func updateUIView(_ uiView: RecPulseDotView, context: Context) {
        uiView.configure(size: size, color: color)
    }
}

/// Кружок-загрузка `12×12` (кольцо `2 pt` `#e5e7eb` + верхняя дуга `primary`, равномерное вращение `0.8 с`,
/// без вращения при `UIAccessibility.isReduceMotionEnabled`) — общий для `.compose.transcribing` (§1.17) и `.older` (§1.20).
final class ChatSpinnerView: UIView {
    static let rotationDuration: CFTimeInterval = 0.8
    static let animationKey = "revback.spinner.rotate"

    private let trackLayer = CAShapeLayer()
    private let arcLayer = CAShapeLayer()
    private var spinnerSize: CGFloat = 12
    private var strokeWidth: CGFloat = 2
    private var trackColor: UIColor = Theme.spinnerTrackUIColor
    private var arcColor: UIColor = Theme.uiColor(hex: Theme.neutralHeaderHex)!
    private(set) var isAnimatingSpinner = false
    private var reduceObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        trackLayer.fillColor = UIColor.clear.cgColor
        arcLayer.fillColor = UIColor.clear.cgColor
        arcLayer.lineCap = .round
        layer.addSublayer(trackLayer)
        layer.addSublayer(arcLayer)

        reduceObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshAnimation()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    deinit {
        if let reduceObserver {
            NotificationCenter.default.removeObserver(reduceObserver)
        }
    }

    func configure(
        size: CGFloat = 12,
        strokeWidth: CGFloat = 2,
        trackColor: UIColor = Theme.spinnerTrackUIColor,
        arcColor: UIColor,
        active: Bool = true
    ) {
        self.spinnerSize = size
        self.strokeWidth = strokeWidth
        self.trackColor = trackColor
        self.arcColor = arcColor
        trackLayer.strokeColor = trackColor.cgColor
        trackLayer.lineWidth = strokeWidth
        arcLayer.strokeColor = arcColor.cgColor
        arcLayer.lineWidth = strokeWidth
        isAnimatingSpinner = active
        setNeedsLayout()
        refreshAnimation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshAnimation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = CGRect(
            x: (bounds.width - spinnerSize) / 2,
            y: (bounds.height - spinnerSize) / 2,
            width: spinnerSize,
            height: spinnerSize
        )
        trackLayer.frame = rect
        arcLayer.frame = rect

        let center = CGPoint(x: spinnerSize / 2, y: spinnerSize / 2)
        let radius = max(1, (spinnerSize - strokeWidth) / 2)
        trackLayer.path = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: 0,
            endAngle: .pi * 2,
            clockwise: true
        ).cgPath
        arcLayer.path = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: -.pi * 0.75,
            endAngle: -.pi * 0.25,
            clockwise: true
        ).cgPath
    }

    func refreshAnimation() {
        arcLayer.removeAnimation(forKey: Self.animationKey)
        guard window != nil, isAnimatingSpinner, !UIAccessibility.isReduceMotionEnabled else { return }
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = 0.0
        anim.toValue = Double.pi * 2.0
        anim.duration = Self.rotationDuration
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false
        arcLayer.add(anim, forKey: Self.animationKey)
    }
}

struct ChatSpinnerRepresentable: UIViewRepresentable {
    let size: CGFloat
    let strokeWidth: CGFloat
    let trackColor: UIColor
    let arcColor: UIColor

    func makeUIView(context: Context) -> ChatSpinnerView {
        let view = ChatSpinnerView()
        view.configure(size: size, strokeWidth: strokeWidth, trackColor: trackColor, arcColor: arcColor, active: true)
        return view
    }

    func updateUIView(_ uiView: ChatSpinnerView, context: Context) {
        uiView.configure(size: size, strokeWidth: strokeWidth, trackColor: trackColor, arcColor: arcColor, active: true)
    }
}
