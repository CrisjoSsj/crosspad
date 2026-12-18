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
        #expect(sync.shouldApply(tabletText: "desde la tablet", macText: "otra cosa", tabletHasControl: true, now: 0))
        sync.didWriteMac(changeCount: 9)
        #expect(sync.textToSend(changeCount: 9, text: "desde la tablet", isConcealed: false) == nil)
    }

    @Test("Tablet text equal to the Mac's, or empty, does not rewrite the Mac clipboard")
    func skipsSameText() {
        let sync = ClipboardSync()
        #expect(!sync.shouldApply(tabletText: "igual", macText: "igual", tabletHasControl: true, now: 0))
        #expect(!sync.shouldApply(tabletText: "", macText: "algo", tabletHasControl: true, now: 0))
    }

    @Test("Tablet text is ignored while the Mac has the cursor, so a tablet app cannot fill the Mac clipboard in the background")
    func ignoresTabletTextWhileMacHasControl() {
        let sync = ClipboardSync()
        #expect(!sync.shouldApply(tabletText: "spam", macText: nil, tabletHasControl: false, now: 100))
    }

    @Test("Tablet text is applied while the tablet has the cursor")
    func appliesWhileTabletHasControl() {
        let sync = ClipboardSync()
        #expect(sync.shouldApply(tabletText: "copiado", macText: nil, tabletHasControl: true, now: 50))
    }

    @Test("A copy made right before returning to the Mac is still applied within 2 seconds, not later")
    func appliesOnlyJustAfterReturn() {
        var sync = ClipboardSync()
        sync.controlReturnedToMac(at: 100)
        #expect(sync.shouldApply(tabletText: "copiado", macText: nil, tabletHasControl: false, now: 102))
        #expect(!sync.shouldApply(tabletText: "copiado", macText: nil, tabletHasControl: false, now: 102.01))
    }

    @Test("A clipboard longer than scrcpy ever sends stops decoding before it is buffered")
    func rejectsOversizedClipboard() {
        var decoder = DeviceMessageDecoder()
        // 262_140 bytes: one more than scrcpy's CLIPBOARD_TEXT_MAX_LENGTH.
        #expect(throws: DeviceMessageDecoder.DecodeError.clipboardTooLong(262_140)) {
            try decoder.feed([0, 0x00, 0x03, 0xFF, 0xFC])
        }
    }

    @Test("A clipboard exactly at scrcpy's limit is accepted")
    func acceptsClipboardAtLimit() throws {
        var decoder = DeviceMessageDecoder()
        let text = String(repeating: "a", count: 262_139)
        #expect(try decoder.feed([0, 0x00, 0x03, 0xFF, 0xFB]).isEmpty)
        let messages = try decoder.feed(Array(text.utf8))
        #expect(messages == [.clipboard(text)])
    }
}
