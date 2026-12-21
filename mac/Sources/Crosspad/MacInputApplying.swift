import CrosspadCore

/// What the PC needs while it is the main computer and its input lands on this Mac.
/// `MacInputInjector` will implement it. This type does not inject anything itself.
@MainActor
protocol MacInputApplying: AnyObject {
    func placeCursor(edge: PCEdge, height: Double)
    func move(dx: Int16, dy: Int16)
    func setButtons(_ mask: UInt8)
    func scroll(vertical: Int16, horizontal: Int16)
    func applyKeys(_ report: [UInt8])
    func releaseEverything()
    /// The injector calls this when the Mac cursor is pushed out through the edge that faces the PC.
    var onPushedOut: ((Double, Bool) -> Void)? { get set }
}

/// Used until `MacInputInjector` exists, so a paired PC still compiles without moving the cursor.
@MainActor
final class IdleMacInput: MacInputApplying {
    func placeCursor(edge: PCEdge, height: Double) {}
    func move(dx: Int16, dy: Int16) {}
    func setButtons(_ mask: UInt8) {}
    func scroll(vertical: Int16, horizontal: Int16) {}
    func applyKeys(_ report: [UInt8]) {}
    func releaseEverything() {}
    var onPushedOut: ((Double, Bool) -> Void)?
}
