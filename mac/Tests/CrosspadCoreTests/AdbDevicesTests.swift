import Testing
@testable import CrosspadCore

@Suite("Choosing the tablet among adb devices")
struct AdbDevicesTests {
    @Test("Wireless serials are host:port or an mDNS TLS service name")
    func wireless() {
        #expect(AdbDevices.isWireless("192.168.1.50:40367"))
        #expect(AdbDevices.isWireless("adb-0123456789ab-AbCdEf._adb-tls-connect._tcp"))
        #expect(!AdbDevices.isWireless("0123456789ab"))
    }
}
