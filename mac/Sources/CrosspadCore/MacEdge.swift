import CoreGraphics

/// A crossing from one Mac display onto a device, with the height on that display and the side left.
public struct MacEdgeCrossing: Equatable, Sendable {
    public let y: Double
    public let display: CGRect
    public let side: TabletSide

    public init(y: Double, display: CGRect, side: TabletSide) {
        self.y = y
        self.display = display
        self.side = side
    }
}

/// The Mac desktop edges a device can sit against.
/// Display rects use global coordinates with the origin at the top-left, like `CGEvent.location`.
public struct MacEdge: Sendable {
    private let displays: [CGRect]

    public init(displays: [CGRect]) {
        precondition(!displays.isEmpty, "MacEdge needs at least one display")
        self.displays = displays
    }

    /// The height fraction, display and side when the pointer is pushed against a free crossing edge.
    public func pushedEdge(at location: CGPoint, deltaX: Double) -> MacEdgeCrossing? {
        guard let display = hostDisplay(at: location) else { return nil }
        if deltaX > 0, isOnEdge(location, of: display, side: .right), isFreeEdge(of: display, at: location.y, side: .right) {
            return MacEdgeCrossing(y: (location.y - display.minY) / display.height, display: display, side: .right)
        }
        if deltaX < 0, isOnEdge(location, of: display, side: .left), isFreeEdge(of: display, at: location.y, side: .left) {
            return MacEdgeCrossing(y: (location.y - display.minY) / display.height, display: display, side: .left)
        }
        return nil
    }

    /// Whether the pointer is close to a free crossing edge, to wake the tablet link before it crosses.
    public func isNearEdge(_ location: CGPoint, within distance: Double) -> Bool {
        guard let display = hostDisplay(at: location) else { return false }
        if isNearEdge(location, of: display, distance: distance, side: .right),
           isFreeEdge(of: display, at: location.y, side: .right) {
            return true
        }
        if isNearEdge(location, of: display, distance: distance, side: .left),
           isFreeEdge(of: display, at: location.y, side: .left) {
            return true
        }
        return false
    }

    /// Where the Mac cursor reappears: just inside the edge so it does not re-trigger at once.
    /// It returns to the display and side it left; if that display is gone, to the outermost one of that side.
    public func returnPoint(y: Double, from display: CGRect? = nil, side: TabletSide) -> CGPoint {
        let host = display.flatMap { candidate in displays.contains(candidate) ? candidate : nil } ?? outermost(on: side)
        let clamped = min(max(y, 0), 1)
        let pointY = min(host.minY + clamped * host.height, host.maxY - 1)
        switch side {
        case .right:
            return CGPoint(x: host.maxX - 2, y: pointY)
        case .left:
            return CGPoint(x: host.minX + 1, y: pointY)
        }
    }

    /// The display under the pointer. Inclusive max edges keep a pointer clamped to the border.
    private func hostDisplay(at location: CGPoint) -> CGRect? {
        let hosts = displays.filter { display in
            location.x >= display.minX && location.x <= display.maxX
                && location.y >= display.minY && location.y < display.maxY
        }
        // Overlapping displays are rare; the tallest one keeps the previous leftmost-edge behaviour.
        return hosts.max { $0.height < $1.height }
    }

    private func isOnEdge(_ location: CGPoint, of display: CGRect, side: TabletSide) -> Bool {
        switch side {
        case .right:
            location.x >= display.maxX - 1
        case .left:
            location.x < display.minX + 1
        }
    }

    private func isNearEdge(_ location: CGPoint, of display: CGRect, distance: Double, side: TabletSide) -> Bool {
        switch side {
        case .right:
            location.x >= display.maxX - distance
        case .left:
            location.x <= display.minX + distance
        }
    }

    /// Another display continuing past this edge at the same height means the pointer just moves there.
    private func isFreeEdge(of display: CGRect, at y: Double, side: TabletSide) -> Bool {
        let probe: CGPoint
        switch side {
        case .right:
            probe = CGPoint(x: display.maxX, y: y)
        case .left:
            probe = CGPoint(x: display.minX.nextDown, y: y)
        }
        return !displays.contains { other in
            other != display && contains(probe, in: other)
        }
    }

    /// Used when the display the cursor left is gone, and as the default return host.
    private func outermost(on side: TabletSide) -> CGRect {
        switch side {
        case .right:
            let maxX = displays.map(\.maxX).max() ?? 0
            // When several displays share the right edge, the tallest one hosts the fallback return.
            return displays.filter { $0.maxX == maxX }.max { $0.height < $1.height } ?? displays[0]
        case .left:
            let minX = displays.map(\.minX).min() ?? 0
            // When several displays share the left edge, the tallest one hosts the fallback return.
            return displays.filter { $0.minX == minX }.max { $0.height < $1.height } ?? displays[0]
        }
    }

    private func contains(_ point: CGPoint, in display: CGRect) -> Bool {
        point.x >= display.minX && point.x < display.maxX
            && point.y >= display.minY && point.y < display.maxY
    }
}
