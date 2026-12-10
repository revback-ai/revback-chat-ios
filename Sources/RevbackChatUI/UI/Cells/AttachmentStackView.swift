import CoreText
import UIKit

/// §1.7, §1.21: вложения внутри пузыря колонкой, зазор `4 pt`, отступ сверху `5 pt` (его держит `BubbleView`).
/// - фото: `<= 200×180` (`Theme.photoFittedSize`), скругление `8 pt`, подложка `#f3f4f8`;
/// - ссылка на файл: `13 pt`, подчёркнута — в чужом пузыре `#1a66d6`, в своём `onPrimary` (#319 п. 16.2, п. 17);
/// - видео: `200 × (60...240)`, скругление `8 pt`, фон `#1f2329`, круг «плей» `40×40` `rgba(0,0,0,.55)` со знаком ▶ `18 pt`
///   белым, длительность справа снизу (`inset 6`, `rgba(0,0,0,.6)`, `r6`, `1 / 6`, `12 pt` белый);
/// - плашка загрузки `.up-plate` (§1.21): поверх снизу на фото/видео (отступы `4 pt`), под именем файла у документа (отступ `2 pt`).
final class AttachmentStackView: UIView {

    static let uploadPlateMediaInset: CGFloat = 4
    static let uploadPlateDocTopGap: CGFloat = 2

    /// Одно вложение. Фото и видео с отказом рисуются ссылкой (§5 п. 7), поэтому у них есть и картинка, и ссылка.
    final class Slot {
        var attachment: AttachmentRow
        let imageView = BubbleAXImageView()
        let label = BubbleAXLabel()
        let videoOverlay: VideoOverlayView?
        let uploadPlateView = UploadPlateView()
        var state: ImageSlotState
        var task: Task<Void, Never>?
        var coverSources: [CoverSource] = []

        init(attachment: AttachmentRow, state: ImageSlotState) {
            self.attachment = attachment
            self.state = state
            videoOverlay = !attachment.unsupported && attachment.kind == .video ? VideoOverlayView() : nil
        }

        var isPhoto: Bool { !attachment.unsupported && attachment.kind == .photo }
        var isVideo: Bool { !attachment.unsupported && attachment.kind == .video }
        var isMedia: Bool { isPhoto || isVideo }
        var showsLabel: Bool { !isMedia || state == .failed }
        var hasDocUploadPlate: Bool { !attachment.unsupported && showsLabel && attachment.uploadPlate != nil }
        var hasMediaUploadPlate: Bool { !attachment.unsupported && !showsLabel && attachment.uploadPlate != nil }
    }

    private struct SlotFrames {
        var contentFrame: CGRect
        var plateFrame: CGRect?
    }

    private(set) var slots: [Slot] = []
    private var rowId: String?
    private var isMine = false
    private var primaryHex = Theme.neutralHeaderHex
    private var strings: Strings?
    private var actions: CellActions?

    var onSizeChange: (() -> Void)?
    var onFocus: (() -> Void)? {
        didSet { slots.forEach { $0.imageView.onFocus = onFocus; $0.label.onFocus = onFocus } }
    }

    private var slotFrames: [SlotFrames] = []

    // MARK: начальное состояние картинок строки (для ключа кэша высот)

    static func initialImageStates(row: BubbleRow, actions: CellActions) -> [ImageSlotState] {
        row.attachments.map { a in
            guard !a.unsupported else { return .placeholder }
            switch a.kind {
            case .photo: return initialPhoto(a, rowId: row.id, actions: actions).0
            case .video: return initialVideo(a, rowId: row.id, actions: actions).0
            case .file: return .placeholder
            }
        }
    }

    private static func initialPhoto(_ a: AttachmentRow, rowId: String,
                                     actions: CellActions) -> (ImageSlotState, UIImage?) {
        if let image = cachedPhoto(a, rowId: rowId, actions: actions) {
            return (.fitted(Theme.photoFittedSize(image.size)), image)
        }
        // В локальном пузыре с плашкой загрузки (§1.21) фото без превью остаётся фото-плашкой, а не текстовой ссылкой.
        if a.uploadPlate != nil {
            return (.placeholder, nil)
        }
        if actions.imageFailed(rowId, a.index) { return (.failed, nil) }
        if !a.onServer, !(a.localUri.map(actions.localFileExists) ?? false) { return (.failed, nil) }
        return (.placeholder, nil)
    }

    private static func cachedPhoto(_ a: AttachmentRow, rowId: String, actions: CellActions) -> UIImage? {
        if let tile = a.previewTile { return tile }
        if let uri = a.localUri, let local = actions.cachedLocalImage(uri) { return local }
        return actions.cachedImage(rowId, a.index)
    }

    static func coverSources(_ a: AttachmentRow, rowId: String, actions: CellActions) -> [CoverSource] {
        let hasServer = a.hasThumbnail && a.onServer && !actions.thumbnailFailed(rowId, a.index)
        return MediaRules.coverSources(localUri: a.localUri, hasThumbnail: hasServer,
                                       localFileExists: actions.localFileExists)
    }

    private static func initialVideo(_ a: AttachmentRow, rowId: String,
                                     actions: CellActions) -> (ImageSlotState, UIImage?) {
        let size = Theme.videoCoverSize(width: a.width, height: a.height)
        if let tile = a.previewTile { return (.fitted(size), tile) }
        let sources = coverSources(a, rowId: rowId, actions: actions)
        guard !sources.isEmpty, !actions.imageFailed(rowId, a.index) else { return (.failed, nil) }
        for source in sources {
            switch source {
            case .local(let uri):
                if let image = actions.cachedLocalImage(uri) { return (.fitted(size), image) }
            case .server:
                if let image = actions.cachedThumbnail(rowId, a.index) { return (.fitted(size), image) }
            }
        }
        return (.placeholder, nil)
    }

    // MARK: настройка

    func configure(row: BubbleRow, primaryHex: String, strings: Strings, actions: CellActions) {
        let sameContent = rowId == row.id && slots.count == row.attachments.count
            && zip(slots, row.attachments).allSatisfy { Self.sameIdentity($0.attachment, $1) }
        self.primaryHex = primaryHex
        self.strings = strings
        self.actions = actions
        self.isMine = row.isMine

        if sameContent {
            var heightMayChange = false
            for (slot, a) in zip(slots, row.attachments) where slot.attachment != a {
                let oldPlate = slot.attachment.uploadPlate
                let oldServer = slot.attachment.onServer
                slot.attachment = a
                if (oldPlate == nil) != (a.uploadPlate == nil) {
                    heightMayChange = true
                }
                if oldServer != a.onServer, slot.isMedia, slot.state == .failed, slot.task == nil {
                    if slot.isVideo { slot.coverSources = Self.coverSources(a, rowId: row.id, actions: actions) }
                    let (state, image) = slot.isVideo ? Self.initialVideo(a, rowId: row.id, actions: actions)
                        : Self.initialPhoto(a, rowId: row.id, actions: actions)
                    slot.imageView.image = image
                    slot.state = state
                    heightMayChange = true
                }
            }
            for slot in slots {
                if slot.isMedia, slot.state == .placeholder, slot.task == nil,
                   slot.attachment.uploadPlate == nil,
                   actions.imageFailed(row.id, slot.attachment.index) {
                    slot.state = .failed
                    heightMayChange = true
                }
                applyStyle(slot)
                if slot.isMedia, slot.state == .placeholder, slot.task == nil {
                    let canLoad = slot.attachment.localUri != nil || slot.attachment.onServer || !slot.coverSources.isEmpty
                    if canLoad { startLoad(slot) }
                }
            }
            if heightMayChange {
                onSizeChange?()
            }
        } else {
            cancelLoads()
            slots.forEach {
                $0.imageView.removeFromSuperview()
                $0.label.removeFromSuperview()
                $0.uploadPlateView.removeFromSuperview()
            }
            rowId = row.id
            slots = row.attachments.map { a in
                let slot = Slot(attachment: a, state: .placeholder)
                if slot.isPhoto {
                    let (state, image) = Self.initialPhoto(a, rowId: row.id, actions: actions)
                    slot.imageView.image = image
                    slot.state = state
                } else if slot.isVideo {
                    slot.coverSources = Self.coverSources(a, rowId: row.id, actions: actions)
                    let (state, image) = Self.initialVideo(a, rowId: row.id, actions: actions)
                    slot.imageView.image = image
                    slot.state = state
                }
                return slot
            }
            for slot in slots {
                setUp(slot)
                applyStyle(slot)
                if slot.isMedia, slot.state == .placeholder {
                    let canLoad = slot.attachment.localUri != nil || slot.attachment.onServer || !slot.coverSources.isEmpty
                    if canLoad { startLoad(slot) }
                }
            }
        }
        invalidateMeasure()
    }

    /// Те же вложения с точностью до `onServer` и прогресса `uploadPlate` — без пересоздания слота и мигания картинки.
    private static func sameIdentity(_ a: AttachmentRow, _ b: AttachmentRow) -> Bool {
        var copy = b
        copy.onServer = a.onServer
        copy.uploadPlate = a.uploadPlate
        copy.previewTile = a.previewTile
        var lhs = a
        lhs.previewTile = a.previewTile
        return lhs == copy
    }

    func cancelLoads() {
        for slot in slots {
            slot.task?.cancel()
            slot.task = nil
        }
    }

    func legibilityChanged() {
        slots.forEach(applyStyle)
        invalidateMeasure()
    }

    private func setUp(_ slot: Slot) {
        let imageView = slot.imageView
        imageView.contentMode = slot.isVideo ? .scaleAspectFill : .scaleToFill
        imageView.clipsToBounds = true
        if let overlay = slot.videoOverlay {
            overlay.isUserInteractionEnabled = false
            imageView.addSubview(overlay)
        }
        imageView.layer.cornerRadius = Theme.photoRadius
        imageView.isUserInteractionEnabled = true
        imageView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(photoTapped(_:))))
        imageView.onActivate = { [weak self, weak slot] in
            guard let self, let slot else { return }
            self.openMedia(slot)
        }
        imageView.onFocus = onFocus
        addSubview(imageView)

        let label = slot.label
        label.backgroundColor = .clear
        label.isUserInteractionEnabled = true
        label.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(linkTapped(_:))))
        label.onFocus = onFocus
        addSubview(label)

        addSubview(slot.uploadPlateView)
    }

    private var legibility: UILegibilityWeight { BubbleStyle.legibility(traitCollection) }

    /// §1.7, карточка #319 п. 16.2, п. 17: ссылка на файл в чужом пузыре `#1a66d6`, в своём `onPrimary`.
    private var fileLinkColor: UIColor {
        isMine ? Theme.onPrimaryUIColor(hex: primaryHex) : Theme.linkUIColor
    }

    private var bubbleInkColor: UIColor {
        isMine ? Theme.onPrimaryUIColor(hex: primaryHex) : Theme.theirsInkUIColor
    }

    private func applyStyle(_ slot: Slot) {
        guard let strings else { return }
        let a = slot.attachment
        let font = BubbleStyle.font(.link, legibilityWeight: legibility)
        if a.unsupported {
            slot.label.attributedText = nil
            slot.label.text = strings.attachmentUnsupported
            slot.label.font = font
            slot.label.textColor = bubbleInkColor
            slot.label.alpha = CGFloat(Theme.deletedOpacity)
            slot.label.numberOfLines = 0
            slot.label.lineBreakMode = .byWordWrapping
            slot.label.accessibilityTraits = .staticText
            slot.label.onActivate = nil
        } else if a.uploadPlate != nil {
            // §1.21: локальный пузырь до отправки — чип имени файла (без подчёркивания и открытия) + под ним `.up-plate`
            let rawName = a.fileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let baseName = rawName.isEmpty ? strings.attachment : rawName
            let displayTitle: String
            if let dur = MediaRules.formatDuration(ms: a.durationMs) {
                displayTitle = "\(baseName) · \(dur)"
            } else {
                displayTitle = baseName
            }
            slot.label.attributedText = NSAttributedString(string: displayTitle, attributes: [
                .font: font,
                .foregroundColor: bubbleInkColor,
            ])
            slot.label.alpha = 0.9
            slot.label.numberOfLines = 1
            slot.label.lineBreakMode = .byTruncatingMiddle
            slot.label.accessibilityTraits = .staticText
            slot.label.onActivate = nil
        } else {
            let name = a.fileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let color = fileLinkColor
            slot.label.attributedText = NSAttributedString(string: name.isEmpty ? strings.attachment : name, attributes: [
                .font: font,
                .foregroundColor: color,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: color,
            ])
            slot.label.alpha = 1
            slot.label.numberOfLines = 1
            slot.label.lineBreakMode = .byTruncatingMiddle
            slot.label.accessibilityTraits = [.staticText, .button]
            slot.label.onActivate = { [weak self, weak slot] in
                guard let self, let slot else { return }
                self.openFile(slot)
            }
        }
        applyUploadPlate(slot, strings: strings)
        applyPhotoState(slot)
    }

    private func applyUploadPlate(_ slot: Slot, strings: Strings) {
        if let plate = slot.attachment.uploadPlate, !slot.attachment.unsupported {
            slot.uploadPlateView.isHidden = false
            slot.uploadPlateView.configure(
                plate: plate,
                strings: strings,
                onRetry: { [weak self] localId in
                    self?.actions?.retryPending(localId)
                },
                onCancel: { [weak self] localId, itemId in
                    self?.actions?.cancelPendingUpload(localId, itemId)
                }
            )
        } else {
            slot.uploadPlateView.isHidden = true
        }
    }

    private func applyPhotoState(_ slot: Slot) {
        let hasPlate = slot.attachment.uploadPlate != nil
        let mediaVisible = slot.isMedia && slot.state != .failed
        slot.imageView.isHidden = !mediaVisible
        slot.label.isHidden = !slot.showsLabel
        if mediaVisible {
            let placeholder = slot.state == .placeholder
            // §1.7: обложка видео до кадра — `#1f2329`, подложка фото — `#f3f4f8` (`Theme.theirsBgUIColor`).
            let placeholderColor = slot.isVideo ? BubbleStyle.videoCoverBackground : Theme.theirsBgUIColor
            slot.imageView.backgroundColor = placeholder ? placeholderColor : .clear
            if placeholder { slot.imageView.image = nil }
            if slot.isVideo {
                let durationText = hasPlate ? nil : MediaRules.formatDuration(ms: slot.attachment.durationMs)
                slot.videoOverlay?.configure(duration: durationText)
                slot.imageView.isAccessibilityElement = true
                slot.imageView.accessibilityLabel = MediaRules.videoAccessibilityLabel(
                    video: strings?.video ?? "", durationMs: slot.attachment.durationMs,
                    name: slot.attachment.fileName ?? strings?.attachment)
                slot.imageView.accessibilityTraits = hasPlate ? .image : [.image, .button]
            } else {
                slot.imageView.isAccessibilityElement = !placeholder
                slot.imageView.accessibilityLabel = slot.attachment.fileName ?? strings?.attachment
                slot.imageView.accessibilityTraits = .image
            }
        } else {
            slot.imageView.isAccessibilityElement = false
        }
        slot.label.isAccessibilityElement = slot.showsLabel
    }

    /// Элементы доступности колонки по порядку вложений (включая действия плашки `.up-plate`).
    var accessibilityItems: [Any] {
        var result: [Any] = []
        for slot in slots {
            if slot.showsLabel {
                result.append(slot.label)
            } else if slot.imageView.isAccessibilityElement {
                result.append(slot.imageView)
            }
            if !slot.uploadPlateView.isHidden {
                result.append(contentsOf: slot.uploadPlateView.accessibilityItems)
            }
        }
        return result
    }

    // MARK: загрузка (§5 п. 7)

    private func startLoad(_ slot: Slot) {
        guard let actions, let rowId else { return }
        let a = slot.attachment
        let isVideo = slot.isVideo
        let sources = slot.coverSources
        slot.task = Task { @MainActor [weak self, weak slot] in
            var image: UIImage?
            func onServer() -> Bool { slot?.attachment.onServer ?? a.onServer }
            if isVideo {
                for source in sources where image == nil {
                    switch source {
                    case .local(let uri): image = await actions.localImage(uri)
                    case .server: image = await actions.thumbnail(rowId, a.index)
                    }
                }
                if image == nil, !sources.contains(.server), let now = slot?.attachment,
                   Self.coverSources(now, rowId: rowId, actions: actions).contains(.server) {
                    image = await actions.thumbnail(rowId, a.index)
                }
            } else {
                if let uri = a.localUri { image = await actions.localImage(uri) }
                if image == nil, onServer() { image = await actions.image(rowId, a.index) }
            }
            guard !Task.isCancelled, let self, let slot, self.rowId == rowId,
                  self.slots.contains(where: { $0 === slot }) else { return }
            slot.task = nil
            // Если загрузка ещё идёт в локальном пузыре (§1.21) и локального файла не оказалось, оставляем плашку фото.
            if image == nil, slot.attachment.uploadPlate != nil, slot.isPhoto {
                return
            }
            let fitted: (UIImage) -> ImageSlotState = isVideo
                ? { _ in .fitted(Theme.videoCoverSize(width: a.width, height: a.height)) }
                : { .fitted(Theme.photoFittedSize($0.size)) }
            let state: ImageSlotState = image.map(fitted) ?? .failed
            slot.imageView.image = image
            slot.state = state
            self.applyPhotoState(slot)
            self.invalidateMeasure()
            self.onSizeChange?()
            if state == .failed, slot.attachment.onServer { actions.rememberImageFailure(rowId, a.index) }
            actions.imageSettled(rowId, a.index, state)
        }
    }

    // MARK: просмотрщик (§5 п. 8)

    @objc private func photoTapped(_ recognizer: UITapGestureRecognizer) {
        guard let slot = slots.first(where: { $0.imageView === recognizer.view }) else { return }
        openMedia(slot)
    }

    func openMedia(_ slot: Slot) {
        guard slot.attachment.uploadPlate == nil else { return }
        if slot.isVideo {
            guard slot.state != .failed else { return }
            open(slot, isPhoto: false)
            return
        }
        openPhoto(slot)
    }

    @objc private func linkTapped(_ recognizer: UITapGestureRecognizer) {
        guard let slot = slots.first(where: { $0.label === recognizer.view }) else { return }
        openFile(slot)
    }

    func openPhoto(_ slot: Slot) {
        guard slot.attachment.uploadPlate == nil else { return }
        guard slot.isPhoto, case .fitted = slot.state else { return }
        open(slot, isPhoto: true)
    }

    func openFile(_ slot: Slot) {
        guard !slot.attachment.unsupported, slot.attachment.uploadPlate == nil else { return }
        open(slot, isPhoto: slot.attachment.kind == .photo)
    }

    private func open(_ slot: Slot, isPhoto: Bool) {
        guard let actions, let rowId else { return }
        let a = slot.attachment
        let name = PreviewFileName.make(fileName: a.fileName, mime: a.mime, isPhoto: isPhoto)
        let index = a.index
        let session = actions.previewSession
        Task { @MainActor in
            if let uri = a.localUri, let url = CacheUri.resolve(uri) {
                let local = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
                if let local {
                    let item = await Task.detached(priority: .userInitiated) {
                        FilePreviewItem.make(data: local, fileName: name, messageId: rowId,
                                             index: index, session: session)
                    }.value
                    if let item { actions.openPreview(item) }
                    return
                }
            }
            guard let data = await actions.bytes(rowId, index) else { return }
            let item = await Task.detached(priority: .userInitiated) {
                FilePreviewItem.make(data: data, fileName: name, messageId: rowId, index: index, session: session)
            }.value
            if let item { actions.openPreview(item) }
        }
    }

    // MARK: касания зон 44×44 на плашке загрузки

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        for slot in slots where !slot.uploadPlateView.isHidden {
            let local = convert(point, to: slot.uploadPlateView)
            if slot.uploadPlateView.point(inside: local, with: event) {
                return true
            }
        }
        return super.point(inside: point, with: event)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        for slot in slots.reversed() where !slot.uploadPlateView.isHidden {
            let local = convert(point, to: slot.uploadPlateView)
            if let hit = slot.uploadPlateView.hitTest(local, with: event) {
                return hit
            }
        }
        return super.hitTest(point, with: event)
    }

    // MARK: раскладка

    private func invalidateMeasure() {
        setNeedsLayout()
    }

    private var scale: CGFloat {
        traitCollection.displayScale > 0 ? traitCollection.displayScale : UIScreen.main.scale
    }

    func measure(maxWidth: CGFloat) -> CGSize {
        var y: CGFloat = 0
        var maxColumnWidth: CGFloat = 0
        slotFrames = []

        for (i, slot) in slots.enumerated() {
            if i > 0 { y += Theme.attachmentGap }

            if slot.showsLabel {
                let fit = slot.label.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
                var w = fit.width
                if slot.label.numberOfLines == 1, w > maxWidth, let text = slot.label.attributedText {
                    w = Self.middleTruncatedWidth(text, maxWidth: maxWidth)
                }
                let labelSize = CGSize(
                    width: min(BubbleStyle.ceilToPixel(w, scale: scale), maxWidth),
                    height: BubbleStyle.ceilToPixel(fit.height, scale: scale)
                )
                let contentFrame = CGRect(x: 0, y: y, width: labelSize.width, height: labelSize.height)
                var plateFrame: CGRect? = nil
                var slotWidth = labelSize.width
                y += labelSize.height

                if slot.hasDocUploadPlate {
                    y += Self.uploadPlateDocTopGap
                    let plateFit = slot.uploadPlateView.intrinsicMeasure(maxWidth: maxWidth)
                    let pWidth = min(maxWidth, max(labelSize.width, plateFit.width))
                    plateFrame = CGRect(x: 0, y: y, width: pWidth, height: plateFit.height)
                    slotWidth = max(slotWidth, pWidth)
                    y += plateFit.height
                }

                slotFrames.append(SlotFrames(contentFrame: contentFrame, plateFrame: plateFrame))
                maxColumnWidth = max(maxColumnWidth, slotWidth)
            } else {
                let mediaSize: CGSize
                if case .fitted(let fitted) = slot.state {
                    mediaSize = fitted
                } else if slot.isVideo {
                    mediaSize = Theme.videoCoverSize(width: slot.attachment.width, height: slot.attachment.height)
                } else {
                    mediaSize = Theme.photoReservedSize(width: slot.attachment.width, height: slot.attachment.height)
                }
                let contentFrame = CGRect(x: 0, y: y, width: mediaSize.width, height: mediaSize.height)
                var plateFrame: CGRect? = nil
                if slot.hasMediaUploadPlate {
                    let inset = Self.uploadPlateMediaInset
                    let plateW = max(0, mediaSize.width - 2 * inset)
                    let plateFit = slot.uploadPlateView.intrinsicMeasure(maxWidth: plateW)
                    plateFrame = CGRect(
                        x: contentFrame.minX + inset,
                        y: contentFrame.maxY - inset - plateFit.height,
                        width: plateW,
                        height: plateFit.height
                    )
                }
                slotFrames.append(SlotFrames(contentFrame: contentFrame, plateFrame: plateFrame))
                maxColumnWidth = max(maxColumnWidth, mediaSize.width)
                y += mediaSize.height
            }
        }
        return CGSize(width: maxColumnWidth, height: y)
    }

    static func middleTruncatedWidth(_ text: NSAttributedString, maxWidth: CGFloat) -> CGFloat {
        let line = CTLineCreateWithAttributedString(text)
        var tokenAttributes = text.attributes(at: 0, effectiveRange: nil)
        tokenAttributes[.underlineStyle] = nil
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: tokenAttributes))
        guard let truncated = CTLineCreateTruncatedLine(line, Double(maxWidth), .middle, token) else { return maxWidth }
        return min(CGFloat(CTLineGetTypographicBounds(truncated, nil, nil, nil)), maxWidth)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard slotFrames.count == slots.count else { return }
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for (slot, sf) in zip(slots, slotFrames) {
            let f = sf.contentFrame
            let frame = rtl ? CGRect(x: bounds.width - f.maxX, y: f.minY, width: f.width, height: f.height) : f
            if slot.showsLabel {
                slot.label.frame = frame
            } else {
                slot.imageView.frame = frame
            }
            slot.videoOverlay?.frame = slot.imageView.bounds
            if let pf = sf.plateFrame {
                let plateRect = rtl
                    ? CGRect(x: bounds.width - pf.maxX, y: pf.minY, width: pf.width, height: pf.height)
                    : pf
                slot.uploadPlateView.frame = plateRect
            }
        }
    }
}

/// §1.7: круг «плей» `40×40` (`rgba(0,0,0,.55)`) со знаком ▶ `18 pt` белым по центру обложки
/// и длительность **справа** снизу (`inset 6`, `rgba(0,0,0,.6)`, `r6`, `1 / 6`, `12 pt` белый).
final class VideoOverlayView: UIView {

    static let playCircleSize: CGFloat = 40
    static let playGlyphSize: CGFloat = 18

    let playCircle = UIView()
    private let triangle = CAShapeLayer()
    let durationLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = false
        playCircle.backgroundColor = UIColor.black.withAlphaComponent(Theme.mediaScrimAlpha)
        playCircle.layer.cornerRadius = Self.playCircleSize / 2
        triangle.fillColor = UIColor.white.cgColor
        playCircle.layer.addSublayer(triangle)
        addSubview(playCircle)

        durationLabel.font = UIFont.monospacedDigitSystemFont(ofSize: Theme.videoDurationFontSize, weight: .regular)
        durationLabel.textColor = .white
        durationLabel.textAlignment = .center
        durationLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        durationLabel.layer.cornerRadius = Theme.durationRadius
        durationLabel.clipsToBounds = true
        addSubview(durationLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    func configure(duration: String?) {
        durationLabel.text = duration
        durationLabel.isHidden = duration == nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = Self.playCircleSize
        playCircle.frame = CGRect(x: bounds.midX - s / 2, y: bounds.midY - s / 2, width: s, height: s)
        let g = Self.playGlyphSize
        let origin = CGPoint(x: (s - g) / 2 + g * 0.1, y: (s - g) / 2)
        let path = UIBezierPath()
        path.move(to: origin)
        path.addLine(to: CGPoint(x: origin.x + g, y: origin.y + g / 2))
        path.addLine(to: CGPoint(x: origin.x, y: origin.y + g))
        path.close()
        triangle.path = path.cgPath

        guard !durationLabel.isHidden else { return }
        let fit = durationLabel.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        let size = CGSize(width: ceil(fit.width) + 2 * Theme.durationPaddingHorizontal,
                          height: ceil(fit.height) + 2 * Theme.durationPaddingVertical)
        let inset = Theme.videoDurationInset
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        // §1.7: длительность справа снизу (trailing: в LTR справа, в RTL слева).
        let x = rtl ? inset : (bounds.width - inset - size.width)
        durationLabel.frame = CGRect(x: x, y: bounds.height - inset - size.height, width: size.width,
                                     height: size.height)
    }
}

/// §1.21 Плашка загрузки `.up-plate` на файле в локальном пузыре:
/// фон `rgba(0,0,0,.6)`, скругление `6 pt`, внутри `2 / 6`, белый текст `12 pt`, зазор `6 pt`;
/// - `.uploading`: «Загружается {n} %» с многоточием + справа «×» (`16 pt`, касание `44×44`);
/// - `.failed`: «Не отправлено» + кнопка «Повторить» (`12 pt` `.bold`, подчёркнута, касание `44×44`) + «×» (`44×44`).
final class UploadPlateView: UIView {

    static let cornerRadius: CGFloat = 6
    static let verticalPadding: CGFloat = 2
    static let horizontalPadding: CGFloat = 6
    static let itemGap: CGFloat = 6
    static let textFontSize: CGFloat = 12
    static let cancelFontSize: CGFloat = 16
    static let cancelVisualWidth: CGFloat = 16

    let statusLabel: UILabel = {
        let label = UILabel()
        label.font = UIFont.systemFont(ofSize: textFontSize)
        label.textColor = .white
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    let retryButton = HitAreaButton(type: .custom)
    let cancelButton = HitAreaButton(type: .custom)

    private var currentPlate: UploadPlateUiState?
    private var onRetry: ((String) -> Void)?
    private var onCancel: ((String, String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.6)
        layer.cornerRadius = Self.cornerRadius
        clipsToBounds = false

        cancelButton.setTitle("×", for: .normal)
        cancelButton.setTitleColor(.white, for: .normal)
        cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: Self.cancelFontSize)
        cancelButton.onTap = { [weak self] in self?.cancelTapped() }

        retryButton.onTap = { [weak self] in self?.retryTapped() }

        addSubview(statusLabel)
        addSubview(retryButton)
        addSubview(cancelButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    func configure(
        plate: UploadPlateUiState,
        strings: Strings,
        onRetry: @escaping (String) -> Void,
        onCancel: @escaping (String, String) -> Void
    ) {
        currentPlate = plate
        self.onRetry = onRetry
        self.onCancel = onCancel
        cancelButton.accessibilityLabel = strings.uploadCancel

        switch plate {
        case .uploading(_, _, let pct):
            statusLabel.text = String(format: strings.uploadingPercent, pct)
            retryButton.isHidden = true
        case .failed:
            statusLabel.text = strings.notSent
            retryButton.isHidden = false
            let retryAttr = NSAttributedString(
                string: strings.retry,
                attributes: [
                    .font: UIFont.systemFont(ofSize: Self.textFontSize, weight: .bold),
                    .foregroundColor: UIColor.white,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: UIColor.white
                ]
            )
            retryButton.setAttributedTitle(retryAttr, for: .normal)
            retryButton.accessibilityLabel = strings.retry
        }
        setNeedsLayout()
    }

    var accessibilityItems: [Any] {
        var items: [Any] = [statusLabel]
        if !retryButton.isHidden { items.append(retryButton) }
        items.append(cancelButton)
        return items
    }

    func intrinsicMeasure(maxWidth: CGFloat) -> CGSize {
        let statusFit = statusLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        let cancelH = ceil(UIFont.systemFont(ofSize: Self.cancelFontSize).lineHeight)
        var contentW = ceil(statusFit.width) + Self.itemGap + Self.cancelVisualWidth
        var contentH = max(ceil(statusFit.height), min(18, cancelH))

        if !retryButton.isHidden {
            let retryFit = retryButton.titleLabel?.sizeThatFits(
                CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            ) ?? .zero
            contentW += Self.itemGap + ceil(retryFit.width)
            contentH = max(contentH, ceil(retryFit.height))
        }

        let totalW = min(maxWidth, contentW + 2 * Self.horizontalPadding)
        let totalH = contentH + 2 * Self.verticalPadding
        return CGSize(width: max(0, totalW), height: totalH)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let padH = Self.horizontalPadding
        let innerH = max(0, bounds.height - 2 * Self.verticalPadding)
        let cancelW = Self.cancelVisualWidth
        let cancelX = max(padH, bounds.width - padH - cancelW)
        cancelButton.frame = CGRect(x: cancelX, y: Self.verticalPadding, width: cancelW, height: innerH)

        var rightLimit = cancelX - Self.itemGap
        if !retryButton.isHidden {
            let retryFit = retryButton.titleLabel?.sizeThatFits(
                CGSize(width: max(0, rightLimit - padH), height: .greatestFiniteMagnitude)
            ) ?? .zero
            let retryW = min(max(0, rightLimit - padH), ceil(retryFit.width))
            let retryX = max(padH, rightLimit - retryW)
            retryButton.frame = CGRect(x: retryX, y: Self.verticalPadding, width: retryW, height: innerH)
            rightLimit = retryX - Self.itemGap
        }

        let statusW = max(0, rightLimit - padH)
        statusLabel.frame = CGRect(x: padH, y: Self.verticalPadding, width: statusW, height: innerH)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if cancelButton.point(inside: convert(point, to: cancelButton), with: event) { return true }
        if !retryButton.isHidden, retryButton.point(inside: convert(point, to: retryButton), with: event) { return true }
        return super.point(inside: point, with: event)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, alpha > 0.01 else { return nil }
        let cancelPoint = convert(point, to: cancelButton)
        if cancelButton.point(inside: cancelPoint, with: event) {
            return cancelButton
        }
        if !retryButton.isHidden {
            let retryPoint = convert(point, to: retryButton)
            if retryButton.point(inside: retryPoint, with: event) {
                return retryButton
            }
        }
        return super.hitTest(point, with: event)
    }

    @objc private func retryTapped() {
        guard let plate = currentPlate else { return }
        onRetry?(plate.localMessageId)
    }

    @objc private func cancelTapped() {
        guard let plate = currentPlate else { return }
        onCancel?(plate.localMessageId, plate.itemId)
    }
}

/// Кнопка с гарантированной зоной касания не меньше `44×44 pt` вокруг своего визуального `bounds` (§9).
final class HitAreaButton: UIButton {
    var minimumHitSize = CGSize(width: Theme.minHitTarget, height: Theme.minHitTarget)
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(handleTouchUpInside), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    @objc private func handleTouchUpInside() {
        onTap?()
    }

    override func accessibilityActivate() -> Bool {
        guard isEnabled, !isHidden, alpha > 0.01, let onTap else {
            return super.accessibilityActivate()
        }
        onTap()
        return true
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let dx = min(0, (bounds.width - minimumHitSize.width) / 2)
        let dy = min(0, (bounds.height - minimumHitSize.height) / 2)
        return bounds.insetBy(dx: dx, dy: dy).contains(point)
    }
}
