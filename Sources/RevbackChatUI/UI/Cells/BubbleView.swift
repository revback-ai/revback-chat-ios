import UIKit

/// Цвета, размеры и шрифты пузыря на UIKit (§1.7, §1.8, §1.10, §1.11, §1.16).
enum BubbleStyle {

    // MARK: Геометрия пузыря (§1.7–§1.16)

    static let maxWidthFraction: CGFloat = 0.86
    static let paddingVertical: CGFloat = 10
    static let paddingHorizontal: CGFloat = 14
    static let bodyFontSize: CGFloat = 13.5
    static let bodyLineHeightRatio: CGFloat = 1.48
    static var bodyLineHeight: CGFloat { bodyFontSize * bodyLineHeightRatio }

    static let senderFontSize: CGFloat = 11
    static let senderBottomGap: CGFloat = 2

    static let sublineFontSize: CGFloat = 11
    static let sublineTopGap: CGFloat = 4
    static let sublineHorizontalPadding: CGFloat = 4
    static let sublineItemGap: CGFloat = 3
    static let checksSize = CGSize(width: 19, height: 14)

    static let showMoreFontSize: CGFloat = 12
    static let showMoreTopGap: CGFloat = 6
    static let collapseFadeHeight: CGFloat = 40

    static let preVerticalMargin: CGFloat = 4
    static let preVerticalPadding: CGFloat = 6
    static let preHorizontalPadding: CGFloat = 8
    static let codeCornerRadius: CGFloat = 5

    static let copyButtonSize: CGFloat = 28
    static let copyButtonRadius: CGFloat = 9
    static let copyIconSize: CGFloat = 15
    static let copyOffsetRight: CGFloat = 34
    static let copyOffsetBottom: CGFloat = 2
    static let copyFadeDuration: TimeInterval = 0.15

    // MARK: Цвета

    static func color(hex: String) -> UIColor? {
        Theme.uiColor(hex: hex)
    }

    static func primary(_ hex: String) -> UIColor {
        color(hex: hex) ?? color(hex: Theme.neutralHeaderHex)!
    }

    static var videoCoverBackground: UIColor { color(hex: Theme.videoCoverBackgroundHex)! }

    // MARK: Шрифты пузыря по роли (общие с `RowHeightEstimator`)

    enum Role {
        case sender
        case text(dim: Bool)
        case subline
        case time
        case link

        var size: CGFloat {
            switch self {
            case .sender: return BubbleStyle.senderFontSize
            case .text: return BubbleStyle.bodyFontSize
            case .subline, .time: return BubbleStyle.sublineFontSize
            case .link: return Theme.fileLinkFontSize
            }
        }

        var italic: Bool {
            if case .text(let dim) = self { return dim }
            return false
        }
    }

    static func font(_ role: Role, legibilityWeight: UILegibilityWeight) -> UIFont {
        font(size: role.size, italic: role.italic, legibilityWeight: legibilityWeight)
    }

    static func font(size: CGFloat, italic: Bool = false, legibilityWeight: UILegibilityWeight) -> UIFont {
        font(base: UIFont.systemFont(ofSize: size), italic: italic, legibilityWeight: legibilityWeight,
             systemBoldText: UIAccessibility.isBoldTextEnabled)
    }

    static func font(base: UIFont, italic: Bool, legibilityWeight: UILegibilityWeight,
                     systemBoldText: Bool) -> UIFont {
        let size = base.pointSize
        var font = base
        let alreadyHeavier = systemBoldText || weight(of: base) > UIFont.Weight.regular.rawValue + 0.01
        if legibilityWeight == .bold, !italic, !alreadyHeavier {
            font = UIFont.systemFont(ofSize: size, weight: boldTextWeight)
        }
        guard italic else { return font }
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(
            font.fontDescriptor.symbolicTraits.union(.traitItalic)) else {
            return UIFont.italicSystemFont(ofSize: size)
        }
        return UIFont(descriptor: descriptor, size: size)
    }

    static func weight(of font: UIFont) -> CGFloat {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        if let n = traits?[.weight] as? NSNumber { return CGFloat(n.doubleValue) }
        if let v = traits?[.weight] as? CGFloat { return v }
        return UIFont.Weight.regular.rawValue
    }

    static func legibility(_ traits: UITraitCollection) -> UILegibilityWeight {
        switch traits.legibilityWeight {
        case .bold: return .bold
        case .regular: return .regular
        default: return UIAccessibility.isBoldTextEnabled ? .bold : .regular
        }
    }

    static let boldTextWeight: UIFont.Weight = .semibold

    static func bodyParagraphStyle(fontSize: CGFloat = bodyFontSize) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        let lineH = fontSize * bodyLineHeightRatio
        p.minimumLineHeight = lineH
        p.maximumLineHeight = lineH
        p.lineBreakMode = .byWordWrapping
        p.alignment = .natural
        return p
    }

    static func ceilToPixel(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        let s = scale > 0 ? scale : UIScreen.main.scale
        return ceil(value * s - 0.001) / s
    }
}

/// Текстовый элемент пузыря с уведомлением о фокусе VoiceOver.
final class BubbleAXLabel: UILabel {
    var onFocus: (() -> Void)?
    var onActivate: (() -> Void)?

    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        onFocus?()
    }

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return super.accessibilityActivate() }
        onActivate()
        return true
    }
}

/// Картинка вложения или иконка `2checks` как элемент доступности.
final class BubbleAXImageView: UIImageView {
    var onFocus: (() -> Void)?
    var onActivate: (() -> Void)?

    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        onFocus?()
    }

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return super.accessibilityActivate() }
        onActivate()
        return true
    }
}

/// Элемент доступности текста блока, когда внутри блока есть отдельные ссылки.
private final class BubbleTextAccessibilityElement: UIAccessibilityElement {
    var onFocus: (() -> Void)?

    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        onFocus?()
    }
}

/// Элемент доступности кликабельной ссылки внутри `BubbleTextBlockView` (§1.10).
final class BubbleLinkAccessibilityElement: UIAccessibilityElement {
    let url: URL
    var onOpenUrl: ((URL) -> Void)?
    var onFocus: (() -> Void)?

    init(accessibilityContainer: Any, url: URL) {
        self.url = url
        super.init(accessibilityContainer: accessibilityContainer)
        accessibilityTraits = .link
    }

    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        onFocus?()
    }

    override func accessibilityActivate() -> Bool {
        onOpenUrl?(url)
        return true
    }
}

/// Один текстовый блок сообщения на TextKit 1 (`NSTextStorage` + `NSLayoutManager` + `NSTextContainer`):
/// - считает реальное число строк и нижние координаты строк для §1.11;
/// - рисует обычный абзац или отдельный блок `pre` (`rgba(17,24,39,.06)`, `r = 5`, паддинги `6 / 8`);
/// - делает точный хит-тест глифов ссылок без ложных срабатываний на пустом месте (§1.10, §1.16);
/// - экспортирует ссылки с трейтом `.link` для VoiceOver (§1.10).
final class BubbleTextBlockView: UIView {

    struct MeasureResult {
        var size: CGSize
        var lineBottoms: [CGFloat]
        var lineCount: Int { lineBottoms.count }
    }

    private let textStorage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let textContainer = NSTextContainer()

    private(set) var isCodeBlock: Bool = false
    var onOpenUrl: ((URL) -> Void)?
    var onFocus: (() -> Void)?

    var attributedText: NSAttributedString? {
        get { textStorage.length > 0 ? NSAttributedString(attributedString: textStorage) : nil }
        set {
            if let newValue {
                textStorage.setAttributedString(newValue)
            } else {
                textStorage.setAttributedString(NSAttributedString())
            }
            cachedAccessibility = nil
            setNeedsDisplay()
        }
    }

    var font: UIFont? {
        guard textStorage.length > 0 else { return nil }
        return textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
    }

    private var cachedAccessibility: [Any]?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        textContainer.lineFragmentPadding = 0
        textContainer.lineBreakMode = .byWordWrapping
        textContainer.maximumNumberOfLines = 0
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    func configureBlock(attributed: NSAttributedString, isCodeBlock: Bool) {
        self.isCodeBlock = isCodeBlock
        if isCodeBlock {
            backgroundColor = Theme.codeBgUIColor
            layer.cornerRadius = BubbleStyle.codeCornerRadius
            clipsToBounds = true
        } else {
            backgroundColor = .clear
            layer.cornerRadius = 0
            clipsToBounds = false
        }
        self.attributedText = attributed
    }

    private var textOrigin: CGPoint {
        isCodeBlock
            ? CGPoint(x: BubbleStyle.preHorizontalPadding, y: BubbleStyle.preVerticalPadding)
            : .zero
    }

    func measure(maxWidth: CGFloat, scale: CGFloat) -> MeasureResult {
        guard textStorage.length > 0 else {
            return MeasureResult(size: .zero, lineBottoms: [])
        }
        let padH: CGFloat = isCodeBlock ? BubbleStyle.preHorizontalPadding * 2 : 0
        let padV: CGFloat = isCodeBlock ? BubbleStyle.preVerticalPadding * 2 : 0
        let availTextW = max(1, maxWidth - padH)

        textContainer.size = CGSize(width: availTextW, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)

        let topOffset: CGFloat = isCodeBlock ? BubbleStyle.preVerticalPadding : 0
        var bottoms: [CGFloat] = []
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
            bottoms.append(topOffset + max(usedRect.maxY, 1))
        }
        if bottoms.isEmpty {
            bottoms.append(topOffset + BubbleStyle.ceilToPixel(used.height, scale: scale))
        }

        let measuredW = min(maxWidth, BubbleStyle.ceilToPixel(used.width, scale: scale) + padH)
        let measuredH = BubbleStyle.ceilToPixel(used.height, scale: scale) + padV
        return MeasureResult(size: CGSize(width: measuredW, height: measuredH), lineBottoms: bottoms)
    }

    override var frame: CGRect {
        didSet {
            if oldValue.size != frame.size {
                cachedAccessibility = nil
                setNeedsDisplay()
            }
        }
    }

    override func draw(_ rect: CGRect) {
        guard textStorage.length > 0 else { return }
        let origin = textOrigin
        let padH: CGFloat = isCodeBlock ? BubbleStyle.preHorizontalPadding * 2 : 0
        textContainer.size = CGSize(width: max(1, bounds.width - padH), height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)

        if !isCodeBlock {
            drawInlineCodeBackgrounds(origin: origin)
        }
        layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
    }

    private func drawInlineCodeBackgrounds(origin: CGPoint) {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        textStorage.enumerateAttribute(.backgroundColor, in: fullRange, options: []) { value, charRange, _ in
            guard let bgColor = value as? UIColor else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: textContainer
            ) { rect, _ in
                let pillRect = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: 0.5)
                let path = UIBezierPath(roundedRect: pillRect, cornerRadius: BubbleStyle.codeCornerRadius)
                bgColor.setFill()
                path.fill()
            }
        }
    }

    /// Проверяет, попала ли точка `point` (в координатах `BubbleTextBlockView`) в глиф кликабельной ссылки (§1.10).
    func linkUrl(at point: CGPoint) -> URL? {
        guard textStorage.length > 0, bounds.contains(point) else { return nil }
        let origin = textOrigin
        let padH: CGFloat = isCodeBlock ? BubbleStyle.preHorizontalPadding * 2 : 0
        textContainer.size = CGSize(width: max(1, bounds.width - padH), height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)

        let textPt = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        var fraction: CGFloat = 0
        let glyphIdx = layoutManager.glyphIndex(for: textPt, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        guard glyphIdx < layoutManager.numberOfGlyphs else { return nil }

        let glyphRect = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyphIdx, length: 1),
            in: textContainer
        ).insetBy(dx: -2, dy: -4)
        guard glyphRect.contains(textPt) else { return nil }

        let charIdx = layoutManager.characterIndexForGlyph(at: glyphIdx)
        guard charIdx < textStorage.length else { return nil }
        if let raw = textStorage.attribute(FormattedText.linkUrlAttributeKey, at: charIdx, effectiveRange: nil) as? String,
           let url = URL(string: raw) {
            return url
        }
        if let url = textStorage.attribute(.link, at: charIdx, effectiveRange: nil) as? URL {
            return url
        }
        return nil
    }

    // MARK: Доступность (текст + ссылки `.link` для VoiceOver)

    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        onFocus?()
    }

    func resolvedAccessibilityItems() -> [Any] {
        guard !isHidden, textStorage.length > 0 else { return [] }
        if let cachedAccessibility { return cachedAccessibility }

        let links = collectLinks()
        if links.isEmpty {
            isAccessibilityElement = true
            accessibilityLabel = textStorage.string
            accessibilityTraits = .staticText
            cachedAccessibility = [self]
            return [self]
        }

        isAccessibilityElement = false
        var elements: [Any] = []
        let textEl = BubbleTextAccessibilityElement(accessibilityContainer: self)
        textEl.accessibilityLabel = textStorage.string
        textEl.accessibilityTraits = .staticText
        textEl.accessibilityFrameInContainerSpace = bounds
        textEl.onFocus = onFocus
        elements.append(textEl)

        let origin = textOrigin
        let padH: CGFloat = isCodeBlock ? BubbleStyle.preHorizontalPadding * 2 : 0
        textContainer.size = CGSize(width: max(1, bounds.width - padH), height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)

        for item in links {
            let linkEl = BubbleLinkAccessibilityElement(accessibilityContainer: self, url: item.url)
            linkEl.accessibilityLabel = item.title
            linkEl.accessibilityValue = item.url.absoluteString
            let glyphRange = layoutManager.glyphRange(forCharacterRange: item.range, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                .offsetBy(dx: origin.x, dy: origin.y)
            linkEl.accessibilityFrameInContainerSpace = rect.isEmpty ? bounds : rect
            linkEl.onOpenUrl = onOpenUrl
            linkEl.onFocus = onFocus
            elements.append(linkEl)
        }
        accessibilityElements = elements
        cachedAccessibility = elements
        return elements
    }

    private func collectLinks() -> [(range: NSRange, title: String, url: URL)] {
        var result: [(NSRange, String, URL)] = []
        let full = NSRange(location: 0, length: textStorage.length)
        let nsString = textStorage.string as NSString
        textStorage.enumerateAttribute(FormattedText.linkUrlAttributeKey, in: full, options: []) { value, range, _ in
            guard let raw = value as? String, let url = URL(string: raw) else { return }
            let title = nsString.substring(with: range)
            result.append((range, title, url))
        }
        return result
    }
}

/// Пузырь сообщения на UIKit (§1.7, §1.8, §1.10, §1.11, §1.16, §1.21):
/// - `bodyView`: фон `BubblePath` (18 / 5, без обводки и без пунктира), прозрачность `row.effectiveAlpha` (`0.6` при `Failed`/повторе),
///   внутри подпись отправителя (`11 pt` `#7c7889`), блоки текста (`13.5 pt` / `1.48`, `FormattedText`, сворачивание > 25 → 15 строк + градиент `40 pt` + кнопка «Показать полностью» / «Свернуть») и вложения (`AttachmentStackView`);
/// - `copyButton`: снаружи `bodyView` справа (`34 pt` до правого края `28×28` r9, `2 pt` от низа, касание `44×44`, fade `0.15 с`);
/// - строка под пузырём (`subline`): `11 pt` `#7c7889`, отступ сверху `4 pt`, по бокам `4 pt`, `2checks` `19×14` или «Не отправлено · Повторить» (`#c62828` bold underline, касание `44×44`).
final class BubbleView: UIView, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {

    /// Само тело пузыря (приглушается до `alpha = 0.6` при `Failed` и во время повтора, не затрагивая подстроку).
    let bodyView = UIView()
    let senderLabel = BubbleAXLabel()
    /// Первый текстовый блок сообщения (сохранён под именем `textLabel` для тестов доступности и шрифтов).
    let textLabel = BubbleTextBlockView()
    private var extraTextBlocks: [BubbleTextBlockView] = []
    private let textClipView = UIView()
    private let fadeGradientLayer = CAGradientLayer()
    let showMoreButton = HitAreaButton(type: .custom)
    let attachmentsView = AttachmentStackView()

    /// Внешняя кнопка «Копировать» (§1.16): визуальная карточка `28×28` r9 внутри зоны касания `44×44`.
    let copyButton = HitAreaButton(type: .custom)
    let copyVisualBox = UIView()
    private let copyIconView = UIImageView()

    /// Строка под пузырём (§1.8).
    let sublineView = UIView()
    let sublineLabel = BubbleAXLabel()
    var timeLabel: BubbleAXLabel { sublineLabel }
    let checksImageView = BubbleAXImageView()
    let sublineRetryButton = HitAreaButton(type: .custom)

    private let fillLayer = CAShapeLayer()
    private var bodyTapRecognizer: UITapGestureRecognizer?
    private var contextMenuInteraction: UIContextMenuInteraction?

    private(set) var row: BubbleRow?
    private var primaryHex = Theme.neutralHeaderHex
    private var strings: Strings?
    private var actions: CellActions?
    private(set) var maxBubbleWidth: CGFloat = 0

    /// Состояние кнопки «Копировать» прошлой конфигурации ТОЙ ЖЕ строки — для плавной анимации `0.15 с`.
    private var previousCopyState: (id: String, visible: Bool)?
    /// Локальный кэш развёрнутости строки на случай тестов с дефолтным `CellActions.isExpanded`.
    private var localExpandedOverride: (id: String, expanded: Bool)?

    private(set) var lastMeasuredLineCount: Int = 0
    private(set) var isCurrentlyCollapsed: Bool = false

    private struct BlockPlacement {
        var view: BubbleTextBlockView
        var frame: CGRect
    }

    private struct Layout {
        var size: CGSize = .zero
        var bodyFrame: CGRect = .zero
        var senderFrame: CGRect?
        var textClipFrame: CGRect?
        var blockPlacements: [BlockPlacement] = []
        var fadeFrame: CGRect?
        var showMoreFrame: CGRect?
        var attachmentsFrame: CGRect?
        var sublineFrame: CGRect?
        var sublineLabelFrame: CGRect?
        var checksFrame: CGRect?
        var sublineRetryFrame: CGRect?
        var copyButtonFrame: CGRect = .zero
    }

    private var cachedLayout: Layout?
    private var appliedLegibility: UILegibilityWeight?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false

        bodyView.backgroundColor = .clear
        bodyView.layer.addSublayer(fillLayer)
        addSubview(bodyView)

        senderLabel.backgroundColor = .clear
        senderLabel.numberOfLines = 0
        senderLabel.textAlignment = .natural
        bodyView.addSubview(senderLabel)

        textClipView.backgroundColor = .clear
        textClipView.clipsToBounds = true
        textClipView.addSubview(textLabel)
        fadeGradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
        fadeGradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
        fadeGradientLayer.isHidden = true
        textClipView.layer.addSublayer(fadeGradientLayer)
        bodyView.addSubview(textClipView)

        showMoreButton.backgroundColor = .clear
        showMoreButton.contentHorizontalAlignment = .leading
        showMoreButton.titleLabel?.font = UIFont.systemFont(ofSize: BubbleStyle.showMoreFontSize, weight: .bold)
        showMoreButton.setTitleColor(Theme.linkUIColor, for: .normal)
        showMoreButton.onTap = { [weak self] in self?.showMoreTapped() }
        showMoreButton.isHidden = true
        bodyView.addSubview(showMoreButton)

        bodyView.addSubview(attachmentsView)
        attachmentsView.onSizeChange = { [weak self] in self?.contentSizeChanged() }

        let bodyTap = UITapGestureRecognizer(target: self, action: #selector(bodyTapped(_:)))
        bodyTap.delegate = self
        bodyTap.cancelsTouchesInView = false
        bodyView.addGestureRecognizer(bodyTap)
        self.bodyTapRecognizer = bodyTap

        setUpCopyButton()
        setUpSubline()

        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    private func setUpCopyButton() {
        copyButton.backgroundColor = .clear
        copyButton.alpha = 0
        copyButton.isHidden = true
        copyButton.isUserInteractionEnabled = false
        copyButton.onTap = { [weak self] in self?.copyButtonTapped() }

        copyVisualBox.isUserInteractionEnabled = false
        copyVisualBox.backgroundColor = .white
        copyVisualBox.layer.cornerRadius = BubbleStyle.copyButtonRadius
        copyVisualBox.layer.borderWidth = 1
        copyVisualBox.layer.borderColor = Theme.copyBorderUIColor.cgColor

        copyIconView.isUserInteractionEnabled = false
        copyIconView.contentMode = .scaleAspectFit
        copyIconView.image = Icons.uiImage(
            d: Icons.copy,
            viewBox: Icons.defaultViewBox,
            size: CGSize(width: BubbleStyle.copyIconSize, height: BubbleStyle.copyIconSize),
            color: Theme.copyIconUIColor,
            strokeWidthInViewBox: Icons.copyStrokeInViewBox
        )
        copyVisualBox.addSubview(copyIconView)
        copyButton.addSubview(copyVisualBox)
        addSubview(copyButton)
    }

    private func setUpSubline() {
        sublineView.backgroundColor = .clear
        sublineView.clipsToBounds = false
        addSubview(sublineView)

        sublineLabel.backgroundColor = .clear
        sublineLabel.numberOfLines = 1
        sublineLabel.textColor = Theme.secondaryInkUIColor
        sublineView.addSubview(sublineLabel)

        checksImageView.contentMode = .scaleAspectFit
        checksImageView.isHidden = true
        sublineView.addSubview(checksImageView)

        sublineRetryButton.backgroundColor = .clear
        sublineRetryButton.isHidden = true
        sublineRetryButton.onTap = { [weak self] in self?.sublineRetryTapped() }
        sublineView.addSubview(sublineRetryButton)
    }

    // MARK: настройка

    func configure(row: BubbleRow, primaryHex: String, strings: Strings, maxBubbleWidth: CGFloat,
                   actions: CellActions) {
        let sameRowId = self.row?.id == row.id
        if !sameRowId {
            localExpandedOverride = nil
            previousCopyState = nil
        }
        self.row = row
        self.primaryHex = primaryHex
        self.strings = strings
        self.actions = actions
        self.maxBubbleWidth = maxBubbleWidth

        applyContent()
        attachmentsView.configure(row: row, primaryHex: primaryHex, strings: strings, actions: actions)
        attachmentsView.isHidden = row.attachments.isEmpty
        applyInteraction()
        applyCopyButtonState(sameRowId: sameRowId)
        contentSizeChanged()
    }

    func prepareForReuse() {
        attachmentsView.cancelLoads()
        previousCopyState = nil
        localExpandedOverride = nil
    }

    private var legibility: UILegibilityWeight { BubbleStyle.legibility(traitCollection) }

    private var bubbleInkColor: UIColor {
        guard let row else { return Theme.theirsInkUIColor }
        return row.isMine ? Theme.onPrimaryUIColor(hex: primaryHex) : Theme.theirsInkUIColor
    }

    private var bubbleFillColor: UIColor {
        guard let row else { return Theme.theirsBgUIColor }
        return row.isMine ? BubbleStyle.primary(primaryHex) : Theme.theirsBgUIColor
    }

    private var isRowExpanded: Bool {
        guard let row else { return false }
        if actions?.isExpanded(row.id) == true {
            return true
        }
        if let local = localExpandedOverride, local.id == row.id {
            return local.expanded
        }
        return false
    }

    private var allTextBlocks: [BubbleTextBlockView] {
        [textLabel] + extraTextBlocks
    }

    private func applyContent() {
        guard let row, let strings else { return }
        let weight = legibility
        appliedLegibility = weight

        // §1.7: подпись отправителя внутри чужого пузыря над текстом — 11 pt, `#7c7889`, отступ снизу 2 pt.
        if let name = row.senderName, !name.isEmpty {
            senderLabel.isHidden = false
            senderLabel.text = name
            senderLabel.font = BubbleStyle.font(.sender, legibilityWeight: weight)
            senderLabel.textColor = Theme.secondaryInkUIColor
            senderLabel.alpha = 1
        } else {
            senderLabel.isHidden = true
            senderLabel.text = nil
        }

        // §1.7, §1.10: текст или блоки `FormattedText`
        configureTextBlocks(row: row, weight: weight)

        // §1.7, §1.8: фон без рамок и без красного пунктира; прозрачность 0.6 только на `bodyView`.
        fillLayer.fillColor = bubbleFillColor.cgColor
        bodyView.alpha = row.effectiveAlpha
        fadeGradientLayer.colors = [
            Theme.theirsBgUIColor.withAlphaComponent(0).cgColor,
            Theme.theirsBgUIColor.cgColor
        ]

        // §1.8: строка под пузырём
        configureSubline(row: row, strings: strings, weight: weight)

        // §1.16: подпись кнопки «Копировать»
        copyButton.accessibilityLabel = strings.copy
        copyVisualBox.layer.borderColor = Theme.copyBorderUIColor.cgColor
    }

    private func configureTextBlocks(row: BubbleRow, weight: UILegibilityWeight) {
        let openUrlHandler: (URL) -> Void = { [weak self] url in
            self?.actions?.openUrl(url)
        }

        if !row.isMine, !row.deleted, !row.unreadable, let formatted = row.formatted {
            let paragraphStyle = BubbleStyle.bodyParagraphStyle(fontSize: BubbleStyle.bodyFontSize)
            let blocks = FormattedText.blocks(
                formatted: formatted,
                baseFontSize: BubbleStyle.bodyFontSize,
                baseColor: Theme.theirsInkUIColor,
                linkColor: Theme.linkUIColor,
                codeBgColor: Theme.codeBgUIColor,
                paragraphStyle: paragraphStyle,
                legibilityWeight: weight
            ).filter { block in
                switch block {
                case .paragraph(let attr), .codeBlock(let attr): return attr.length > 0
                }
            }

            if blocks.isEmpty {
                hideAllTextBlocks()
                return
            }

            syncExtraTextBlocks(neededCount: max(0, blocks.count - 1))
            textClipView.isHidden = false
            let views = allTextBlocks
            for (idx, block) in blocks.enumerated() {
                let view = views[idx]
                view.isHidden = false
                view.alpha = 1
                view.onOpenUrl = openUrlHandler
                switch block {
                case .paragraph(let attr):
                    view.configureBlock(attributed: attr, isCodeBlock: false)
                case .codeBlock(let attr):
                    view.configureBlock(attributed: attr, isCodeBlock: true)
                }
            }
            return
        }

        syncExtraTextBlocks(neededCount: 0)
        if let text = row.text, !text.isEmpty {
            let dim = row.deleted || row.unreadable
            let font = BubbleStyle.font(.text(dim: dim), legibilityWeight: weight)
            let paragraph = BubbleStyle.bodyParagraphStyle(fontSize: BubbleStyle.bodyFontSize)
            let baselineOffset = (BubbleStyle.bodyLineHeight - font.lineHeight) / 4
            let attr = NSAttributedString(string: text, attributes: [
                .font: font,
                .foregroundColor: bubbleInkColor,
                .paragraphStyle: paragraph,
                .baselineOffset: baselineOffset
            ])
            textClipView.isHidden = false
            textLabel.isHidden = false
            textLabel.alpha = dim ? CGFloat(Theme.deletedOpacity) : 1
            textLabel.onOpenUrl = openUrlHandler
            textLabel.configureBlock(attributed: attr, isCodeBlock: false)
        } else {
            hideAllTextBlocks()
        }
    }

    private func hideAllTextBlocks() {
        syncExtraTextBlocks(neededCount: 0)
        textClipView.isHidden = true
        textLabel.isHidden = true
        textLabel.attributedText = nil
        showMoreButton.isHidden = true
        fadeGradientLayer.isHidden = true
    }

    private func syncExtraTextBlocks(neededCount: Int) {
        while extraTextBlocks.count > neededCount {
            let last = extraTextBlocks.removeLast()
            last.removeFromSuperview()
        }
        while extraTextBlocks.count < neededCount {
            let v = BubbleTextBlockView()
            textClipView.addSubview(v)
            extraTextBlocks.append(v)
        }
    }

    private func configureSubline(row: BubbleRow, strings: Strings, weight: UILegibilityWeight) {
        let subline = row.effectiveSubline
        let sublineFont = BubbleStyle.font(.subline, legibilityWeight: weight)
        sublineLabel.font = sublineFont
        sublineLabel.textColor = Theme.secondaryInkUIColor

        switch subline {
        case .none:
            sublineView.isHidden = true
            sublineLabel.isHidden = true
            sublineLabel.text = nil
            checksImageView.isHidden = true
            sublineRetryButton.isHidden = true

        case .timeOnly(let time):
            sublineView.isHidden = false
            sublineLabel.isHidden = false
            sublineLabel.text = time
            checksImageView.isHidden = true
            sublineRetryButton.isHidden = true

        case .timeWithChecks(let time, let read):
            sublineView.isHidden = false
            sublineLabel.isHidden = false
            sublineLabel.text = time
            checksImageView.isHidden = false
            let checksColor = read ? Theme.checksReadUIColor : Theme.checksSentUIColor
            checksImageView.image = Icons.uiImage(
                d: Icons.twoChecks,
                viewBox: Icons.twoChecksViewBox,
                size: BubbleStyle.checksSize,
                color: checksColor,
                strokeWidthInViewBox: nil
            )
            checksImageView.isAccessibilityElement = true
            checksImageView.accessibilityLabel = read ? strings.read : strings.sent
            checksImageView.accessibilityTraits = .staticText
            sublineRetryButton.isHidden = true

        case .sendingRetry:
            sublineView.isHidden = false
            sublineLabel.isHidden = false
            sublineLabel.text = strings.sending
            checksImageView.isHidden = true
            sublineRetryButton.isHidden = true

        case .failedRetry:
            sublineView.isHidden = false
            sublineLabel.isHidden = false
            sublineLabel.text = "\(strings.notSent) · "
            checksImageView.isHidden = true
            sublineRetryButton.isHidden = false
            let retryFont = UIFont.systemFont(ofSize: BubbleStyle.sublineFontSize, weight: .bold)
            let retryAttr = NSAttributedString(
                string: strings.retry,
                attributes: [
                    .font: retryFont,
                    .foregroundColor: Theme.retryInkUIColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: Theme.retryInkUIColor
                ]
            )
            sublineRetryButton.setAttributedTitle(retryAttr, for: .normal)
            sublineRetryButton.accessibilityLabel = strings.retry
        }
    }

    private func applyCopyButtonState(sameRowId: Bool) {
        guard let row else { return }
        let shouldShow = row.canCopy && row.copyVisible
        let targetAlpha: CGFloat = shouldShow ? 1 : 0
        copyButton.isUserInteractionEnabled = shouldShow

        let animate = sameRowId
            && previousCopyState?.id == row.id
            && previousCopyState?.visible != shouldShow
            && !UIAccessibility.isReduceMotionEnabled

        previousCopyState = (row.id, shouldShow)

        if !row.canCopy {
            copyButton.layer.removeAllAnimations()
            copyButton.alpha = 0
            copyButton.isHidden = true
            return
        }

        if animate {
            copyButton.isHidden = false
            UIView.animate(withDuration: BubbleStyle.copyFadeDuration, animations: {
                self.copyButton.alpha = targetAlpha
            }, completion: { _ in
                if !(self.row?.copyVisible ?? false) {
                    self.copyButton.isHidden = true
                }
            })
        } else {
            copyButton.layer.removeAllAnimations()
            copyButton.alpha = targetAlpha
            copyButton.isHidden = !shouldShow
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        copyVisualBox.layer.borderColor = Theme.copyBorderUIColor.cgColor
        fadeGradientLayer.colors = [
            Theme.theirsBgUIColor.withAlphaComponent(0).cgColor,
            Theme.theirsBgUIColor.cgColor
        ]
        if appliedLegibility != nil, appliedLegibility != legibility {
            applyContent()
            attachmentsView.legibilityChanged()
            contentSizeChanged()
            if let id = row?.id { actions?.contentHeightChanged(id) }
        } else if previous?.layoutDirection != traitCollection.layoutDirection
                    || previous?.displayScale != traitCollection.displayScale {
            contentSizeChanged()
        }
    }

    // MARK: жесты и контекстное меню (§1.8, §1.10, §1.11, §1.16)

    /// §1.8: у серверного своего `Failed` (`isMine && failed && localId == nil`) работает долгое нажатие
    /// `UIContextMenuInteraction` «Отменить отправку»; тап по пузырю НЕ повторяет.
    var isServerFailedOwnRow: Bool {
        guard let row else { return false }
        return row.isMine && row.failed && row.localId == nil
    }

    private func applyInteraction() {
        if isServerFailedOwnRow {
            if contextMenuInteraction == nil {
                let menu = UIContextMenuInteraction(delegate: self)
                bodyView.addInteraction(menu)
                contextMenuInteraction = menu
            }
        } else if let menu = contextMenuInteraction {
            bodyView.removeInteraction(menu)
            contextMenuInteraction = nil
        }
        bodyTapRecognizer?.isEnabled = !(row?.isMine ?? true)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard isServerFailedOwnRow, let row, let strings else { return nil }
        let targetId = row.messageId ?? row.id
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let cancelAction = UIAction(
                title: strings.cancelSending,
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                self?.actions?.cancel(targetId)
            }
            return UIMenu(title: "", children: [cancelAction])
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === bodyTapRecognizer {
            var v: UIView? = touch.view
            while let current = v, current !== bodyView {
                if current === showMoreButton || current === attachmentsView {
                    return false
                }
                v = current.superview
            }
        }
        return true
    }

    @objc private func bodyTapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let pt = recognizer.location(in: bodyView)
        simulateBodyTap(at: pt)
    }

    /// Обработка тапа по телу чужого пузыря в координатах `bodyView` (§1.10, §1.16):
    /// - попали в глиф ссылки → открывает `openUrl(url)` и НЕ переключает кнопку «Копировать»;
    /// - попали мимо ссылок → при `row.canCopy` переключает кнопку «Копировать».
    func simulateBodyTap(at pointInBody: CGPoint) {
        guard let row, !row.isMine else { return }
        if !textClipView.isHidden {
            let clipPt = bodyView.convert(pointInBody, to: textClipView)
            if textClipView.bounds.contains(clipPt) {
                for block in allTextBlocks where !block.isHidden {
                    let blockPt = textClipView.convert(clipPt, to: block)
                    if let url = block.linkUrl(at: blockPt) {
                        actions?.openUrl(url)
                        return
                    }
                }
            }
        }
        if row.canCopy {
            actions?.toggleCopy(row.messageId ?? row.id)
        }
    }

    @objc private func showMoreTapped() {
        guard let row else { return }
        let next = !isRowExpanded
        localExpandedOverride = (row.id, next)
        actions?.setExpanded(row.id, next)
        contentSizeChanged()
        actions?.contentHeightChanged(row.id)
    }

    @objc private func copyButtonTapped() {
        guard let row, row.canCopy else { return }
        actions?.copyMessage(row.messageId ?? row.id)
    }

    @objc private func sublineRetryTapped() {
        guard let row else { return }
        if let localId = row.localId {
            actions?.retryPending(localId)
        } else {
            actions?.retry(row.messageId ?? row.id)
        }
    }

    // MARK: хит-тест внешних зон касания 44×44 (кнопка «Копировать», «Повторить» в подстроке и `.up-plate`)

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if !copyButton.isHidden, copyButton.isUserInteractionEnabled {
            let copyPt = convert(point, to: copyButton)
            if copyButton.point(inside: copyPt, with: event) { return true }
        }
        if !sublineView.isHidden, !sublineRetryButton.isHidden {
            let retryPt = convert(point, to: sublineRetryButton)
            if sublineRetryButton.point(inside: retryPt, with: event) { return true }
        }
        if !attachmentsView.isHidden {
            let attPt = convert(point, to: attachmentsView)
            if attachmentsView.point(inside: attPt, with: event) { return true }
        }
        return super.point(inside: point, with: event)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, alpha > 0.01 else { return nil }
        if !copyButton.isHidden, copyButton.isUserInteractionEnabled {
            let copyPt = convert(point, to: copyButton)
            if copyButton.point(inside: copyPt, with: event) {
                return copyButton
            }
        }
        if !sublineView.isHidden, !sublineRetryButton.isHidden {
            let retryPt = convert(point, to: sublineRetryButton)
            if sublineRetryButton.point(inside: retryPt, with: event) {
                return sublineRetryButton
            }
        }
        if !attachmentsView.isHidden {
            let attPt = convert(point, to: attachmentsView)
            if let hit = attachmentsView.hitTest(attPt, with: event) {
                return hit
            }
        }
        return super.hitTest(point, with: event)
    }

    // MARK: доступность (§9, §1.8, §1.10, §1.16)

    private func applyAccessibility() {
        guard row != nil, let strings else { return }
        let focus: () -> Void = { [weak self] in
            guard let self, let id = self.row?.id else { return }
            self.actions?.accessibilityFocused(id)
        }
        senderLabel.onFocus = focus
        sublineLabel.onFocus = focus
        checksImageView.onFocus = focus
        for block in allTextBlocks { block.onFocus = focus }
        attachmentsView.onFocus = focus

        isAccessibilityElement = false
        accessibilityLabel = nil
        accessibilityTraits = .none

        let cancelCustomActions: [UIAccessibilityCustomAction]? = isServerFailedOwnRow ? [
            UIAccessibilityCustomAction(name: strings.cancelSending) { [weak self] _ in
                guard let self, let r = self.row else { return false }
                self.actions?.cancel(r.messageId ?? r.id)
                return true
            }
        ] : nil

        var elements: [Any] = []
        if !senderLabel.isHidden {
            senderLabel.accessibilityCustomActions = cancelCustomActions
            elements.append(senderLabel)
        }
        if !textClipView.isHidden {
            for block in allTextBlocks where !block.isHidden {
                let items = block.resolvedAccessibilityItems()
                for item in items {
                    if let obj = item as? NSObject {
                        obj.accessibilityCustomActions = cancelCustomActions
                    }
                }
                elements.append(contentsOf: items)
            }
        }
        if !showMoreButton.isHidden {
            elements.append(showMoreButton)
        }
        let attItems = attachmentsView.accessibilityItems
        for item in attItems {
            if let obj = item as? NSObject, cancelCustomActions != nil, obj.accessibilityCustomActions == nil {
                obj.accessibilityCustomActions = cancelCustomActions
            }
        }
        elements.append(contentsOf: attItems)

        if !copyButton.isHidden, copyButton.isUserInteractionEnabled {
            elements.append(copyButton)
        }
        if !sublineView.isHidden {
            if !sublineLabel.isHidden {
                sublineLabel.accessibilityCustomActions = cancelCustomActions
                elements.append(sublineLabel)
            }
            if !checksImageView.isHidden {
                elements.append(checksImageView)
            }
            if !sublineRetryButton.isHidden {
                sublineRetryButton.accessibilityCustomActions = cancelCustomActions
                elements.append(sublineRetryButton)
            }
        }
        accessibilityCustomActions = cancelCustomActions
        accessibilityElements = elements
    }

    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        if let id = row?.id { actions?.accessibilityFocused(id) }
    }

    // MARK: раскладка

    private func contentSizeChanged() {
        cachedLayout = nil
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private var scale: CGFloat {
        traitCollection.displayScale > 0 ? traitCollection.displayScale : UIScreen.main.scale
    }

    private func labelSize(_ label: UILabel, maxWidth: CGFloat) -> CGSize {
        let fit = label.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        return CGSize(width: min(BubbleStyle.ceilToPixel(fit.width, scale: scale), maxWidth),
                      height: BubbleStyle.ceilToPixel(fit.height, scale: scale))
    }

    private func measure() -> Layout {
        if let cachedLayout { return cachedLayout }
        if appliedLegibility != nil, appliedLegibility != legibility {
            applyContent()
            attachmentsView.legibilityChanged()
        }
        guard let row, let strings else { return Layout() }

        let padH = BubbleStyle.paddingHorizontal
        let padV = BubbleStyle.paddingVertical
        let innerMax = max(1, maxBubbleWidth - 2 * padH)

        var layout = Layout()
        var bodyContentWidth: CGFloat = 0
        var y = padV

        // 1. Подпись отправителя
        if !senderLabel.isHidden {
            let s = labelSize(senderLabel, maxWidth: innerMax)
            layout.senderFrame = CGRect(x: padH, y: y, width: s.width, height: s.height)
            bodyContentWidth = max(bodyContentWidth, s.width)
            y += s.height + BubbleStyle.senderBottomGap
        }

        // 2. Текст / блоки `FormattedText` + сворачивание §1.11 (> 25 строк → 15 строк + градиент 40 pt + кнопка)
        var collapsible = false
        var collapsed = false
        if !textClipView.isHidden {
            let activeBlocks = allTextBlocks.filter { !$0.isHidden }
            var blockY: CGFloat = 0
            var maxBlockW: CGFloat = 0
            var totalLines = 0
            var blockInfos: [(view: BubbleTextBlockView, y: CGFloat, res: BubbleTextBlockView.MeasureResult)] = []

            for block in activeBlocks {
                if block.isCodeBlock {
                    blockY += BubbleStyle.preVerticalMargin
                }
                let res = block.measure(maxWidth: innerMax, scale: scale)
                blockInfos.append((block, blockY, res))
                maxBlockW = max(maxBlockW, res.size.width)
                totalLines += res.lineCount
                blockY += res.size.height
                if block.isCodeBlock {
                    blockY += BubbleStyle.preVerticalMargin
                }
            }

            lastMeasuredLineCount = totalLines
            let isDel = row.deleted || row.unreadable
            collapsible = BubbleState.isCollapsible(lineCount: totalLines, isMine: row.isMine, isDeleted: isDel)
            let expanded = isRowExpanded
            collapsed = BubbleState.shouldCollapse(
                lineCount: totalLines,
                isExpanded: expanded,
                isMine: row.isMine,
                isDeleted: isDel
            )
            isCurrentlyCollapsed = collapsed

            if collapsible {
                let btnTitle = expanded ? strings.showLess : strings.showMore
                showMoreButton.setTitle(btnTitle, for: .normal)
                showMoreButton.accessibilityLabel = btnTitle
                showMoreButton.isHidden = false
                let btnFit = showMoreButton.titleLabel?.sizeThatFits(
                    CGSize(width: innerMax, height: .greatestFiniteMagnitude)
                ) ?? .zero
                let btnW = min(innerMax, BubbleStyle.ceilToPixel(btnFit.width, scale: scale))
                maxBlockW = max(maxBlockW, btnW)
            } else {
                showMoreButton.isHidden = true
            }

            var placements: [BlockPlacement] = []
            for info in blockInfos {
                let w = info.view.isCodeBlock ? maxBlockW : info.res.size.width
                placements.append(BlockPlacement(
                    view: info.view,
                    frame: CGRect(x: 0, y: info.y, width: w, height: info.res.size.height)
                ))
            }
            layout.blockPlacements = placements

            var visibleTextH = blockY
            if collapsed {
                var rem = BubbleState.collapseToLines
                for info in blockInfos {
                    if info.res.lineCount >= rem, rem > 0 {
                        let clamped = info.y + info.res.lineBottoms[rem - 1]
                        visibleTextH = min(blockY, BubbleStyle.ceilToPixel(clamped, scale: scale))
                        break
                    }
                    rem -= info.res.lineCount
                }
                let fadeH = min(BubbleStyle.collapseFadeHeight, visibleTextH)
                layout.fadeFrame = CGRect(x: 0, y: max(0, visibleTextH - fadeH), width: maxBlockW, height: fadeH)
            } else {
                layout.fadeFrame = nil
            }

            layout.textClipFrame = CGRect(x: padH, y: y, width: maxBlockW, height: visibleTextH)
            bodyContentWidth = max(bodyContentWidth, maxBlockW)
            y += visibleTextH

            if collapsible {
                let btnFit = showMoreButton.titleLabel?.sizeThatFits(
                    CGSize(width: innerMax, height: .greatestFiniteMagnitude)
                ) ?? .zero
                let btnW = min(innerMax, BubbleStyle.ceilToPixel(btnFit.width, scale: scale))
                let btnH = BubbleStyle.ceilToPixel(btnFit.height, scale: scale)
                y += BubbleStyle.showMoreTopGap
                layout.showMoreFrame = CGRect(x: padH, y: y, width: btnW, height: btnH)
                y += btnH
            }
        } else {
            lastMeasuredLineCount = 0
            isCurrentlyCollapsed = false
            showMoreButton.isHidden = true
        }

        // 3. Вложения
        if !attachmentsView.isHidden {
            if !senderLabel.isHidden || !textClipView.isHidden {
                y += Theme.attachmentTopGap
            } else {
                y += Theme.attachmentTopGap
            }
            let attSize = attachmentsView.measure(maxWidth: innerMax)
            layout.attachmentsFrame = CGRect(x: padH, y: y, width: attSize.width, height: attSize.height)
            bodyContentWidth = max(bodyContentWidth, attSize.width)
            y += attSize.height
        }

        // Выравнивание ширины `codeBlock` на полную внутреннюю ширину пузыря (`display: block` в CSS).
        for idx in layout.blockPlacements.indices where layout.blockPlacements[idx].view.isCodeBlock {
            layout.blockPlacements[idx].frame.size.width = bodyContentWidth
        }
        if var clip = layout.textClipFrame, clip.width < bodyContentWidth {
            let hasCode = layout.blockPlacements.contains { $0.view.isCodeBlock }
            if hasCode || collapsed {
                clip.size.width = bodyContentWidth
                layout.textClipFrame = clip
                if var fade = layout.fadeFrame {
                    fade.size.width = bodyContentWidth
                    layout.fadeFrame = fade
                }
            }
        }

        let bodyWidth = bodyContentWidth + 2 * padH
        let bodyHeight = y + padV

        // 4. Строка под пузырём (§1.8)
        var sublineContentW: CGFloat = 0
        var sublineH: CGFloat = 0
        var subLabelSize: CGSize = .zero
        var retrySize: CGSize = .zero

        if !sublineView.isHidden {
            if !sublineLabel.isHidden {
                subLabelSize = labelSize(sublineLabel, maxWidth: max(innerMax, 240))
                sublineContentW += subLabelSize.width
                sublineH = max(sublineH, subLabelSize.height)
            }
            if !checksImageView.isHidden {
                if sublineContentW > 0 { sublineContentW += BubbleStyle.sublineItemGap }
                sublineContentW += BubbleStyle.checksSize.width
                sublineH = max(sublineH, BubbleStyle.checksSize.height)
            }
            if !sublineRetryButton.isHidden {
                let rFit = sublineRetryButton.titleLabel?.sizeThatFits(
                    CGSize(width: CGFloat(240), height: CGFloat.greatestFiniteMagnitude)
                ) ?? .zero
                retrySize = CGSize(
                    width: BubbleStyle.ceilToPixel(rFit.width, scale: scale),
                    height: BubbleStyle.ceilToPixel(rFit.height, scale: scale)
                )
                sublineContentW += retrySize.width
                sublineH = max(sublineH, retrySize.height)
            }
        }

        let sublineTotalW = sublineView.isHidden ? 0 : (sublineContentW + 2 * BubbleStyle.sublineHorizontalPadding)
        let totalWidth = max(bodyWidth, sublineTotalW)
        let bodyX = row.isMine ? (totalWidth - bodyWidth) : 0
        layout.bodyFrame = CGRect(x: bodyX, y: 0, width: bodyWidth, height: bodyHeight)

        var totalHeight = bodyHeight
        if !sublineView.isHidden, sublineH > 0 {
            let subY = bodyHeight + BubbleStyle.sublineTopGap
            let subX = row.isMine ? (totalWidth - sublineTotalW) : 0
            layout.sublineFrame = CGRect(x: subX, y: subY, width: sublineTotalW, height: sublineH)

            var sx = BubbleStyle.sublineHorizontalPadding
            if !sublineLabel.isHidden {
                layout.sublineLabelFrame = CGRect(
                    x: sx,
                    y: (sublineH - subLabelSize.height) / 2,
                    width: subLabelSize.width,
                    height: subLabelSize.height
                )
                sx += subLabelSize.width
            }
            if !checksImageView.isHidden {
                sx += BubbleStyle.sublineItemGap
                layout.checksFrame = CGRect(
                    x: sx,
                    y: (sublineH - BubbleStyle.checksSize.height) / 2,
                    width: BubbleStyle.checksSize.width,
                    height: BubbleStyle.checksSize.height
                )
                sx += BubbleStyle.checksSize.width
            }
            if !sublineRetryButton.isHidden {
                layout.sublineRetryFrame = CGRect(
                    x: sx,
                    y: (sublineH - retrySize.height) / 2,
                    width: retrySize.width,
                    height: retrySize.height
                )
            }
            totalHeight = subY + sublineH
        }

        // 5. Внешняя кнопка «Копировать» (§1.16): `34 pt` от правого края тела пузыря до правого края `28×28`, `2 pt` от низа.
        let visualSize = BubbleStyle.copyButtonSize
        let touchSize = Theme.minHitTarget
        let visualLeft = layout.bodyFrame.maxX + BubbleStyle.copyOffsetRight - visualSize
        let visualTop = layout.bodyFrame.maxY - BubbleStyle.copyOffsetBottom - visualSize
        layout.copyButtonFrame = CGRect(
            x: visualLeft - (touchSize - visualSize) / 2,
            y: visualTop - (touchSize - visualSize) / 2,
            width: touchSize,
            height: touchSize
        )

        layout.size = CGSize(width: totalWidth, height: totalHeight)
        cachedLayout = layout
        return layout
    }

    var measuredSize: CGSize { measure().size }

    override var intrinsicContentSize: CGSize { measure().size }

    override func sizeThatFits(_ size: CGSize) -> CGSize { measure().size }

    override func layoutSubviews() {
        super.layoutSubviews()
        let layout = measure()
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft

        func mirrorIn(_ totalW: CGFloat, _ rect: CGRect) -> CGRect {
            rtl ? CGRect(x: totalW - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect
        }

        let bodyFrame = mirrorIn(layout.size.width, layout.bodyFrame)
        bodyView.frame = bodyFrame

        if let sf = layout.senderFrame {
            senderLabel.frame = mirrorIn(bodyFrame.width, sf)
        }
        if let tf = layout.textClipFrame {
            let placedClip = mirrorIn(bodyFrame.width, tf)
            textClipView.frame = placedClip
            for bp in layout.blockPlacements {
                bp.view.frame = mirrorIn(placedClip.width, bp.frame)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let ff = layout.fadeFrame {
                fadeGradientLayer.isHidden = false
                fadeGradientLayer.frame = CGRect(x: 0, y: ff.minY, width: placedClip.width, height: ff.height)
            } else {
                fadeGradientLayer.isHidden = true
            }
            CATransaction.commit()
        } else {
            fadeGradientLayer.isHidden = true
        }
        if let mf = layout.showMoreFrame {
            showMoreButton.frame = mirrorIn(bodyFrame.width, mf)
        }
        if let af = layout.attachmentsFrame {
            attachmentsView.frame = mirrorIn(bodyFrame.width, af)
        }

        if let subFrame = layout.sublineFrame {
            let placedSub = mirrorIn(layout.size.width, subFrame)
            sublineView.frame = placedSub
            if let lf = layout.sublineLabelFrame {
                sublineLabel.frame = mirrorIn(placedSub.width, lf)
            }
            if let cf = layout.checksFrame {
                checksImageView.frame = mirrorIn(placedSub.width, cf)
            }
            if let rf = layout.sublineRetryFrame {
                sublineRetryButton.frame = mirrorIn(placedSub.width, rf)
            }
        }

        let copyFrame: CGRect
        if rtl {
            let visualSize = BubbleStyle.copyButtonSize
            let touchSize = Theme.minHitTarget
            let visualLeft = bodyFrame.minX - BubbleStyle.copyOffsetRight
            let visualTop = bodyFrame.maxY - BubbleStyle.copyOffsetBottom - visualSize
            copyFrame = CGRect(
                x: visualLeft - (touchSize - visualSize) / 2,
                y: visualTop - (touchSize - visualSize) / 2,
                width: touchSize,
                height: touchSize
            )
        } else {
            copyFrame = layout.copyButtonFrame
        }
        copyButton.frame = copyFrame
        let vSize = BubbleStyle.copyButtonSize
        copyVisualBox.frame = CGRect(
            x: (copyFrame.width - vSize) / 2,
            y: (copyFrame.height - vSize) / 2,
            width: vSize,
            height: vSize
        )
        let iSize = BubbleStyle.copyIconSize
        copyIconView.frame = CGRect(
            x: (vSize - iSize) / 2,
            y: (vSize - iSize) / 2,
            width: iSize,
            height: iSize
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Форма `BubblePath` не зеркалится в RTL (хвост своего всегда справа внизу, чужого — слева внизу).
        fillLayer.frame = bodyView.bounds
        fillLayer.path = BubblePath.make(rect: bodyView.bounds, isMine: row?.isMine ?? false)
        CATransaction.commit()

        applyAccessibility()
    }
}
