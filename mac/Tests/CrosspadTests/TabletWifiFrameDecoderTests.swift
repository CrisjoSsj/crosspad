import Testing
@testable import CrosspadCore

@Suite("App Wi-Fi frames read by the fake tablet")
struct TabletWifiFrameDecoderTests {
    @Test("A decoder reads frames split across reads")
    func splitAtEveryByte() throws {
        var decoder = TabletWifiFrameDecoder()
        let bytes = TabletWifiFrame.encode(.command(.hello))!
            + TabletWifiFrame.encode(.tabletHasCursor(true))!
        var messages: [TabletWifiMessage] = []
        for byte in bytes {
            messages += try decoder.feed([byte])
        }
        #expect(messages == [.command(.hello), .tabletHasCursor(true)])
    }

    @Test("An unknown type or a wrong length is refused")
    func rejectsUnknownAndWrongLength() {
        var unknown = TabletWifiFrameDecoder()
        #expect(throws: TabletWifiFrameDecoder.DecodeError.unknownType(10)) {
            try unknown.feed([10, 0, 0])
        }
        var shortMouse = TabletWifiFrameDecoder()
        #expect(throws: TabletWifiFrameDecoder.DecodeError.wrongLength(type: 2, length: 5)) {
            try shortMouse.feed([2, 0, 5, 1, 2, 3, 4, 5])
        }
        var longHello = TabletWifiFrameDecoder()
        #expect(throws: TabletWifiFrameDecoder.DecodeError.wrongLength(type: 1, length: 2)) {
            try longHello.feed([1, 0, 2, 0x01, 0x02])
        }
        var identity = TabletWifiFrameDecoder()
        #expect(throws: TabletWifiFrameDecoder.DecodeError.invalidPayload(type: 1)) {
            try identity.feed([1, 0, 1, 0x40])
        }
        var unknownCommand = TabletWifiFrameDecoder()
        #expect(throws: TabletWifiFrameDecoder.DecodeError.invalidPayload(type: 1)) {
            try unknownCommand.feed([1, 0, 1, 0x99])
        }
    }
}
