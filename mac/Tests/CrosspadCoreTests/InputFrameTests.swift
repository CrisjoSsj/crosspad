import Testing
@testable import CrosspadCore

@Suite("Timed input frames for the tablet's input server")
struct InputFrameTests {
    @Test("A mouse frame is type 1, the send time in microseconds (u64 big-endian), then the 5-byte report")
    func mouseFrame() {
        #expect(InputFrame.mouse(sentMicros: 258, report: [0x01, 0x05, 0xFC, 0, 0])
            == [1, 0, 0, 0, 0, 0, 0, 0x01, 0x02, 0x01, 0x05, 0xFC, 0, 0])
    }

    @Test("A config frame is type 2 and the buffer in milliseconds (u16 big-endian)")
    func configFrame() {
        #expect(InputFrame.config(bufferMillis: 8) == [2, 0, 8])
    }

    @Test("A heartbeat frame is type 3 and the send time, so the tablet radio stays awake")
    func heartbeatFrame() {
        #expect(InputFrame.heartbeat(sentMicros: 256) == [3, 0, 0, 0, 0, 0, 0, 0x01, 0x00])
    }

    @Test("Cable connections use a short buffer; Wi-Fi uses the chosen smoothness")
    func bufferByConnection() {
        #expect(InputFrame.bufferMillis(forSerial: "0123456789ab", smoothness: .smooth) == 2)
        #expect(InputFrame.bufferMillis(forSerial: "192.168.1.50:40367", smoothness: .balanced) == 40)
        #expect(InputFrame.bufferMillis(
            forSerial: "adb-0123456789ab-AbCdEf._adb-tls-connect._tcp", smoothness: .responsive) == 10)
    }

    @Test("Smoothness levels trade latency for smoothness, from fastest to smoothest")
    func smoothnessLevels() {
        #expect(WifiSmoothness.allCases.map(\.bufferMillis) == [10, 40, 80])
        #expect(WifiSmoothness.standard == .balanced)
    }
}
