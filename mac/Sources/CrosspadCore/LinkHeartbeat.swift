import Foundation

public enum LinkHeartbeatAction: Equatable, Sendable {
    case wait
    case sendHello
    case lost
}

/// USB helper liveness: hello every second, lost after three seconds with no bytes back.
/// Callers pass awake time (`systemUptime`), so a sleeping Mac does not look like silence.
public struct LinkHeartbeat: Sendable {
    public static let helloInterval = 1.0
    public static let silenceLimit = 3.0
    /// Idle: one wake a second is enough; the Mac already has the cursor.
    public static let idleTickInterval = 1.0
    /// Lets the idle timer coalesce with other work instead of waking on a hard deadline.
    public static let idleTickLeeway = 0.25
    /// Remote: check often enough that a dead helper is noticed near the 3 second limit.
    public static let remoteTickInterval = 0.25
    public static let remoteTickLeeway = 0.05

    public static func tickInterval(tabletHasCursor: Bool) -> TimeInterval {
        tabletHasCursor ? remoteTickInterval : idleTickInterval
    }

    public static func tickLeeway(tabletHasCursor: Bool) -> TimeInterval {
        tabletHasCursor ? remoteTickLeeway : idleTickLeeway
    }

    private var lastHeard: TimeInterval
    private var lastHello: TimeInterval

    public init(now: TimeInterval) {
        lastHeard = now
        lastHello = now
    }

    /// Any bytes from the helper count as life, including a repeated greeting.
    public mutating func heard(at now: TimeInterval) {
        lastHeard = now
    }

    /// Call when the Mac wakes so a wall-clock jump is not treated as a dead helper.
    public mutating func woke(at now: TimeInterval) {
        lastHeard = now
        lastHello = now
    }

    public mutating func tick(now: TimeInterval) -> LinkHeartbeatAction {
        if now - lastHeard >= Self.silenceLimit {
            return .lost
        }
        if now - lastHello >= Self.helloInterval {
            lastHello = now
            return .sendHello
        }
        return .wait
    }
}
