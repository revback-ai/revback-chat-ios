import SwiftUI
import UIKit

/// SVG-пути иконок виджета RevBack (`viewBox 0 0 24 24`, для `twoChecks` — `19×14`).
/// `<rect>` из `ICON_COPY` и `ICON_MIC` переведены в эквивалентные SVG `path` по спеке W3C SVG §9.2.
enum Icons {

    /// `ICON_CHAT` — обводка, stroke-width 1.7, round cap/join, `viewBox 0 0 24 24`.
    static let chat = "M21 11.5a8.38 8.38 0 0 1-.9 3.8 8.5 8.5 0 0 1-7.6 4.7 8.38 8.38 0 0 1-3.8-.9L3 21l1.9-5.7a8.38 8.38 0 0 1-.9-3.8 8.5 8.5 0 0 1 4.7-7.6 8.38 8.38 0 0 1 3.8-.9h.5a8.48 8.48 0 0 1 8 8v.5z"

    /// `ICON_CLOSE` (P-290, §1.1, §1.17) — обводка 1.8, round cap/join, `viewBox 0 0 24 24`.
    static let close = "M7 7l10 10M17 7L7 17"

    /// `2checks` (карточка #319 п. 3, §1.8) — заливка (`fill`), `viewBox 0 0 19 14`.
    static let twoChecks =
        "M4.96833846,10.0490996 L11.5108251,2.571972 C11.7472185,2.30180819 12.1578642,2.27443181 12.428028,2.51082515 C12.6711754,2.72357915 12.717665,3.07747757 12.5522007,3.34307913 L12.4891749,3.428028 L5.48917485,11.428028 C5.2663359,11.6827011 4.89144111,11.7199091 4.62486888,11.5309823 L4.54038059,11.4596194 L1.54038059,8.45961941 C1.2865398,8.20577862 1.2865398,7.79422138 1.54038059,7.54038059 C1.7688373,7.31192388 2.12504434,7.28907821 2.37905111,7.47184358 L2.45961941,7.54038059 L4.96833846,10.0490996 L11.5108251,2.571972 L4.96833846,10.0490996 Z M9.96833846,10.0490996 L16.5108251,2.571972 C16.7472185,2.30180819 17.1578642,2.27443181 17.428028,2.51082515 C17.6711754,2.72357915 17.717665,3.07747757 17.5522007,3.34307913 L17.4891749,3.428028 L10.4891749,11.428028 C10.2663359,11.6827011 9.89144111,11.7199091 9.62486888,11.5309823 L9.54038059,11.4596194 L8.54038059,10.4596194 C8.2865398,10.2057786 8.2865398,9.79422138 8.54038059,9.54038059 C8.7688373,9.31192388 9.12504434,9.28907821 9.37905111,9.47184358 L9.45961941,9.54038059 L9.96833846,10.0490996 L16.5108251,2.571972 L9.96833846,10.0490996 Z"

    /// Плюсик «прикрепить» — обводка 1.7, round cap/join, `viewBox 0 0 24 24`.
    static let attach = "M12 5v14M5 12h14"

    /// Стрелка отправки (карточка #319 п. 7, §1.13) — обводка 2.0, round cap/join, `viewBox 0 0 24 24`.
    static let sendArrow = "M4 12h13M13 6l6 6-6 6"

    /// `ICON_COPY` (`widget.js:366`, §1.16) — `rect x=8 y=8 w=12 h=12 rx=2` как path + хвост карточки, обводка 1.9.
    static let copy =
        "M10 8h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2z"
        + "M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3"

    /// `ICON_MIC` (`widget.js:369`, §1.17) — `rect x=9 y=3 w=6 h=11 rx=3` как path + дуга и ножка, обводка 1.7.
    static let mic =
        "M12 3a3 3 0 0 1 3 3v5a3 3 0 0 1-3 3a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3z"
        + "M5 11a7 7 0 0 0 14 0M12 18v3"

    /// `ICON_CHECK` (`widget.js:370`, §1.17) — галочка «Готово» при записи с микрофона, обводка 2.4.
    static let check = "M5 12.5l4.5 4.5L19 7.5"

    /// Базовая толщина обводки иконок в единицах viewBox (`attach`, `mic`, `chat`).
    static let strokeInViewBox: CGFloat = 1.7
    static let closeStrokeInViewBox: CGFloat = 1.8
    static let copyStrokeInViewBox: CGFloat = 1.9
    static let sendArrowStrokeInViewBox: CGFloat = 2.0
    static let checkStrokeInViewBox: CGFloat = 2.4

    static let defaultViewBox = CGSize(width: 24, height: 24)
    static let twoChecksViewBox = CGSize(width: 19, height: 14)

    /// Рендерит SVG-путь в `UIImage` для UIKit-ячеек (`MessageCell`, `BubbleView`: `twoChecks`, `copy`).
    static func uiImage(
        d: String,
        viewBox: CGSize = defaultViewBox,
        size: CGSize,
        color: UIColor,
        strokeWidthInViewBox: CGFloat?
    ) -> UIImage {
        let path = SvgPath.cgPath(d: d, viewBox: viewBox, size: size)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.addPath(path)
            if let w = strokeWidthInViewBox, viewBox.width > 0 {
                cg.setStrokeColor(color.cgColor)
                cg.setLineWidth(w * size.width / viewBox.width)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.strokePath()
            } else {
                cg.setFillColor(color.cgColor)
                cg.fillPath()
            }
        }
    }
}

/// Рисует путь иконки в заданном `frameSize` и `viewBox`.
/// `strokeWidthInViewBox == nil` — заливка (`twoChecks`); иначе обводка с круглыми концами и стыками,
/// толщина масштабируется вместе с `viewBox.width`.
struct SvgIcon: View {
    let d: String
    let frameSize: CGSize
    let viewBox: CGSize
    let color: Color
    var strokeWidthInViewBox: CGFloat?

    init(
        d: String,
        size: CGFloat,
        color: Color,
        strokeWidthInViewBox: CGFloat? = Icons.strokeInViewBox,
        viewBox: CGSize = Icons.defaultViewBox
    ) {
        self.d = d
        self.frameSize = CGSize(width: size, height: size)
        self.viewBox = viewBox
        self.color = color
        self.strokeWidthInViewBox = strokeWidthInViewBox
    }

    init(
        d: String,
        frameSize: CGSize,
        viewBox: CGSize = Icons.defaultViewBox,
        color: Color,
        strokeWidthInViewBox: CGFloat? = Icons.strokeInViewBox
    ) {
        self.d = d
        self.frameSize = frameSize
        self.viewBox = viewBox
        self.color = color
        self.strokeWidthInViewBox = strokeWidthInViewBox
    }

    var body: some View {
        let path = Path(SvgPath.cgPath(d: d, viewBox: viewBox, size: frameSize))
        Group {
            if let w = strokeWidthInViewBox, viewBox.width > 0 {
                path.stroke(
                    color,
                    style: StrokeStyle(lineWidth: w * frameSize.width / viewBox.width, lineCap: .round, lineJoin: .round)
                )
            } else {
                path.fill(color)
            }
        }
        .frame(width: frameSize.width, height: frameSize.height)
    }
}
