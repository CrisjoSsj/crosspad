import CrosspadCore

/// One way of talking to the tablet. USB accessory (AOA) is the default and needs no developer
/// options. Wi-Fi uses the helper app when it is on the same network; adb remains for a cable
/// that AOA could not open, and for a wireless debugging session that is already up.
protocol TabletConnection: AnyObject, Sendable {
    /// Shown in the log and the menu, e.g. "cable USB".
    var summary: String { get }
    /// USB product name, or the adb model. Nil when the link did not report one.
    var deviceName: String? { get }
    /// True for Wi-Fi, whether through the helper app or through adb.
    var isWireless: Bool { get }
    /// Whether printable keys can be typed as the Mac layout's characters (scrcpy text injection).
    var typesText: Bool { get }
    /// True when every character, including ¡ and ¿, is sent as text. scrcpy still needs Spanish keys for those two.
    var typesEveryCharacter: Bool { get }
    /// Whether trackpad scrolling can go to a virtual touchpad (smooth, with Android's inertia).
    var supportsTouchpad: Bool { get }

    func sendMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons)
    func parkPointer(at returnEdge: TabletSide)
    func sendKeyboard(_ report: [UInt8])
    func sendTouchpad(_ report: [UInt8])
    func sendText(_ text: String)
    func sendClipboard(_ text: String)
    func send(_ command: HelperCommand)
    func keepAwake(forSeconds seconds: Double)
    func keepAwakeUntilReleased()
    func allowSleep(afterSeconds seconds: Double)
    func setSmoothness(_ smoothness: WifiSmoothness)
    /// Sleep must not look like a silent helper; USB heartbeats reset their clock here.
    func noteSystemWake()
    /// USB ticks faster only while the tablet has the cursor, so idle cost stays low.
    func setTabletHasCursor(_ tabletHasCursor: Bool)
    func stop()
}

/// Defaults for features a connection does not have (USB has no Wi-Fi radio to keep awake).
extension TabletConnection {
    var deviceName: String? { nil }
    var isWireless: Bool { false }
    var typesText: Bool { false }
    var typesEveryCharacter: Bool { false }
    var supportsTouchpad: Bool { false }
    func sendTouchpad(_ report: [UInt8]) {}
    func sendText(_ text: String) {}
    func sendClipboard(_ text: String) {}
    func keepAwake(forSeconds seconds: Double) {}
    func keepAwakeUntilReleased() {}
    func allowSleep(afterSeconds seconds: Double) {}
    func setSmoothness(_ smoothness: WifiSmoothness) {}
    func noteSystemWake() {}
    func setTabletHasCursor(_ tabletHasCursor: Bool) {}
}

extension TabletLinks: TabletConnection {
    var summary: String { isWireless ? "Wi‑Fi (adb)" : "cable (adb)" }
    var deviceName: String? { model }
    var typesText: Bool { true }

    func sendMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        input.sendMouse(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
    }

    func parkPointer(at returnEdge: TabletSide) { input.parkPointer(at: returnEdge) }
    func sendKeyboard(_ report: [UInt8]) { scrcpy.sendKeyboard(report) }
    func sendText(_ text: String) { scrcpy.sendText(text) }
    func sendClipboard(_ text: String) { scrcpy.sendClipboard(text) }
    func send(_ command: HelperCommand) { edge.send(command) }
    func keepAwake(forSeconds seconds: Double) { input.keepAwake(forSeconds: seconds) }
    func keepAwakeUntilReleased() { input.keepAwakeUntilReleased() }
    func allowSleep(afterSeconds seconds: Double) { input.allowSleep(afterSeconds: seconds) }

    func setSmoothness(_ smoothness: WifiSmoothness) {
        input.setBuffer(millis: InputFrame.bufferMillis(forSerial: serial, smoothness: smoothness))
    }
}
