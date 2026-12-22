/// Which app to show on the tablet after a three-finger swipe.
public enum AppSwitchDirection: Equatable, Sendable {
    /// Fingers to the left: like moving to the space on the right on the Mac.
    case next
    /// Fingers to the right: back to the app used before.
    case previous
}

/// Reads macOS "DockSwipe" gesture events (CG event type 30, HID type 23), the ones the Mac uses
/// to switch spaces with three fingers. Their fields are private; the values were measured on
/// a MacBook Air trackpad: field 123 is the axis (1 horizontal, 2 vertical), 132 the phase
/// (1 began, 2 changed, 4 ended, 8 cancelled) and 124 the progress, positive with fingers to the left or down.
public enum AppSwitchSwipe {
    public static let cgEventType: UInt32 = 30
    public static let hidTypeField: UInt32 = 110
    public static let motionField: UInt32 = 123
    public static let progressField: UInt32 = 124
    public static let phaseField: UInt32 = 132
    public static let dockSwipeHIDType: Int64 = 23

    private static let horizontal: Int64 = 1
    private static let vertical: Int64 = 2
    private static let ended: Int64 = 4
    /// Measured swipes ended between 0.3 and 0.8; below this it is a resting touch, not a swipe.
    private static let minimumProgress = 0.15

    public static func direction(motion: Int64, phase: Int64, progress: Double) -> AppSwitchDirection? {
        guard motion == horizontal, phase == ended, abs(progress) >= minimumProgress else { return nil }
        return progress > 0 ? .next : .previous
    }

    /// What the tablet should do for a finished swipe. Fingers up show all apps, and hide them again
    /// when they are already there; fingers down go to the home screen.
    public static func gesture(motion: Int64, phase: Int64, progress: Double) -> HelperCommand? {
        if motion == vertical {
            guard phase == ended, abs(progress) >= minimumProgress else { return nil }
            return progress < 0 ? .toggleRecents : .home
        }
        return direction(motion: motion, phase: phase, progress: progress).map(HelperCommand.switchApp)
    }
}

/// One-byte commands the Mac sends to the tablet helper over the edge link.
public enum HelperCommand: Equatable, Sendable {
    /// Asks the helper to send its "PNT1" greeting again, e.g. when the Mac app restarts while the
    /// USB accessory link stays open.
    case hello
    /// Tells the helper the Mac is closing the USB data link; the accessory itself stays open.
    case goodbye
    case switchApp(AppSwitchDirection)
    /// Show or hide all apps (Android recents).
    case toggleRecents
    /// Go to the tablet's home screen.
    case home
    /// Put the return strip on the tablet's left edge (tablet sits to the right of the Mac).
    case returnStripOnLeft
    /// Put the return strip on the tablet's right edge (tablet sits to the left of the Mac).
    case returnStripOnRight

    public var byte: UInt8 {
        switch self {
        case .hello: 0x01
        case .goodbye: 0x02
        case .switchApp(.next): 0x21
        case .switchApp(.previous): 0x22
        case .toggleRecents: 0x23
        case .home: 0x24
        case .returnStripOnLeft: 0x31
        case .returnStripOnRight: 0x32
        }
    }

    public init?(byte: UInt8) {
        switch byte {
        case 0x01: self = .hello
        case 0x02: self = .goodbye
        case 0x21: self = .switchApp(.next)
        case 0x22: self = .switchApp(.previous)
        case 0x23: self = .toggleRecents
        case 0x24: self = .home
        case 0x31: self = .returnStripOnLeft
        case 0x32: self = .returnStripOnRight
        default: return nil
        }
    }
}
