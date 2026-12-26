import SwiftUI

/// A speech bubble with its tail below, pointing out to the left or the right. The tail is outside the shape's frame.
struct Bubble: Shape {
    static let tail: CGFloat = 16
    let pointsLeft: Bool
    /// Smaller on the watch.
    var scale: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        // Drawn from the bubble's bottom edge.
        var tail = Path()
        tail.move(to: CGPoint(x: 34, y: -4))
        tail.addLine(to: CGPoint(x: 28, y: Self.tail - 3))
        tail.addQuadCurve(to: CGPoint(x: 32, y: Self.tail - 1), control: CGPoint(x: 27, y: Self.tail + 2))
        tail.addLine(to: CGPoint(x: 66, y: -4))
        tail.closeSubpath()
        tail = tail.applying(CGAffineTransform(scaleX: pointsLeft ? scale : -scale, y: scale)
            .concatenating(.init(translationX: pointsLeft ? 0 : rect.width, y: rect.height)))
        let body = Path(roundedRect: CGRect(origin: .zero, size: rect.size), cornerRadius: 26 * scale, style: .continuous)
        return body.union(tail).offsetBy(dx: rect.minX, dy: rect.minY)
    }
}
