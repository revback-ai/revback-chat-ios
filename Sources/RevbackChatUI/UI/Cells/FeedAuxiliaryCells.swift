import UIKit

/// Элемент перевёрнутой таблицы ленты в визуальном порядке сверху вниз (§§1.4–1.6, 1.9, 1.18, 1.20):
/// 1) `.older` (только пока `hasMore == true`) — самый верх ленты;
/// 2) `.day` + `.message` — плашки разделителей дней перед первым сообщением каждого дня и пузыри сообщений;
/// 3) `.intro` — приветствие с быстрыми кнопками (`WelcomeIntroView`);
/// 4) `.typing` — пузырь «Печатает» в самом низу ленты.
enum FeedItem: Equatable {
    static let olderRowId = "__revback_older__"
    static let introRowId = "__revback_intro__"
    static let typingRowId = "__revback_typing__"

    case older(isLoading: Bool)
    case day(id: String, label: String)
    case message(BubbleRow)
    case intro(WelcomeUiState)
    case typing(OperatorTypingUiState)

    var id: String {
        switch self {
        case .older:
            return Self.olderRowId
        case .day(let id, _):
            return id
        case .message(let row):
            return row.id
        case .intro:
            return Self.introRowId
        case .typing:
            return Self.typingRowId
        }
    }

    var bubbleRow: BubbleRow? {
        if case .message(let row) = self { return row }
        return nil
    }

    /// Является ли строка вспомогательной (не настоящим сообщением) для выбора якоря чтения `AnchorSnapshot`:
    /// якорем берётся первое видимое настоящее сообщение, чтобы исчезновение `.older` или переезд плашки `.day`
    /// при подгрузке истории не сдвигали видимые сообщения.
    var isAuxiliaryForAnchor: Bool {
        switch self {
        case .message(let row):
            return row.isWelcome || row.id == ChatUiState.welcomeRowId
        case .older, .day, .intro, .typing:
            return true
        }
    }
}

// MARK: - §1.18 Ячейка разделителя дня (`.day`)

/// Плашка разделителя дня по центру ленты (`widget.js:4607`, §1.18):
/// `11 pt` `.semibold` (600), `#7c7889`, фон `#f3f4f8`, отступы `3 / 10`, скругление `999`,
/// внешний отступ сверху `6`, снизу `2` (плюс зазор ленты `10` = по `MessageCell.verticalInset` сверху и снизу).
final class DaySeparatorCell: UITableViewCell {
    static let reuseIdentifier = "RevbackDaySeparatorCell"
    static let fontSize: CGFloat = 11
    static let pillPadVertical: CGFloat = 3
    static let pillPadHorizontal: CGFloat = 10
    static let marginTop: CGFloat = 6
    static let marginBottom: CGFloat = 2

    private let pillView = UIView()
    let titleLabel = UILabel()
    private var currentLabel: String = ""
    private var heightConstraint: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
        isAccessibilityElement = false

        pillView.backgroundColor = Theme.dayPillBgUIColor
        pillView.clipsToBounds = true
        contentView.addSubview(pillView)

        titleLabel.font = Self.font()
        titleLabel.textColor = Theme.secondaryInkUIColor
        titleLabel.numberOfLines = 1
        titleLabel.textAlignment = .center
        titleLabel.isAccessibilityElement = true
        titleLabel.accessibilityTraits = .staticText
        pillView.addSubview(titleLabel)

        let spacer = UIView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.isUserInteractionEnabled = false
        contentView.addSubview(spacer)
        heightConstraint = spacer.heightAnchor.constraint(equalToConstant: Self.cellHeight())
        heightConstraint.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            spacer.topAnchor.constraint(equalTo: contentView.topAnchor),
            spacer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            spacer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            spacer.widthAnchor.constraint(equalToConstant: 1),
            heightConstraint
        ])

        accessibilityElements = [titleLabel]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    static func font() -> UIFont {
        UIFont.systemFont(ofSize: fontSize, weight: .semibold)
    }

    static func pillHeight() -> CGFloat {
        ceil(font().lineHeight) + 2 * pillPadVertical
    }

    static func cellHeight() -> CGFloat {
        let topInset = MessageCell.verticalInset + marginTop
        let bottomInset = MessageCell.verticalInset + marginBottom
        return pillHeight() + topInset + bottomInset
    }

    func configure(label: String) {
        currentLabel = label
        titleLabel.text = label
        titleLabel.accessibilityLabel = label
        let h = Self.cellHeight()
        if abs(heightConstraint.constant - h) > 0.01 {
            heightConstraint.constant = h
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxW = max(20, contentView.bounds.width - 2 * MessageCell.listHorizontalPadding)
        let textFit = titleLabel.sizeThatFits(CGSize(width: maxW - 2 * Self.pillPadHorizontal, height: .greatestFiniteMagnitude))
        let pillW = min(maxW, ceil(textFit.width) + 2 * Self.pillPadHorizontal)
        let pillH = Self.pillHeight()
        let pillX = (contentView.bounds.width - pillW) / 2
        let pillY = MessageCell.verticalInset + Self.marginTop
        pillView.frame = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
        pillView.layer.cornerRadius = pillH / 2
        titleLabel.frame = CGRect(
            x: Self.pillPadHorizontal,
            y: 0,
            width: max(0, pillW - 2 * Self.pillPadHorizontal),
            height: pillH
        )
    }
}

// MARK: - §1.20 Ячейка «Загружаем более ранние…» (`.older`)

/// Страж более ранней истории в самом верху ленты (`widget.js:4601-4606`, §1.20):
/// - существует в таблице ТОЛЬКО пока `hasMore == true`;
/// - кружок `12×12` (кольцо `2 pt` `#e5e7eb` + дуга `primary` `0.8 с`) + зазор `6 pt` + текст `11 pt` `#7c7889`;
/// - видны только пока `isLoadingMore == true`; при `hasMore && !isLoadingMore` содержимое скрыто (`isHidden = true`),
///   сохраняя ту же высоту строки.
final class OlderHistoryCell: UITableViewCell {
    static let reuseIdentifier = "RevbackOlderHistoryCell"
    static let spinnerSize: CGFloat = 12
    static let spinnerStroke: CGFloat = 2
    static let gap: CGFloat = 6
    static let fontSize: CGFloat = 11

    let rowContainer = UIView()
    let spinnerView = ChatSpinnerView()
    let titleLabel = UILabel()
    private var heightConstraint: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
        isAccessibilityElement = false

        rowContainer.backgroundColor = .clear
        rowContainer.isAccessibilityElement = true
        rowContainer.accessibilityTraits = .updatesFrequently
        contentView.addSubview(rowContainer)

        rowContainer.addSubview(spinnerView)

        titleLabel.font = Self.font()
        titleLabel.textColor = Theme.secondaryInkUIColor
        titleLabel.numberOfLines = 1
        titleLabel.isAccessibilityElement = false
        rowContainer.addSubview(titleLabel)

        let spacer = UIView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.isUserInteractionEnabled = false
        contentView.addSubview(spacer)
        heightConstraint = spacer.heightAnchor.constraint(equalToConstant: Self.cellHeight())
        heightConstraint.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            spacer.topAnchor.constraint(equalTo: contentView.topAnchor),
            spacer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            spacer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            spacer.widthAnchor.constraint(equalToConstant: 1),
            heightConstraint
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    static func font() -> UIFont {
        UIFont.systemFont(ofSize: fontSize)
    }

    static func contentHeight() -> CGFloat {
        max(spinnerSize, ceil(font().lineHeight))
    }

    static func cellHeight() -> CGFloat {
        contentHeight() + 2 * MessageCell.verticalInset
    }

    func configure(isLoading: Bool, text: String, primaryHex: String) {
        let primary = BubbleStyle.primary(primaryHex)
        titleLabel.text = text
        rowContainer.accessibilityLabel = text
        rowContainer.isHidden = !isLoading
        accessibilityElementsHidden = !isLoading
        accessibilityElements = isLoading ? [rowContainer] : []
        spinnerView.configure(
            size: Self.spinnerSize,
            strokeWidth: Self.spinnerStroke,
            trackColor: Theme.spinnerTrackUIColor,
            arcColor: primary,
            active: isLoading
        )
        let h = Self.cellHeight()
        if abs(heightConstraint.constant - h) > 0.01 {
            heightConstraint.constant = h
        }
        setNeedsLayout()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        spinnerView.configure(
            size: Self.spinnerSize,
            strokeWidth: Self.spinnerStroke,
            trackColor: Theme.spinnerTrackUIColor,
            arcColor: Theme.spinnerTrackUIColor,
            active: false
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxW = max(20, contentView.bounds.width - 2 * MessageCell.listHorizontalPadding)
        let rowH = Self.contentHeight()
        let maxTextW = max(0, maxW - Self.spinnerSize - Self.gap)
        let textFit = titleLabel.sizeThatFits(CGSize(width: maxTextW, height: .greatestFiniteMagnitude))
        let labelW = min(maxTextW, ceil(textFit.width))
        let totalW = Self.spinnerSize + Self.gap + labelW
        let startX = (contentView.bounds.width - totalW) / 2
        rowContainer.frame = CGRect(x: startX, y: MessageCell.verticalInset, width: totalW, height: rowH)

        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        if rtl {
            spinnerView.frame = CGRect(
                x: totalW - Self.spinnerSize,
                y: (rowH - Self.spinnerSize) / 2,
                width: Self.spinnerSize,
                height: Self.spinnerSize
            )
            titleLabel.frame = CGRect(x: 0, y: 0, width: labelW, height: rowH)
        } else {
            spinnerView.frame = CGRect(
                x: 0,
                y: (rowH - Self.spinnerSize) / 2,
                width: Self.spinnerSize,
                height: Self.spinnerSize
            )
            titleLabel.frame = CGRect(x: Self.spinnerSize + Self.gap, y: 0, width: labelW, height: rowH)
        }
    }
}

// MARK: - §1.9 Ячейка «Печатает» (`.typing`)

/// Пузырь «Печатает» в самом низу ленты слева (`widget.js:4575-4583, 4590`, §1.9):
/// - подпись над точками (если `typing.senderName != nil`): `11 pt` `#7c7889`, отступ снизу `2 pt`;
/// - пузырь `#f3f4f8` со скруглением `(18, 18, 18, 5)`, отступы `10` сверху/снизу и `14` по бокам, высота ряда точек `20`;
/// - три точки `7×7` `#8d899a`, зазор `5`, анимация `1.2 с` с задержками `0 / 0.15 / 0.3 с` (`0→-4 pt`, alpha `0.5→1.0`),
///   при `UIAccessibility.isReduceMotionEnabled` — без анимации с alpha `0.8`.
final class OperatorTypingCell: UITableViewCell {
    static let reuseIdentifier = "RevbackOperatorTypingCell"
    static let bubblePadVertical: CGFloat = 10
    static let bubblePadHorizontal: CGFloat = 14
    static let dotsRowHeight: CGFloat = 20
    static let dotSize: CGFloat = 7
    static let dotGap: CGFloat = 5
    static let dotDelays: [CFTimeInterval] = [0, 0.15, 0.30]
    static let senderFontSize: CGFloat = 11
    static let senderBottomGap: CGFloat = 2

    static var bubbleWidth: CGFloat {
        2 * bubblePadHorizontal + 3 * dotSize + 2 * dotGap
    }

    static var bubbleHeight: CGFloat {
        2 * bubblePadVertical + dotsRowHeight
    }

    let container = UIView()
    let senderLabel = UILabel()
    let bubbleBox = UIView()
    private let bubbleShape = CAShapeLayer()
    private let dotLayers: [CALayer] = [CALayer(), CALayer(), CALayer()]

    private var leadingInset: CGFloat = MessageCell.listHorizontalPadding
    private var trailingInset: CGFloat = MessageCell.listHorizontalPadding
    private var heightConstraint: NSLayoutConstraint!
    private var reduceObserver: NSObjectProtocol?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
        isAccessibilityElement = false

        container.backgroundColor = .clear
        container.isAccessibilityElement = true
        container.accessibilityTraits = .updatesFrequently
        contentView.addSubview(container)

        senderLabel.font = Self.senderFont()
        senderLabel.textColor = Theme.secondaryInkUIColor
        senderLabel.numberOfLines = 1
        senderLabel.lineBreakMode = .byTruncatingTail
        senderLabel.isAccessibilityElement = false
        container.addSubview(senderLabel)

        bubbleShape.fillColor = Theme.theirsBgUIColor.cgColor
        bubbleBox.layer.addSublayer(bubbleShape)
        for dot in dotLayers {
            dot.backgroundColor = Theme.typingDotUIColor.cgColor
            dot.cornerRadius = Self.dotSize / 2
            bubbleBox.layer.addSublayer(dot)
        }
        container.addSubview(bubbleBox)

        let spacer = UIView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.isUserInteractionEnabled = false
        contentView.addSubview(spacer)
        heightConstraint = spacer.heightAnchor.constraint(equalToConstant: Self.cellHeight(hasSender: false))
        heightConstraint.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            spacer.topAnchor.constraint(equalTo: contentView.topAnchor),
            spacer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            spacer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            spacer.widthAnchor.constraint(equalToConstant: 1),
            heightConstraint
        ])

        accessibilityElements = [container]

        reduceObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshDotAnimations()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    deinit {
        if let reduceObserver {
            NotificationCenter.default.removeObserver(reduceObserver)
        }
    }

    static func senderFont() -> UIFont {
        UIFont.systemFont(ofSize: senderFontSize)
    }

    static func senderLineHeight() -> CGFloat {
        ceil(senderFont().lineHeight)
    }

    static func cellHeight(hasSender: Bool) -> CGFloat {
        var h = bubbleHeight + 2 * MessageCell.verticalInset
        if hasSender {
            h += senderLineHeight() + senderBottomGap
        }
        return h
    }

    func configure(
        typing: OperatorTypingUiState,
        leadingInset: CGFloat = MessageCell.listHorizontalPadding,
        trailingInset: CGFloat = MessageCell.listHorizontalPadding
    ) {
        self.leadingInset = leadingInset
        self.trailingInset = trailingInset
        let hasSender = (typing.senderName?.isEmpty == false)
        senderLabel.text = typing.senderName
        senderLabel.isHidden = !hasSender
        container.accessibilityLabel = typing.accessibilityLabel

        let h = Self.cellHeight(hasSender: hasSender)
        if abs(heightConstraint.constant - h) > 0.01 {
            heightConstraint.constant = h
        }
        setNeedsLayout()
        refreshDotAnimations()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshDotAnimations()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        for dot in dotLayers {
            dot.removeAnimation(forKey: DotWaveAnimation.animationKey)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let maxContentW = max(Self.bubbleWidth, contentView.bounds.width - leadingInset - trailingInset)
        var y: CGFloat = 0
        var senderW: CGFloat = 0

        if !senderLabel.isHidden {
            let lineH = Self.senderLineHeight()
            let fit = senderLabel.sizeThatFits(CGSize(width: maxContentW, height: .greatestFiniteMagnitude))
            senderW = min(maxContentW, ceil(fit.width))
            let sx = rtl ? (max(Self.bubbleWidth, senderW) - senderW) : 0
            senderLabel.frame = CGRect(x: sx, y: 0, width: senderW, height: lineH)
            y += lineH + Self.senderBottomGap
        }

        let boxW = Self.bubbleWidth
        let boxH = Self.bubbleHeight
        let containerW = max(boxW, senderW)
        let bx = rtl ? (containerW - boxW) : 0
        bubbleBox.frame = CGRect(x: bx, y: y, width: boxW, height: boxH)
        bubbleShape.frame = bubbleBox.bounds
        bubbleShape.path = BubblePath.make(rect: bubbleBox.bounds, isMine: false)

        let dotY = Self.bubblePadVertical + (Self.dotsRowHeight - Self.dotSize) / 2
        for (idx, dot) in dotLayers.enumerated() {
            let logicalX = Self.bubblePadHorizontal + CGFloat(idx) * (Self.dotSize + Self.dotGap)
            let dotX = rtl ? (boxW - logicalX - Self.dotSize) : logicalX
            dot.frame = CGRect(x: dotX, y: dotY, width: Self.dotSize, height: Self.dotSize)
        }

        let containerH = y + boxH
        let cx = rtl ? (contentView.bounds.width - leadingInset - containerW) : leadingInset
        container.frame = CGRect(x: cx, y: MessageCell.verticalInset, width: containerW, height: containerH)
    }

    func refreshDotAnimations() {
        guard window != nil else {
            for dot in dotLayers {
                dot.removeAnimation(forKey: DotWaveAnimation.animationKey)
            }
            return
        }
        let reduce = UIAccessibility.isReduceMotionEnabled
        for (idx, dot) in dotLayers.enumerated() {
            DotWaveAnimation.apply(
                to: dot,
                delay: Self.dotDelays[idx],
                reduceMotion: reduce,
                reduceMotionOpacity: 0.8
            )
        }
    }
}

// MARK: - §§1.5, 1.6 Ячейка приветствия и быстрых кнопок (`.intro`)

/// Ячейка приветствия и быстрых кнопок (`WelcomeIntroView`) в перевёрнутой таблице:
/// прижата к низу ленты у поля ввода, а если активен `operatorTyping` — стоит строго над пузырём «Печатает».
final class WelcomeIntroCell: UITableViewCell {
    static let reuseIdentifier = "RevbackWelcomeIntroCell"

    let introView = WelcomeIntroView()
    private var leadingInset: CGFloat = MessageCell.listHorizontalPadding
    private var trailingInset: CGFloat = MessageCell.listHorizontalPadding
    private var heightConstraint: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
        isAccessibilityElement = false

        contentView.addSubview(introView)

        let spacer = UIView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.isUserInteractionEnabled = false
        contentView.addSubview(spacer)
        heightConstraint = spacer.heightAnchor.constraint(equalToConstant: 44)
        heightConstraint.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            spacer.topAnchor.constraint(equalTo: contentView.topAnchor),
            spacer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            spacer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            spacer.widthAnchor.constraint(equalToConstant: 1),
            heightConstraint
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    static func cellHeight(welcome: WelcomeUiState, listWidth: CGFloat, sideHorizontal: CGFloat = 2 * MessageCell.listHorizontalPadding) -> CGFloat {
        let available = max(1, listWidth - sideHorizontal)
        return WelcomeIntroView.height(for: welcome, availableWidth: available) + 2 * MessageCell.verticalInset
    }

    func configure(
        welcome: WelcomeUiState,
        primaryHex: String,
        listWidth: CGFloat,
        leadingInset: CGFloat = MessageCell.listHorizontalPadding,
        trailingInset: CGFloat = MessageCell.listHorizontalPadding,
        onQuickReply: @escaping (String) -> Void
    ) {
        self.leadingInset = leadingInset
        self.trailingInset = trailingInset
        introView.configure(welcome: welcome, primaryColorHex: primaryHex, onQuickReply: onQuickReply)
        let h = Self.cellHeight(welcome: welcome, listWidth: listWidth, sideHorizontal: leadingInset + trailingInset)
        if abs(heightConstraint.constant - h) > 0.01 {
            heightConstraint.constant = h
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let left = rtl ? trailingInset : leadingInset
        let right = rtl ? leadingInset : trailingInset
        let w = max(1, contentView.bounds.width - left - right)
        let h = max(0, contentView.bounds.height - 2 * MessageCell.verticalInset)
        introView.frame = CGRect(x: left, y: MessageCell.verticalInset, width: w, height: h)
        introView.layoutIfNeeded()
    }
}
