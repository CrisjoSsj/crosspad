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

    func stop() {
        edge.stop()
        scrcpy.stop()
        input.stop()
    }
}
