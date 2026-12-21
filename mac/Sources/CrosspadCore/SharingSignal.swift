/// Darwin names, state encoding and Control Center kind shared by the Mac app and the
/// controls extension. The extension is sandboxed and has no app group, so these
/// notifications are the only channel between the two processes.
public enum SharingSignal: Sendable {
    public static let stateName = "app.crosspad.mac.sharing"
    public static let turnOnName = "app.crosspad.mac.turnOn"
    public static let turnOffName = "app.crosspad.mac.turnOff"
    public static let controlKind = "app.crosspad.mac.sharing"

    public static func encode(isOn: Bool) -> UInt64 {
        isOn ? 1 : 0
    }

    /// Only 1 means sharing is on. Any other value, including leftovers after a crash, reads as off.
    public static func isOn(state: UInt64) -> Bool {
        state == 1
    }
}
