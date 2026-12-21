/// Where the tablet sits relative to the Mac. The return strip is on the opposite edge:
/// a tablet to the right of the Mac is left from the tablet, so the pointer comes back there.
public enum TabletSide: String, CaseIterable, Codable, Sendable {
    case left
    case right

    public static let standard: TabletSide = .right

    /// The tablet edge that faces the Mac, where the pointer is parked and the return strip lives.
    public var returnEdge: TabletSide {
        switch self {
        case .left: .right
        case .right: .left
        }
    }

    /// Tells the helper which tablet edge should own the return strip.
    public var returnStripCommand: HelperCommand {
        switch returnEdge {
        case .left: .returnStripOnLeft
        case .right: .returnStripOnRight
        }
    }
}
