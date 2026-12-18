import Testing
@testable import CrosspadCore

@Suite("Tablet edge event decoder")
struct EdgeEventDecoderTests {
    @Test("Magic then frames decode to events with y as a 0...1 fraction")
    func decodesFrames() throws {
        var decoder = EdgeEventDecoder()
        let events = try decoder.feed(Array("PNT1".utf8) + [1, 0xFF, 0xFF, 2, 0x00, 0x00, 3, 0x80, 0x00])
        #expect(events == [.enter(y: 1.0), .move(y: 0.0), .exit(y: 32768.0 / 65535.0)])
    }

    @Test("Magic and frames split across reads are reassembled")
    func reassemblesPartialReads() throws {
        var decoder = EdgeEventDecoder()
        #expect(try decoder.feed(Array("PN".utf8)).isEmpty)
        #expect(try decoder.feed(Array("T1".utf8) + [1, 0x00]).isEmpty)
        #expect(try decoder.feed([0x00]) == [.enter(y: 0.0)])
    }

    @Test("A peer that does not start with the magic is rejected")
    func rejectsBadMagic() {
        var decoder = EdgeEventDecoder()
        #expect(throws: EdgeEventDecoder.DecodeError.badMagic) {
            try decoder.feed(Array("HTTP".utf8))
        }
    }

    @Test("An unknown frame type is rejected instead of skipped")
    func rejectsUnknownType() {
        var decoder = EdgeEventDecoder()
        #expect(throws: EdgeEventDecoder.DecodeError.unknownType(9)) {
            try decoder.feed(Array("PNT1".utf8) + [9, 0, 0])
        }
    }
}
