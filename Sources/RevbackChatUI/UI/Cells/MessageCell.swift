import UIKit

/// Всё, что ячейке ленты нужно снаружи. Ячейка не знает ни `ChatModel`, ни
/// координатора — только эти действия; в тестах они подменяются фейком.
struct CellActions {
    /// §1.8: кнопка «Повторить» под пузырём.
    var retry: (String) -> Void
    /// §1.8 / §2: долгое нажатие (`UIContextMenuInteraction`) / действие доступности «Отменить отправку».
    var cancel: (String) -> Void
    /// Синхронный кэш картинок модели: `ChatModel.cachedImage(messageId:index:)`.
    var cachedImage: (String, Int32) -> UIImage?
    /// `ChatModel.cachedLocalImage(uri:)`.
    var cachedLocalImage: (String) -> UIImage?
    /// `ChatModel.image(messageId:index:)`.
    var image: (String, Int32) async -> UIImage?
    /// `ChatModel.localImage(uri:)`.
    var localImage: (String) async -> UIImage?
    /// `ChatModel.bytes(messageId:index:)` — оригинальные байты для просмотрщика.
    var bytes: (String, Int32) async -> Data?
    /// `ChatModel.previewSession` — каталог временных файлов просмотрщика этого экрана.
    var previewSession: String
    /// Открыть системный просмотрщик (`preview` привязки `MessageList`).
    var openPreview: (FilePreviewItem) -> Void
    /// Исход АСИНХРОННОЙ загрузки картинки: id строки, `AttachmentRow.index`, состояние.
    var imageSettled: (String, Int32, ImageSlotState) -> Void
    /// Фокус VoiceOver на элементе пузыря строки.
    var accessibilityFocused: (String) -> Void

    // Поля с умолчаниями — для совместимости существующих вызовов в тестах; координатор передаёт настоящие.
    var imageFailed: (String, Int32) -> Bool = { _, _ in false }
    var rememberImageFailure: (String, Int32) -> Void = { _, _ in }
    var contentHeightChanged: (String) -> Void = { _ in }
    var cachedThumbnail: (String, Int32) -> UIImage? = { _, _ in nil }
    var thumbnail: (String, Int32) async -> UIImage? = { _, _ in nil }
    var thumbnailFailed: (String, Int32) -> Bool = { _, _ in false }
    var localFileExists: (String) -> Bool = CellActions.fileExists

    // §1.10, §1.11, §1.16, §1.21: ссылки, сворачивание, копирование и плашки загрузки в пузыре.
    var openUrl: (URL) -> Void = { url in UIApplication.shared.open(url) }
    var toggleCopy: (String) -> Void = { _ in }
    var copyMessage: (String) -> Void = { _ in }
    var retryPending: (String) -> Void = { _ in }
    var cancelPendingUpload: (String, String) -> Void = { _, _ in }
    var isExpanded: (String) -> Bool = { _ in false }
    var setExpanded: (String, Bool) -> Void = { _, _ in }

    static let fileExists: (String) -> Bool = { uri in
        guard let url = CacheUri.resolve(uri) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}

/// Ячейка сообщения ленты (§1.7, §1.8, §1.16):
/// пузырь + строка под ним на UIKit, прижатые к TRAILING (своё) или LEADING (чужое).
/// Потолок ширины пузыря — `86%` ширины ленты (`(listWidth - leadingInset - trailingInset) * 0.86`).
final class MessageCell: UITableViewCell {

    static let reuseIdentifier = "RevbackMessageCell"
    /// Боковой отступ ленты по §1.4 (`18 pt` с каждой стороны → `36 pt` суммарно).
    static let listHorizontalPadding: CGFloat = Theme.listHorizontalPadding
    /// Половина вертикального зазора между строками ленты (§1.4: зазор `10 pt` → по `5 pt` сверху и снизу ячейки).
    static let verticalInset: CGFloat = Theme.listItemGap / 2

    let bubble = BubbleView()

    private var leadingEqual: NSLayoutConstraint!
    private var trailingEqual: NSLayoutConstraint!
    private var leadingAtLeast: NSLayoutConstraint!
    private var trailingAtMost: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = false
        clipsToBounds = false
        selectionStyle = .none
        isAccessibilityElement = false

        bubble.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bubble)
        let bottom = contentView.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: Self.verticalInset)
        bottom.priority = UILayoutPriority(999)
        leadingEqual = bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
        trailingEqual = contentView.trailingAnchor.constraint(equalTo: bubble.trailingAnchor)
        leadingAtLeast = bubble.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor)
        trailingAtMost = contentView.trailingAnchor.constraint(greaterThanOrEqualTo: bubble.trailingAnchor)
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.verticalInset),
            bottom,
        ])
        accessibilityElements = [bubble]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) не поддерживается") }

    func configure(row: BubbleRow, primaryHex: String, strings: Strings, listWidth: CGFloat, leadingInset: CGFloat,
                   trailingInset: CGFloat, actions: CellActions) {
        // §1.7: потолок ширины пузыря — 86 % ширины ленты за вычетом боковых отступов.
        let maxBubble = max(0, (listWidth - leadingInset - trailingInset) * BubbleStyle.maxWidthFraction)
        bubble.configure(row: row, primaryHex: primaryHex, strings: strings, maxBubbleWidth: maxBubble,
                         actions: actions)

        NSLayoutConstraint.deactivate([leadingEqual, trailingEqual, leadingAtLeast, trailingAtMost])
        leadingEqual.constant = leadingInset
        trailingEqual.constant = trailingInset
        leadingAtLeast.constant = leadingInset
        trailingAtMost.constant = trailingInset
        NSLayoutConstraint.activate(row.isMine ? [trailingEqual, leadingAtLeast] : [leadingEqual, trailingAtMost])
    }

    func configure(row: BubbleRow, primaryHex: String, strings: Strings, listWidth: CGFloat,
                   sideInset: CGFloat = MessageCell.listHorizontalPadding, actions: CellActions) {
        configure(row: row, primaryHex: primaryHex, strings: strings, listWidth: listWidth, leadingInset: sideInset,
                  trailingInset: sideInset, actions: actions)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        bubble.prepareForReuse()
    }

    static func initialImageStates(row: BubbleRow, actions: CellActions) -> [ImageSlotState] {
        AttachmentStackView.initialImageStates(row: row, actions: actions)
    }

    static func settling(_ states: [ImageSlotState], row: BubbleRow, index: Int32,
                         state: ImageSlotState) -> [ImageSlotState] {
        guard let position = row.attachments.firstIndex(where: { $0.index == index }) else { return states }
        var result = states
        if result.count < row.attachments.count {
            result += Array(repeating: .placeholder, count: row.attachments.count - result.count)
        }
        result[position] = state
        return result
    }
}
