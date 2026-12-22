import Foundation

/// Limits for finding the helper on Wi-Fi. The last known address goes first, then a few
/// announced ones, and the whole search stays inside a short total so silent strangers
/// cannot keep the person's tablet waiting.
public enum TabletWifiSearch {
    public static let lastHostTrustSeconds = 1.5
    public static let candidateSeconds = 2.0
    public static let totalSeconds = 8.0
    public static let announcedCap = 4

    /// Time this candidate may take, never more than the search has left.
    public static func limit(forLastHost: Bool, remaining: TimeInterval) -> TimeInterval {
        let cap = forLastHost ? lastHostTrustSeconds : candidateSeconds
        return min(cap, max(0, remaining))
    }
}
