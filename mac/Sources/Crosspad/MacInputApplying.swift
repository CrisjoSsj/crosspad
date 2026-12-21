import CrosspadCore

/// What a computer that controls this Mac needs from it. `MacInputInjector` is the real one.
@MainActor
protocol MacInputApplying: AnyObject {
    func placeCursor(edge: PCEdge, height: Double)
    func applyMove(dx: Int, dy: Int)
    func applyButtons(_ buttons: MouseButtons)
    func applyScroll(vertical: Int, horizontal: Int)
    func applyKeys(_ report: [UInt8])
    /// Lifts every button and key. Safe to call twice.
    func releaseAll()
    /// The cursor was pushed out, with no button held, through the edge that faces that computer.
    var onPushedOut: ((Double) -> Void)? { get set }
}
