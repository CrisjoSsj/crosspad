import Testing
@testable import CrosspadCore

@Suite("Choosing the tablet among adb devices")
struct AdbDevicesTests {
    private let header = "List of devices attached\n"

    @Test("With cable and Wi-Fi both connected, the cable wins: it has the lowest latency")
    func prefersCable() {
        let output = header + "192.168.1.50:40367\tdevice\n0123456789ab\tdevice\n"
        #expect(AdbDevices.pick(from: output) == "0123456789ab")
    }

    @Test("Without cable the Wi-Fi connection is used")
    func usesWireless() {
        #expect(AdbDevices.pick(from: header + "192.168.1.50:40367\tdevice\n") == "192.168.1.50:40367")
    }

    @Test("Offline or unauthorized entries are skipped")
    func skipsUnusable() {
        let output = header + "0123456789ab\tunauthorized\n192.168.1.50:44657\toffline\n"
        #expect(AdbDevices.pick(from: output) == nil)
    }

    @Test("No devices means nothing to pick")
    func empty() {
        #expect(AdbDevices.pick(from: header) == nil)
        #expect(AdbDevices.pick(from: "") == nil)
    }

    @Test("Wireless serials are host:port or an mDNS TLS service name")
    func wireless() {
        #expect(AdbDevices.isWireless("192.168.1.50:40367"))
        #expect(AdbDevices.isWireless("adb-0123456789ab-AbCdEf._adb-tls-connect._tcp"))
        #expect(!AdbDevices.isWireless("0123456789ab"))
    }
}
