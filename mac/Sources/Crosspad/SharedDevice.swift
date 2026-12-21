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

    /// Whether this device can take the cursor at this Mac side and height.
    func canTakeCursor(on side: TabletSide, at height: Double) -> Bool
    func takeCursor(on side: TabletSide, at height: Double)
    func receiveMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons)
    func receiveKeyboard(_ report: [UInt8])
    func receiveTouchpad(_ report: [UInt8])
    func receiveText(_ text: String)
    func receiveGesture(_ command: HelperCommand)
    /// Mac is taking the cursor back. `height` is nil when it should stay where it was captured.
    func releaseCursor(at height: Double?)
    func setSharingEnabled(_ enabled: Bool)
    func applyPlacement(_ placement: DevicePlacement)
    /// Control+Option+Escape, or the tap dying: give the cursor back in place.
    func emergencyRelease()
    /// Pointer is close to a crossing edge, so the device can wake its link.
    func pointerNearEdge()
    /// Menu line for this device. Nil leaves the current menu text alone.
    var statusText: String? { get }
}

extension SharedDevice {
    func receiveTouchpad(_ report: [UInt8]) {}
    func receiveText(_ text: String) {}
    func receiveGesture(_ command: HelperCommand) {}
    func pointerNearEdge() {}
    func receivePixelScroll(vertical: Double, horizontal: Double, momentum: Bool) {}
}

/// What a device may ask of the Mac: capture the cursor, give it back, refresh shared UI.
@MainActor
protocol SharedDeviceHost: AnyObject {
    var macHasCursor: Bool { get }
    func deviceWantsCursor(_ device: any SharedDevice, on side: TabletSide, at height: Double) -> Bool
    func deviceGaveCursorBack(_ device: any SharedDevice, at height: Double?)
    func deviceDidChange(_ device: any SharedDevice)
    func showStatus(_ text: String)
    func setSharingIndicator(_ enabled: Bool)
    func setInputMode(typesText: Bool, touchpad: Bool)
    func stopForwarding()
}
