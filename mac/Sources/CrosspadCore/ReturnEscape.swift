/// Second way off the tablet when the return strip is gone: a long push toward the return edge.
public struct ReturnEscape: Sendable {
    /// Parking already moves this far; normal use turns back when the strip answers.
    public static let parkingDistance = 4000

    public let returnEdge: TabletSide
    public let distance: Int
    private var toward = 0

    public init(returnEdge: TabletSide, distance: Int = parkingDistance) {
        self.returnEdge = returnEdge
        self.distance = distance
    }

    /// The larger of 4000 and the other desktop width plus 1000, in MOVE units.
    public static func distance(forDesktopWidth width: UInt16) -> Int {
        max(parkingDistance, Int(width) + 1000)
    }

    public mutating func reset() {
        toward = 0
    }

    /// `dx` is the scaled tablet motion. True once the push exceeds the parking distance.
    public mutating func moved(dx: Int, buttonHeld: Bool) -> Bool {
        if buttonHeld {
            toward = 0
            return false
        }
        guard dx != 0 else { return toward > distance }
        let pushingTowardReturn = switch returnEdge {
        case .left: dx < 0
        case .right: dx > 0
        }
        guard pushingTowardReturn else {
            toward = 0
            return false
        }
        toward += abs(dx)
        return toward > distance
    }
}
