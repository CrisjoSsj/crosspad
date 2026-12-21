import Testing
@testable import CrosspadCore

@Suite("Tablet edge event decoder")
struct EdgeEventDecoderTests {
    @Test("Magic then frames decode to events with y as a 0...1 fraction")
    func decodesFrames() throws {
        var decoder = EdgeEventDecoder()
        let events = try decoder.feed(Array("PNT1".utf8) + [1, 0xFF, 0xFF, 2, 0x00, 0x00, 3, 0x80, 0x00])
        #expect(events == [
            .edge(.enter(y: 1.0)),
            .edge(.move(y: 0.0)),
            .edge(.exit(y: 32768.0 / 65535.0)),
        ])
    }

    @Test("Magic and frames split across reads are reassembled")
    func reassemblesPartialReads() throws {
        var decoder = EdgeEventDecoder()
        #expect(try decoder.feed(Array("PN".utf8)).isEmpty)
        #expect(try decoder.feed(Array("T1".utf8) + [1, 0x00]).isEmpty)
        #expect(try decoder.feed([0x00]) == [.edge(.enter(y: 0.0))])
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

    @Test("The greeting is magic followed by an availability frame")
    func decodesGreetingAvailability() throws {
        var decoder = EdgeEventDecoder()
        #expect(try decoder.feed(Array("PNT1".utf8) + [4, 0, 1]) == [.availability(.accepting)])
        #expect(try decoder.feed([4, 0, 0]) == [.availability(.switchedOff)])
        #expect(try decoder.feed([4, 0, 2]) == [.availability(.serviceMissing)])
    }

    @Test("An availability value other than 0, 1 or 2 is a decode error")
    func rejectsBadAvailability() {
        var decoder = EdgeEventDecoder()
        #expect(throws: EdgeEventDecoder.DecodeError.badAvailability(3)) {
            try decoder.feed(Array("PNT1".utf8) + [4, 0, 3])
        }
    }

    @Test("A repeated greeting at a frame boundary is accepted")
    func acceptsRepeatedGreeting() throws {
        var decoder = EdgeEventDecoder()
        let first = Array("PNT1".utf8) + [4, 0, 1, 1, 0x00, 0x00]
        let second = Array("PNT1".utf8) + [4, 0, 0, 3, 0x80, 0x00]
        #expect(try decoder.feed(first) == [.availability(.accepting), .edge(.enter(y: 0.0))])
        #expect(try decoder.feed(second) == [.availability(.switchedOff), .edge(.exit(y: 32768.0 / 65535.0))])
    }

    @Test("A greeting split at every byte still decodes")
    func greetingSplitAtEveryByte() throws {
        var decoder = EdgeEventDecoder()
        let bytes = Array("PNT1".utf8) + [4, 0, 1] + Array("PNT1".utf8) + [4, 0, 0]
        var events: [HelperEvent] = []
        for byte in bytes {
            events += try decoder.feed([byte])
        }
        #expect(events == [.availability(.accepting), .availability(.switchedOff)])
    }

    @Test("A repeated magic that is not PNT1 is rejected")
    func rejectsBadRepeatedMagic() {
        var decoder = EdgeEventDecoder()
        #expect(throws: EdgeEventDecoder.DecodeError.badMagic) {
            try decoder.feed(Array("PNT1".utf8) + [4, 0, 1] + Array("PNTX".utf8))
        }
    }
}
