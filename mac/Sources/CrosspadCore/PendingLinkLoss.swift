/// A link that died after it opened but before the rest of the attempt finished starting.
/// The loss is reported while `connection` is still nil, so it must be remembered until the
/// attempt ends; otherwise the Mac would treat a dead link as connected.
public struct PendingLinkLoss: Equatable, Sendable {
    public private(set) var reason: String?

    public init() {}

    public mutating func record(_ reason: String) {
        if self.reason == nil {
            self.reason = reason
        }
    }

    public mutating func reset() {
        reason = nil
    }
}
