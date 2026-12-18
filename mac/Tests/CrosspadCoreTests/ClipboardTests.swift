import Testing
@testable import CrosspadCore

@Suite("Shared clipboard")
struct ClipboardTests {
    @Test("Set clipboard is type 9, an 8-byte sequence, the paste flag, then the text")
    func setClipboardMessage() {
        #expect(ScrcpyControl.setClipboard("hi", paste: false)
            == [9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0x68, 0x69])
    }

    @Test("A clipboard message from the tablet decodes to its text")
    func decodesClipboard() throws {
        var decoder = DeviceMessageDecoder()
        #expect(try decoder.feed([0, 0, 0, 0, 3, 0x61, 0x62, 0x63]) == [.clipboard("abc")])
    }

    @Test("Messages split across reads are reassembled")
    func reassembles() throws {
        var decoder = DeviceMessageDecoder()
        #expect(try decoder.feed([0, 0, 0]).isEmpty)
        #expect(try decoder.feed([0, 2, 0xC3]).isEmpty)
        #expect(try decoder.feed([0xB1]) == [.clipboard("ñ")])
    }

    @Test("Keyboard LED output and clipboard acks are decoded and kept apart")
    func otherMessages() throws {
        var decoder = DeviceMessageDecoder()
        let bytes: [UInt8] = [2, 0, 2, 0, 1, 0x02] + [1, 0, 0, 0, 0, 0, 0, 0, 7] + [0, 0, 0, 0, 1, 0x7A]
        #expect(try decoder.feed(bytes) == [.uhidOutput(id: 2, data: [0x02]), .ackClipboard(7), .clipboard("z")])
    }

    @Test("An unknown message type stops decoding instead of desynchronizing")
    func unknownType() {
        var decoder = DeviceMessageDecoder()
        #expect(throws: DeviceMessageDecoder.DecodeError.unknownType(9)) {
            try decoder.feed([9, 0, 0])
        }
    }

    @Test("Mac text is sent once per copy, never twice for the same copy")
    func sendsEachCopyOnce() {
        var sync = ClipboardSync()
        #expect(sync.textToSend(changeCount: 5, text: "hola", isConcealed: false) == "hola")
        #expect(sync.textToSend(changeCount: 5, text: "hola", isConcealed: false) == nil)
        #expect(sync.textToSend(changeCount: 6, text: "chao", isConcealed: false) == "chao")
    }

    @Test("Passwords marked concealed by a password manager are never sent")
    func skipsConcealed() {
        var sync = ClipboardSync()
        #expect(sync.textToSend(changeCount: 1, text: "s3cret", isConcealed: true) == nil)
    }

    @Test("Empty clipboards and non-text copies are not sent")
    func skipsEmpty() {
        var sync = ClipboardSync()
        #expect(sync.textToSend(changeCount: 1, text: nil, isConcealed: false) == nil)
        #expect(sync.textToSend(changeCount: 2, text: "", isConcealed: false) == nil)
    }

    @Test("Text that came from the tablet is not sent back on the next crossing")
    func noEchoToTablet() {
        var sync = ClipboardSync()
        #expect(sync.shouldApply(tabletText: "desde la tablet", macText: "otra cosa"))
        sync.didWriteMac(changeCount: 9)
        #expect(sync.textToSend(changeCount: 9, text: "desde la tablet", isConcealed: false) == nil)
    }

    @Test("Tablet text equal to the Mac's, or empty, does not rewrite the Mac clipboard")
    func skipsSameText() {
        let sync = ClipboardSync()
        #expect(!sync.shouldApply(tabletText: "igual", macText: "igual"))
        #expect(!sync.shouldApply(tabletText: "", macText: "algo"))
    }
}
