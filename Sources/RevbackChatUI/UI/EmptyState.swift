import UIKit

/// §1.5 Приветствие на пустой ленте (`.intro`) и §1.6 Быстрые кнопки (`.quick`).
/// UIKit-компонент с детерминированным расчётом высоты `WelcomeIntroView.height(for:availableWidth:)` —
/// встраивается ячейкой `WelcomeIntroCell` в `InvertedTableView` (`RowHeightCache`).
final class WelcomeIntroView: UIView {

    static let topPadding: CGFloat = 22
    static let bottomPadding: CGFloat = 4
    static let shortFontSize: CGFloat = 25
    static let shortLineHeightRatio: CGFloat = 1.16
    static let shortKern: CGFloat = -0.04 * 25
    static let shortMaxWidth: CGFloat = 280
    static let longFontSize: CGFloat = 17
    static let longLineHeightRatio: CGFloat = 1.35
    static let longKern: CGFloat = -0.02 * 17

    static let quickTopGap: CGFloat = 12
    static let quickGap: CGFloat = 7
    static let quickVerticalPadding: CGFloat = 8
    static let quickHorizontalPadding: CGFloat = 14
    static let quickFontSize: CGFloat = 13

    struct LayoutResult {
        let introFrame: CGRect
        let introAttributedText: NSAttributedString
        let pillFrames: [CGRect]
        let totalHeight: CGFloat
    }

    private let introLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        label.backgroundColor = .clear
        return label
    }()

    private var pillButtons: [QuickReplyPillControl] = []
    private var currentWelcome: WelcomeUiState?
    private var currentPrimaryHex: String = Theme.neutralHeaderHex
    private var onQuickReply: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        addSubview(introLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    func configure(
        welcome: WelcomeUiState,
        primaryColorHex: String,
        onQuickReply: @escaping (String) -> Void
    ) {
        self.onQuickReply = onQuickReply
        let welcomeChanged = currentWelcome != welcome
        let colorChanged = currentPrimaryHex != primaryColorHex
        currentWelcome = welcome
        currentPrimaryHex = primaryColorHex

        if welcomeChanged {
            rebuildButtons(replies: welcome.quickReplies)
        }
        if welcomeChanged || colorChanged {
            applyPillColors()
            setNeedsLayout()
        }
    }

    private func rebuildButtons(replies: [String]) {
        while pillButtons.count > replies.count {
            let last = pillButtons.removeLast()
            last.removeFromSuperview()
        }
        while pillButtons.count < replies.count {
            let btn = QuickReplyPillControl()
            addSubview(btn)
            pillButtons.append(btn)
        }
        for (idx, reply) in replies.enumerated() {
            let btn = pillButtons[idx]
            btn.setReplyText(reply)
            btn.onTap = { [weak self] in
                self?.onQuickReply?(reply)
            }
        }
    }

    private func applyPillColors() {
        let normalBg = Theme.quickReplyBgUIColor
        let pressedBg = Theme.quickReplyPressedBgUIColor
        for btn in pillButtons {
            btn.applyColors(normalBg: normalBg, pressedBg: pressedBg)
        }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        guard let welcome = currentWelcome else { return CGSize(width: size.width, height: 0) }
        let h = Self.height(for: welcome, availableWidth: size.width)
        return CGSize(width: size.width, height: h)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let welcome = currentWelcome, bounds.width > 0 else { return }
        let spec = Self.computeLayout(for: welcome, availableWidth: bounds.width)
        introLabel.attributedText = spec.introAttributedText
        introLabel.frame = spec.introFrame
        for (idx, btn) in pillButtons.enumerated() where idx < spec.pillFrames.count {
            btn.frame = spec.pillFrames[idx]
        }
    }

    // MARK: - Чистый расчёт геометрии

    static func height(for welcome: WelcomeUiState, availableWidth: CGFloat) -> CGFloat {
        computeLayout(for: welcome, availableWidth: availableWidth).totalHeight
    }

    static func computeLayout(for welcome: WelcomeUiState, availableWidth: CGFloat) -> LayoutResult {
        let width = max(1, availableWidth)
        let attr = makeIntroAttributedString(welcome: welcome)
        let maxIntroWidth = welcome.isLong ? width : min(shortMaxWidth, width)
        let introSize = measureAttributed(attr, maxWidth: maxIntroWidth)
        let introFrame = CGRect(
            x: 0,
            y: topPadding,
            width: min(maxIntroWidth, introSize.width),
            height: introSize.height
        )

        var yCursor = introFrame.maxY
        var pillFrames: [CGRect] = []

        if !welcome.quickReplies.isEmpty {
            yCursor += quickTopGap
            let pillFont = UIFont.systemFont(ofSize: quickFontSize, weight: .medium)
            let maxTextWidth = max(1, width - 2 * quickHorizontalPadding)

            var rowX: CGFloat = 0
            var rowY: CGFloat = yCursor
            var rowHeight: CGFloat = 0

            for reply in welcome.quickReplies {
                let textSize = measurePlainText(reply, font: pillFont, maxWidth: maxTextWidth)
                let pillWidth = min(width, textSize.width + 2 * quickHorizontalPadding)
                let pillHeight = textSize.height + 2 * quickVerticalPadding

                if rowX > 0 && rowX + pillWidth > width + 0.01 {
                    rowX = 0
                    rowY += rowHeight + quickGap
                    rowHeight = 0
                }

                pillFrames.append(CGRect(x: rowX, y: rowY, width: pillWidth, height: pillHeight))
                rowX += pillWidth + quickGap
                rowHeight = max(rowHeight, pillHeight)
            }
            yCursor = rowY + rowHeight
        }

        return LayoutResult(
            introFrame: introFrame,
            introAttributedText: attr,
            pillFrames: pillFrames,
            totalHeight: ceil(yCursor + bottomPadding)
        )
    }

    static func makeIntroAttributedString(welcome: WelcomeUiState) -> NSAttributedString {
        let fontSize = welcome.isLong ? longFontSize : shortFontSize
        let ratio = welcome.isLong ? longLineHeightRatio : shortLineHeightRatio
        let kern = welcome.isLong ? longKern : shortKern
        let targetLineHeight = fontSize * ratio
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)

        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = targetLineHeight
        style.maximumLineHeight = targetLineHeight
        style.lineBreakMode = .byWordWrapping
        style.alignment = .left

        let baselineOffset = (targetLineHeight - font.lineHeight) / 4
        return NSAttributedString(
            string: welcome.text,
            attributes: [
                .font: font,
                .foregroundColor: Theme.panelInkUIColor,
                .kern: kern,
                .paragraphStyle: style,
                .baselineOffset: baselineOffset
            ]
        )
    }

    private static func measureAttributed(_ attr: NSAttributedString, maxWidth: CGFloat) -> CGSize {
        guard attr.length > 0 else { return .zero }
        let storage = NSTextStorage(attributedString: attr)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(1, maxWidth), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container)
        return CGSize(width: ceil(used.width), height: ceil(used.height))
    }

    fileprivate static func measurePlainText(_ text: String, font: UIFont, maxWidth: CGFloat) -> CGSize {
        guard !text.isEmpty else { return CGSize(width: 0, height: ceil(font.lineHeight)) }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.alignment = .left
        let attr = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .paragraphStyle: style
            ]
        )
        return measureAttributed(attr, maxWidth: maxWidth)
    }
}

/// Быстрая кнопка-пилюля (`.quick button`, §1.6, P-290):
/// скругление `height / 2`, без рамки, отступы `8 / 14`, `13 pt` `.medium`, текст `#111827` выровнен влево с переносом,
/// фон `#f3f4f8`, при нажатии `#e7e9f0`.
final class QuickReplyPillControl: UIControl {

    var onTap: (() -> Void)?

    let titleLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.textAlignment = .left
        label.font = UIFont.systemFont(ofSize: WelcomeIntroView.quickFontSize, weight: .medium)
        label.textColor = Theme.quickReplyInkUIColor
        label.isUserInteractionEnabled = false
        return label
    }()

    private var normalBgColor: UIColor = Theme.quickReplyBgUIColor
    private var pressedBgColor: UIColor = Theme.quickReplyPressedBgUIColor

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.borderWidth = 0
        backgroundColor = normalBgColor
        addSubview(titleLabel)
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    func setReplyText(_ text: String) {
        titleLabel.text = text
        accessibilityLabel = text
    }

    func applyColors(normalBg: UIColor, pressedBg: UIColor) {
        normalBgColor = normalBg
        pressedBgColor = pressedBg
        updateBackground()
    }

    override var isHighlighted: Bool {
        didSet { updateBackground() }
    }

    private func updateBackground() {
        backgroundColor = isHighlighted ? pressedBgColor : normalBgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.width, bounds.height) / 2
        let padH = WelcomeIntroView.quickHorizontalPadding
        let padV = WelcomeIntroView.quickVerticalPadding
        titleLabel.frame = CGRect(
            x: padH,
            y: padV,
            width: max(0, bounds.width - 2 * padH),
            height: max(0, bounds.height - 2 * padV)
        )
    }

    @objc private func handleTap() {
        onTap?()
    }
}
