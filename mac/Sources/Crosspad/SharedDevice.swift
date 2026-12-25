import CoreGraphics
import CrosspadArrange
import CrosspadCore

/// One machine the Mac can share its cursor with. Tablet and PC both fit this.
@MainActor
protocol SharedDevice: AnyObject {
    var id: String { get }
    var placement: DevicePlacement { get }
    var arrangedDevice: ArrangedDevice { get }
    var arrangementRow: ArrangementDevice { get }
    /// Printable keys go as text when this device can type them.
    var typesText: Bool { get }
    /// True when every character, including ¡ and ¿, is sent as text.
    var typesEveryCharacter: Bool { get }
    /// Letters, digits and space stay as keys even when the rest is typed as text.
    var keepsPlainKeys: Bool { get }
    /// Trackpad scrolling goes to a virtual touchpad when this device has one.
    var usesTouchpadScroll: Bool { get }
    /// This device's contribution to the composed menu line.
    var menuStatus: DeviceMenuStatus { get }

    /// Whether this device can take the cursor at this Mac side and height.
    func canTakeCursor(on side: TabletSide, at height: Double) -> Bool
    func takeCursor(on side: TabletSide, at height: Double)
    /// Trackpad and wheel scrolling in Mac points, with macOS signs, for devices that scroll smoothly.
    func receivePixelScroll(vertical: Double, horizontal: Double)
    func receiveMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons)
    func receiveKeyboard(_ report: [UInt8])
    func receiveTouchpad(_ report: [UInt8])
    func receiveText(_ text: String)
    func receiveGesture(_ command: HelperCommand)
    func setSharingEnabled(_ enabled: Bool)
    func applyPlacement(_ placement: DevicePlacement)
    /// Control+Option+Escape, or the tap dying: give the cursor back in place.
    func emergencyRelease()
    /// Pointer is close to a crossing edge, so the device can wake its link.
    func pointerNearEdge()
    func noteSystemWake()
    func shutdown()
    func setCommandRole(_ role: CommandRole)
    func pressKey(_ usage: UInt8, modifiers: MacModifiers) -> [[UInt8]]
    func releaseKey(_ usage: UInt8, modifiers: MacModifiers) -> [[UInt8]]
    func setKeyModifiers(_ modifiers: MacModifiers) -> [[UInt8]]
}

extension SharedDevice {
    var typesEveryCharacter: Bool { false }
    var keepsPlainKeys: Bool { false }
    func receiveTouchpad(_ report: [UInt8]) {}
    func receiveText(_ text: String) {}
    func receiveGesture(_ command: HelperCommand) {}
    func pointerNearEdge() {}
    func noteSystemWake() {}
    func setCommandRole(_ role: CommandRole) {}
    func receivePixelScroll(vertical: Double, horizontal: Double) {}
}

/// What a device may ask of the Mac: capture the cursor, give it back, refresh shared UI.
@MainActor
protocol SharedDeviceHost: AnyObject {
    var macHasCursor: Bool { get }
    func deviceWantsCursor(_ device: any SharedDevice, on side: TabletSide, at height: Double) -> Bool
    func deviceGaveCursorBack(_ device: any SharedDevice, at height: Double?)
    func deviceDidChange(_ device: any SharedDevice)
    func deviceStatusChanged(_ device: any SharedDevice)
    func showStatus(_ text: String)
    /// Input stops going to this device. Another device that has the cursor keeps it.
    func stopForwarding(_ device: any SharedDevice)
    /// Another computer is about to use this Mac, or has just left it: whatever has the cursor gives it back.
    func bringCursorHome()
}
