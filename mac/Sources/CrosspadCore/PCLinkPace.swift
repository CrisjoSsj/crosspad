import Foundation

/// How often the PC link wakes. Same intervals as the tablet helper: slow while the Mac
/// has the cursor, faster while a crossing is waiting or the cursor is away.
public enum PCLinkPace {
    public static func interval(cursorAway: Bool) -> TimeInterval {
        LinkHeartbeat.tickInterval(tabletHasCursor: cursorAway)
    }

    public static func leeway(cursorAway: Bool) -> TimeInterval {
        LinkHeartbeat.tickLeeway(tabletHasCursor: cursorAway)
    }
}
