/// How the person wants the tablet to connect. Automatic prefers the cable.
public enum TabletLinkMode: String, CaseIterable, Sendable {
    case automatic
    case cableOnly
    case wifiOnly
}

/// One line of `adb devices`, including entries that cannot be used yet.
public struct AdbDevice: Equatable, Sendable {
    public let serial: String
    public let state: String

    public init(serial: String, state: String) {
        self.serial = serial
        self.state = state
    }

    public var isReady: Bool { state == "device" }
}

/// The single link Crosspad should open for the current mode.
public enum TabletLinkChoice: Equatable, Sendable {
    case usbAccessory
    case adb(serial: String)
    case unavailable
}

/// Picks exactly one transport from the menu mode, whether a cable is plugged in, and adb's list.
public enum TabletLinkChooser {
    public static func choose(
        mode: TabletLinkMode, cablePresent: Bool, devices: [AdbDevice], preferredWireless: String?
    ) -> TabletLinkChoice {
        let ready = devices.filter(\.isReady)
        let cableSerials = ready.map(\.serial).filter { !AdbDevices.isWireless($0) }.sorted()
        let wirelessSerials = ready.map(\.serial).filter(AdbDevices.isWireless).sorted()
        switch mode {
        case .wifiOnly:
            return wirelessChoice(wirelessSerials, preferred: preferredWireless)
        case .cableOnly:
            return cableChoice(cablePresent: cablePresent, cableSerials: cableSerials)
        case .automatic:
            let cable = cableChoice(cablePresent: cablePresent, cableSerials: cableSerials)
            if cable != .unavailable { return cable }
            return wirelessChoice(wirelessSerials, preferred: preferredWireless)
        }
    }

    /// Automatic mode may leave Wi-Fi for the cable only while the Mac has the cursor.
    public static func shouldMoveToCable(
        mode: TabletLinkMode, usingWireless: Bool, cablePresent: Bool, macHasCursor: Bool
    ) -> Bool {
        mode == .automatic && usingWireless && cablePresent && macHasCursor
    }

    /// Menu and arrangement text when this mode cannot find a tablet.
    public static func missingStatus(for mode: TabletLinkMode) -> String {
        switch mode {
        case .wifiOnly:
            "Activa la Depuración inalámbrica en la tablet, en la misma red Wi‑Fi"
        case .cableOnly:
            "Conecta la tablet con el cable USB…"
        case .automatic:
            "Conecta la tablet con el cable USB, o activa la Depuración inalámbrica en la misma red Wi‑Fi"
        }
    }

    /// USB accessory first: it scrolls smoothly and needs no developer options. The caller must try it
    /// before running adb, because starting adb's server takes the cable when USB debugging is on.
    private static func cableChoice(cablePresent: Bool, cableSerials: [String]) -> TabletLinkChoice {
        if cablePresent { return .usbAccessory }
        if let serial = cableSerials.first { return .adb(serial: serial) }
        return .unavailable
    }

    private static func wirelessChoice(_ serials: [String], preferred: String?) -> TabletLinkChoice {
        if let preferred, serials.contains(preferred) { return .adb(serial: preferred) }
        if let serial = serials.first { return .adb(serial: serial) }
        return .unavailable
    }
}
