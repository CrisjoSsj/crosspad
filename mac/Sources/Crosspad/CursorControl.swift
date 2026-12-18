import CoreGraphics
import Darwin
import Foundation

/// Freezes and hides the Mac cursor while the tablet has it, and puts it back afterwards.
@MainActor
final class CursorControl {
    private var hidden = false
    /// Source for the event that places the cursor on return. CGWarpMouseCursorPosition makes macOS
    /// ignore the real mouse for about 0.25 s, which felt like the cursor catching on the edge.
    private let placementSource: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.localEventsSuppressionInterval = 0
        return source
    }()

    init() {
        // macOS ignores CGDisplayHideCursor from a background app unless its window-server
        // connection sets this property; Deskflow does the same (OSXComputer.mm).
        if !Self.allowCursorChangesInBackground() {
            Log.app.error("SetsCursorInBackground unavailable: the Mac cursor stays visible on the tablet side")
        }
    }

    func capture() {
        CGAssociateMouseAndMouseCursorPosition(0)
        if !hidden {
            let result = CGDisplayHideCursor(CGMainDisplayID())
            hidden = result == .success
            if !hidden {
                Log.app.error("CGDisplayHideCursor failed: \(result.rawValue)")
            }
        }
    }

    /// Shows the cursor at `point`, or where it was frozen when `point` is nil.
    func release(at point: CGPoint?) {
        CGAssociateMouseAndMouseCursorPosition(1)
        if let point {
            place(at: point)
        }
        if hidden {
            CGDisplayShowCursor(CGMainDisplayID())
            hidden = false
        }
    }

    /// Moves the cursor with a posted mouse-moved event, which has no input suppression.
    private func place(at point: CGPoint) {
        guard let event = CGEvent(
            mouseEventSource: placementSource, mouseType: .mouseMoved,
            mouseCursorPosition: point, mouseButton: .left)
        else {
            CGWarpMouseCursorPosition(point)
            CGAssociateMouseAndMouseCursorPosition(1)
            return
        }
        event.post(tap: .cghidEventTap)
    }

    private typealias DefaultConnection = @convention(c) () -> Int32
    private typealias SetConnectionProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    /// Private SkyLight calls, looked up at run time so a future macOS without them only loses hiding.
    private static func allowCursorChangesInBackground() -> Bool {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connectionSymbol = dlsym(defaultHandle, "_CGSDefaultConnection"),
              let setPropertySymbol = dlsym(defaultHandle, "CGSSetConnectionProperty")
        else { return false }
        let defaultConnection = unsafeBitCast(connectionSymbol, to: DefaultConnection.self)
        let setProperty = unsafeBitCast(setPropertySymbol, to: SetConnectionProperty.self)
        let connection = defaultConnection()
        return setProperty(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
    }
}
