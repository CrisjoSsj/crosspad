import Testing
@testable import CrosspadCore

@Suite("adb output parsing")
struct AdbOutputTests {
    @Test("The forwarded port is read from adb's output")
    func plainPort() {
        #expect(AdbOutput.forwardedPort(in: "54321\n") == 54321)
    }

    @Test("adb's own start-up messages before the port are skipped")
    func daemonStartMessages() {
        let output = "* daemon not running; starting now at tcp:5037\n* daemon started successfully\n54321\n"
        #expect(AdbOutput.forwardedPort(in: output) == 54321)
    }

    @Test("Output without a port is rejected")
    func noPort() {
        #expect(AdbOutput.forwardedPort(in: "error: no devices/emulators found\n") == nil)
        #expect(AdbOutput.forwardedPort(in: "") == nil)
    }
}
