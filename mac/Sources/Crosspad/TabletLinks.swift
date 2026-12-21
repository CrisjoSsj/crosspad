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

    /// Blocking: picks the cable if plugged, else Wi-Fi, reconnecting to the last Wi-Fi address
    /// when adb has forgotten it (after a restart of adb or of the Mac).
    static func chooseSerial(adb: Adb, lastWirelessAddress: String?) throws -> String {
        if let serial = AdbDevices.pick(from: try adb.run(["devices"])) {
            return serial
        }
        if let address = lastWirelessAddress {
            _ = try? adb.run(["connect", address])
            if let serial = AdbDevices.pick(from: try adb.run(["devices"])) {
                return serial
            }
        }
        throw TabletLinksError.noTablet
    }

    func stop() {
        edge.stop()
        scrcpy.stop()
        input.stop()
    }
}
