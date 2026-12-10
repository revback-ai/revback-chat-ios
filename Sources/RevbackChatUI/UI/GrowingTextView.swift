import SwiftUI
import UIKit

/// §1.13 Поле ввода в карточке композера (`.compose textarea`, P-290):
/// - кегль `16 pt` (`@media (pointer: coarse)`), межстрочный `1.45`;
/// - отступы `7` сверху/снизу и `4` слева/справа, высота от `34 pt`, растёт до `6` строк, дальше прокрутка;
/// - текст `#111827` (`Theme.panelInk`), плейсхолдер `#8b8b92` (`Theme.placeholderInk`);
/// - Enter — перенос строки, `cursorAtEndTick` ставит курсор в конец поля (после диктовки §1.17).
struct GrowingTextView: UIViewRepresentable {
    static let defaultFontSize: CGFloat = 16
    static let defaultLineHeightRatio: CGFloat = 1.45
    static let defaultMinHeight: CGFloat = 34
    static let defaultMaxLines: Int = 6
    static let defaultPaddingVertical: CGFloat = 7
    static let defaultPaddingHorizontal: CGFloat = 4

    @Binding var text: String
    @Binding var height: CGFloat
    let placeholder: String
    var fontSize: CGFloat = Self.defaultFontSize
    var minHeight: CGFloat = Self.defaultMinHeight
    var maxLines: Int = Self.defaultMaxLines
    var paddingVertical: CGFloat = Self.defaultPaddingVertical
    var paddingHorizontal: CGFloat = Self.defaultPaddingHorizontal
    var lineHeightRatio: CGFloat = Self.defaultLineHeightRatio
    var tintColor: UIColor = UIColor(Theme.neutralHeader)
    var cursorAtEndTick: Int = 0
    var onFocusChange: (Bool) -> Void = { _ in }

    fileprivate var typingAttributes: [NSAttributedString.Key: Any] {
        let font = UIFont.systemFont(ofSize: fontSize)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = max(0, fontSize * lineHeightRatio - font.lineHeight)
        return [
            .font: font,
            .foregroundColor: Theme.panelInkUIColor,
            .paragraphStyle: style
        ]
    }

    func makeUIView(context: Context) -> ComposerUITextView {
        let view = ComposerUITextView()
        view.delegate = context.coordinator
        view.font = .systemFont(ofSize: fontSize)
        view.textColor = Theme.panelInkUIColor
        view.tintColor = tintColor
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        // Тап по статус-бару принимает прокси перевёрнутой таблицы — поле ввода его не перехватывает.
        view.scrollsToTop = false
        view.textContainerInset = UIEdgeInsets(
            top: paddingVertical,
            left: paddingHorizontal,
            bottom: paddingVertical,
            right: paddingHorizontal
        )
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .default
        view.autocapitalizationType = .sentences
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityLabel = placeholder
        view.typingAttributes = typingAttributes

        if !text.isEmpty {
            view.attributedText = NSAttributedString(string: text, attributes: typingAttributes)
            view.typingAttributes = typingAttributes
        }

        let label = UILabel()
        label.text = placeholder
        label.font = .systemFont(ofSize: fontSize)
        label.textColor = UIColor(Theme.placeholderInk)
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: paddingHorizontal),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -paddingHorizontal),
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: paddingVertical)
        ])
        context.coordinator.placeholderLabel = label
        label.isHidden = !text.isEmpty

        let coordinator = context.coordinator
        view.onWidthChanged = { [weak coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.parent.recalculate(view)
        }
        return view
    }

    func updateUIView(_ uiView: ComposerUITextView, context: Context) {
        context.coordinator.parent = self
        if uiView.tintColor != tintColor {
            uiView.tintColor = tintColor
        }
        let attrs = typingAttributes
        var replacedProgrammatically = false
        if uiView.text != text {
            replacedProgrammatically = true
            if text.isEmpty {
                uiView.text = ""
            } else {
                uiView.attributedText = NSAttributedString(string: text, attributes: attrs)
            }
            uiView.typingAttributes = attrs
        }
        if cursorAtEndTick != context.coordinator.lastCursorAtEndTick {
            context.coordinator.lastCursorAtEndTick = cursorAtEndTick
            let end = (uiView.text as NSString).length
            uiView.selectedRange = NSRange(location: end, length: 0)
        } else if replacedProgrammatically {
            let end = (uiView.text as NSString).length
            uiView.selectedRange = NSRange(location: end, length: 0)
        }
        if uiView.accessibilityLabel != placeholder {
            uiView.accessibilityLabel = placeholder
        }
        if context.coordinator.placeholderLabel?.text != placeholder {
            context.coordinator.placeholderLabel?.text = placeholder
        }
        context.coordinator.placeholderLabel?.isHidden = !text.isEmpty
        recalculate(uiView)
    }

    static func dismantleUIView(_ uiView: ComposerUITextView, coordinator: Coordinator) {
        if coordinator.isEditing {
            coordinator.isEditing = false
            coordinator.parent.onFocusChange(false)
        }
    }

    fileprivate func recalculate(_ view: UITextView) {
        let width = view.bounds.width
        guard width > 0 else { return }
        let font = UIFont.systemFont(ofSize: fontSize)
        let lineSpacing = max(0, fontSize * lineHeightRatio - font.lineHeight)
        let maxTextHeight = font.lineHeight * CGFloat(maxLines) + lineSpacing * CGFloat(max(0, maxLines - 1))
        let maxHeight = ceil(maxTextHeight + 2 * paddingVertical)
        let fitting = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let clamped = min(max(fitting, minHeight), maxHeight)
        let shouldScroll = fitting > maxHeight + 0.5
        if view.isScrollEnabled != shouldScroll {
            view.isScrollEnabled = shouldScroll
        }
        if abs(clamped - height) > 0.5 {
            DispatchQueue.main.async {
                height = clamped
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: GrowingTextView
        weak var placeholderLabel: UILabel?
        var lastCursorAtEndTick: Int
        var isEditing = false

        init(parent: GrowingTextView) {
            self.parent = parent
            self.lastCursorAtEndTick = parent.cursorAtEndTick
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            isEditing = true
            parent.onFocusChange(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            isEditing = false
            parent.onFocusChange(false)
        }

        func textViewDidChange(_ textView: UITextView) {
            if textView.markedTextRange == nil {
                let capped = VoiceConfig.capDraft(textView.text)
                if capped != textView.text {
                    let prevLocation = textView.selectedRange.location
                    let attrs = parent.typingAttributes
                    textView.attributedText = NSAttributedString(string: capped, attributes: attrs)
                    textView.typingAttributes = attrs
                    let maxLen = (capped as NSString).length
                    textView.selectedRange = NSRange(location: min(prevLocation, maxLen), length: 0)
                }
            }
            if textView.text.isEmpty {
                textView.typingAttributes = parent.typingAttributes
            }
            parent.text = textView.text
            placeholderLabel?.isHidden = !textView.text.isEmpty
            parent.recalculate(textView)
        }
    }
}

/// Подкласс `UITextView`, сообщающий о первой раскладке и смене ширины (поворот экрана),
/// чтобы многострочный черновик из `DraftStore` сразу получал правильную высоту без ожидания ввода.
final class ComposerUITextView: UITextView {
    var onWidthChanged: (() -> Void)?
    private var lastWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, abs(bounds.width - lastWidth) > 0.5 {
            lastWidth = bounds.width
            onWidthChanged?()
        }
    }
}
