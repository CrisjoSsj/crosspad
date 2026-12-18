import CoreGraphics

/// The right edge of the Mac desktop, where the tablet sits.
/// Display rects use global coordinates with the origin at the top-left, like `CGEvent.location`.
public struct MacEdge: Sendable {
    private let rightmost: CGRect

    public init(displays: [CGRect]) {
        precondition(!displays.isEmpty, "MacEdge needs at least one display")
        let maxX = displays.map(\.maxX).max() ?? 0
        // When several displays share the right edge, the tallest one hosts the crossing.
        rightmost = displays.filter { $0.maxX == maxX }.max { $0.height < $1.height } ?? displays[0]
    }

    /// The height fraction when the pointer is pushed right against the rightmost display's edge.
    public func pushedRightEdge(at location: CGPoint, deltaX: Double) -> Double? {
        guard deltaX > 0,
              location.x >= rightmost.maxX - 1,
              location.y >= rightmost.minY, location.y < rightmost.maxY
        else { return nil }
        return (location.y - rightmost.minY) / rightmost.height
    }

    /// Whether the pointer is close to the crossing edge, to wake the tablet link before it crosses.
    public func isNearRightEdge(_ location: CGPoint, within distance: Double) -> Bool {
        location.x >= rightmost.maxX - distance && location.y >= rightmost.minY && location.y < rightmost.maxY
    }

    /// Where the Mac cursor reappears: just inside the edge so it does not re-trigger at once.
    public func returnPoint(y: Double) -> CGPoint {
        let clamped = min(max(y, 0), 1)
        let pointY = min(rightmost.minY + clamped * rightmost.height, rightmost.maxY - 1)
        return CGPoint(x: rightmost.maxX - 2, y: pointY)
    }
}
