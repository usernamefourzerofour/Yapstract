import SwiftUI

/// A speech bubble with its tail below, pointing out to the left or the right. The tail is outside the shape's frame.
struct Bubble: Shape {
    static let tail: CGFloat = 16
    let pointsLeft: Bool
    /// Smaller on the watch.
    var scale: CGFloat = 1

    // Boolean path operations are expensive. Rows with equal sizes share the
    // same outline. NSCache is thread-safe and each entry is immutable.
    private final class Outline {
        let path: Path
        init(_ path: Path) { self.path = path }
    }
    private final class Cache: @unchecked Sendable {
        let shapes = NSCache<NSString, Outline>()
        init() { shapes.countLimit = 96 }
    }
    private static let cache = Cache()

    func path(in rect: CGRect) -> Path {
        let key = "\(rect.width):\(rect.height):\(pointsLeft):\(scale)" as NSString
        if let outline = Self.cache.shapes.object(forKey: key) {
            return outline.path.offsetBy(dx: rect.minX, dy: rect.minY)
        }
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
        let outline = Outline(body.union(tail))
        Self.cache.shapes.setObject(outline, forKey: key)
        return outline.path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}
