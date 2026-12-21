import Foundation
import CrosspadCore

enum TabletLinksError: Error, CustomStringConvertible {
    case noTablet

    var description: String {
        "no tablet connected by cable or Wi-Fi"
    }
}

/// The three connections to one tablet over one adb device: the edge strip helper,
/// scrcpy-server (keyboard, text, clipboard) and Crosspad's input server (mouse).
final class TabletLinks: @unchecked Sendable {
    let serial: String
    let edge: EdgeLinkClient
    let scrcpy: ScrcpySession
    let input: InputSession
    /// `ro.product.model`, read once the links are up.
    private(set) var model: String?

    init(adb: Adb, serial: String) {
        let device = adb.device(serial)
        self.serial = serial
        self.adb = device
        edge = EdgeLinkClient(adb: device)
        scrcpy = ScrcpySession(adb: device)
        input = InputSession(adb: device)
    }

    private let adb: Adb

    func readModel() {
        model = (try? adb.run(["shell", "getprop", "ro.product.model"]))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if model?.isEmpty == true { model = nil }
    }

    var isWireless: Bool {
        AdbDevices.isWireless(serial)
    }

    static func devices(adb: Adb) throws -> [AdbDevice] {
        AdbDevices.list(from: try adb.run(["devices"]))
    }

    /// Reconnects only the tablet already used: mDNS TLS first, because wireless debugging
    /// changes its port, then the last host:port if it is not the unencrypted tcpip port.
    static func reconnectKnownWireless(adb: Adb, serial: String?, address: String?) {
        let listing = (try? adb.run(["mdns", "services"])) ?? ""
        if let target = AdbMdns.reconnectAddress(
            services: AdbMdns.services(from: listing), rememberedSerial: serial, rememberedAddress: address) {
            _ = try? adb.run(["connect", target])
            return
        }
        if let address, !address.hasSuffix(":\(AdbMdns.legacyTcpipPort)") {
            _ = try? adb.run(["connect", address])
        }
    }

    /// Cable adb needs no proof. Wireless must prove the key before the other links start.
    func start(smoothness: WifiSmoothness,
               onEvent: @escaping @Sendable (HelperEvent) -> Void,
               onLost: @escaping @Sendable (String) -> Void,
               onClipboard: @escaping @Sendable (String) -> Void) throws {
        try edge.start(onEvent: onEvent, onLost: onLost)
        if isWireless {
            guard let key = TabletKeyStore.load() else { throw EdgeLinkError.noKey }
            try edge.proveIdentity(key: key)
        }
        edge.startReader(onEvent: onEvent, onLost: onLost)
        try scrcpy.start(onClipboard: onClipboard, onLost: onLost)
        try input.start(
            bufferMillis: InputFrame.bufferMillis(forSerial: serial, smoothness: smoothness), onLost: onLost)
        readModel()
    }

    func stop() {
        edge.stop()
        scrcpy.stop()
        input.stop()
    }
}
