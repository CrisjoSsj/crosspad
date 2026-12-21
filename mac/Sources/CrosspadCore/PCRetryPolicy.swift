import Foundation

/// Growing reconnect waits, capped at 30 seconds. A live link or a network change starts over.
public struct PCRetryPolicy: Sendable {
    public static let maxWait = 30.0

    private var attempt = 0

    public init() {}

    public mutating func nextWait() -> Double {
        let wait = min(Self.maxWait, pow(2.0, Double(attempt)))
        if wait < Self.maxWait {
            attempt += 1
        }
        return wait
    }

    public mutating func reset() {
        attempt = 0
    }
}
