import CoreGraphics

/// §1.7: форма пузыря — скругление `18 pt`, острый угол `5 pt`
/// (у своего правый нижний угол `5 pt`, у чужого левый нижний `5 pt`).
/// В RTL путь не зеркалится: «хвост» своего всегда справа внизу, чужого — слева внизу.
enum BubblePath {

    static let cornerRadius: CGFloat = 18
    static let tailRadius: CGFloat = 5

    static func make(rect: CGRect, isMine: Bool) -> CGPath {
        let maxR = max(0, min(rect.width, rect.height) / 2)
        let r = min(cornerRadius, maxR)
        let tail = min(tailRadius, maxR)
        let bottomLeft = isMine ? r : tail
        let bottomRight = isMine ? tail : r

        let p = CGMutablePath()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
                 startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRight))
        p.addArc(center: CGPoint(x: rect.maxX - bottomRight, y: rect.maxY - bottomRight),
                 radius: bottomRight, startAngle: 0, endAngle: .pi / 2, clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY - bottomLeft),
                 radius: bottomLeft, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r,
                 startAngle: .pi, endAngle: .pi * 3 / 2, clockwise: false)
        p.closeSubpath()
        return p
    }
}
