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
        mode: TabletLinkMode, cablePresent: Bool, devices: [AdbDevice], preferredWireless: String?,
        hasKey: Bool = false
    ) -> TabletLinkChoice {
        let ready = devices.filter(\.isReady)
        let cableSerials = ready.map(\.serial).filter { !AdbDevices.isWireless($0) }.sorted()
        switch mode {
        case .wifiOnly:
            return wirelessChoice(devices: devices, preferred: preferredWireless, hasKey: hasKey)
        case .cableOnly:
            return cableChoice(cablePresent: cablePresent, cableSerials: cableSerials)
        case .automatic:
            let cable = cableChoice(cablePresent: cablePresent, cableSerials: cableSerials)
            if cable != .unavailable { return cable }
            return wirelessChoice(devices: devices, preferred: preferredWireless, hasKey: hasKey)
        }
    }

    /// Wireless serials the Mac may try, the last one used first. Each must prove the shared key, so a
    /// changed address is no reason to skip one. Port 5555 is never included.
    public static func wirelessCandidates(
        mode: TabletLinkMode, devices: [AdbDevice], preferredWireless: String?, hasKey: Bool
    ) -> [String] {
        guard hasKey, mode != .cableOnly else { return [] }
        let ready = devices.filter(\.isReady).map(\.serial)
            .filter { AdbDevices.isWireless($0) && !isTcpip($0) }
            .sorted()
        return ready.filter { $0 == preferredWireless } + ready.filter { $0 != preferredWireless }
    }

    /// Automatic mode may leave Wi-Fi for the cable only while the Mac has the cursor.
    public static func shouldMoveToCable(
        mode: TabletLinkMode, usingWireless: Bool, cablePresent: Bool, macHasCursor: Bool
    ) -> Bool {
        mode == .automatic && usingWireless && cablePresent && macHasCursor
    }

    /// Menu and arrangement text when this mode cannot find a tablet.
    public static func missingStatus(for mode: TabletLinkMode, hasKey: Bool = true) -> String {
        if !hasKey, mode != .cableOnly {
            return TabletAuth.noKeyStatus
        }
        switch mode {
        case .wifiOnly:
            return "Activa la Depuración inalámbrica en la tablet, en la misma red Wi‑Fi"
        case .cableOnly:
            return "Conecta la tablet con el cable USB…"
        case .automatic:
            return "Conecta la tablet con el cable USB, o activa la Depuración inalámbrica en la misma red Wi‑Fi"
        }
    }

    /// USB accessory first: it scrolls smoothly and needs no developer options. The caller must try it
    /// before running adb, because starting adb's server takes the cable when USB debugging is on.
    private static func cableChoice(cablePresent: Bool, cableSerials: [String]) -> TabletLinkChoice {
        if cablePresent { return .usbAccessory }
        if let serial = cableSerials.first { return .adb(serial: serial) }
        return .unavailable
    }

    private static func wirelessChoice(
        devices: [AdbDevice], preferred: String?, hasKey: Bool
    ) -> TabletLinkChoice {
        wirelessCandidates(mode: .wifiOnly, devices: devices, preferredWireless: preferred, hasKey: hasKey)
            .first.map { .adb(serial: $0) } ?? .unavailable
    }

    /// `adb tcpip` listens on 5555 and is not encrypted.
    public static func isTcpip(_ serial: String) -> Bool {
        serial.hasSuffix(":\(AdbMdns.legacyTcpipPort)")
    }
}
