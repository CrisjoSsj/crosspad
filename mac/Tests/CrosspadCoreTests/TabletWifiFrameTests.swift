import Testing
@testable import CrosspadCore

@Suite("App Wi-Fi frames from the Mac")
struct TabletWifiFrameTests {
    @Test("Each of the nine frames encodes type, big-endian length and payload")
    func encodesNineFrames() {
        #expect(TabletWifiFrame.encode(.command(.hello)) == [1, 0, 1, 0x01])
        #expect(TabletWifiFrame.encode(.mouse(sentMicros: 1, report: [1, 2, 3, 4, 5]))
            == [2, 0, 13, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 3, 4, 5])
        #expect(TabletWifiFrame.encode(.keyboard([0, 0, 4, 0, 0, 0, 0, 0]))
            == [3, 0, 8, 0, 0, 4, 0, 0, 0, 0, 0])
        #expect(TabletWifiFrame.encode(.touchpad([UInt8](repeating: 7, count: 17)))
            == [4, 0, 17] + [UInt8](repeating: 7, count: 17))
        #expect(TabletWifiFrame.encode(.text("Hi")) == [5, 0, 2, 0x48, 0x69])
        #expect(TabletWifiFrame.encode(.clipboard("Hi")) == [6, 0, 2, 0x48, 0x69])
        #expect(TabletWifiFrame.encode(.radioHeartbeat(sentMicros: 2))
            == [7, 0, 8, 0, 0, 0, 0, 0, 0, 0, 2])
        #expect(TabletWifiFrame.encode(.tabletHasCursor(true)) == [8, 0, 1, 1])
        #expect(TabletWifiFrame.encode(.tabletHasCursor(false)) == [8, 0, 1, 0])
        #expect(TabletWifiFrame.encode(.smoothness(40)) == [9, 0, 2, 0, 40])
    }

    @Test("USB identity commands are not encoded on this link")
    func refusesIdentityCommands() {
        #expect(TabletWifiFrame.encode(.rawCommand(0x40)) == nil)
        #expect(TabletWifiFrame.encode(.rawCommand(0x41)) == nil)
        #expect(TabletWifiFrame.encode(.rawCommand(0x01)) == [1, 0, 1, 0x01])
    }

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
    }

    @Test("Typed text longer than 65,535 UTF-8 bytes is split between characters")
    func splitsTypedTextBetweenCharacters() {
        let ascii = String(repeating: "a", count: 65_535)
        #expect(TabletWifiText.typedChunks(ascii) == [ascii])
        #expect(TabletWifiText.typedChunks(ascii + "b") == [ascii, "b"])
        let emoji = String(repeating: "a", count: 65_534) + "😀"
        let chunks = TabletWifiText.typedChunks(emoji)
        #expect(chunks.count == 2)
        #expect(chunks[0] == String(repeating: "a", count: 65_534))
        #expect(chunks[1] == "😀")
        #expect(chunks.joined() == emoji)
        #expect(chunks.allSatisfy { $0.utf8.count <= 65_535 })
    }

    @Test("Clipboard text longer than 65,535 UTF-8 bytes is not sent")
    func dropsLongClipboard() {
        let fits = String(repeating: "a", count: 65_535)
        #expect(TabletWifiText.clipboard(fits) == fits)
        #expect(TabletWifiText.clipboard(fits + "b") == nil)
        #expect(TabletWifiText.clipboard(String(repeating: "😀", count: 16_384)) == nil)
    }
}

@Suite("App Wi-Fi send queue")
struct TabletWifiSendQueueTests {
    @Test("Waiting pointer motion joins so a stalled network does not replay old deltas")
    func joinsMotion() {
        var queue = TabletWifiSendQueue()
        queue.enqueue(.mouse(sentMicros: 1, report: [0, 3, 1, 0, 0]))
        queue.enqueue(.mouse(sentMicros: 2, report: [0, 4, 0xFE, 0, 0]))
        #expect(queue.dequeue() == .mouse(sentMicros: 2, report: [0, 7, 0xFF, 0, 0]))
        #expect(queue.dequeue() == nil)
    }

    @Test("Clicks, releases, keys, text and scrolls keep their order and are never dropped")
    func keepsClicksKeysAndText() {
        var queue = TabletWifiSendQueue()
        queue.enqueue(.mouse(sentMicros: 1, report: [0, 1, 0, 0, 0]))
        queue.enqueue(.mouse(sentMicros: 2, report: [1, 0, 0, 0, 0]))
        queue.enqueue(.mouse(sentMicros: 3, report: [1, 2, 0, 0, 0]))
        queue.enqueue(.mouse(sentMicros: 4, report: [0, 0, 0, 0, 0]))
        queue.enqueue(.keyboard([0, 0, 4, 0, 0, 0, 0, 0]))
        queue.enqueue(.text("a"))
        queue.enqueue(.mouse(sentMicros: 5, report: [0, 0, 0, 1, 0]))
        queue.enqueue(.tabletHasCursor(false))
        #expect(queue.dequeue() == .mouse(sentMicros: 1, report: [0, 1, 0, 0, 0]))
        #expect(queue.dequeue() == .mouse(sentMicros: 2, report: [1, 0, 0, 0, 0]))
        #expect(queue.dequeue() == .mouse(sentMicros: 3, report: [1, 2, 0, 0, 0]))
        #expect(queue.dequeue() == .mouse(sentMicros: 4, report: [0, 0, 0, 0, 0]))
        #expect(queue.dequeue() == .keyboard([0, 0, 4, 0, 0, 0, 0, 0]))
        #expect(queue.dequeue() == .text("a"))
        #expect(queue.dequeue() == .mouse(sentMicros: 5, report: [0, 0, 0, 1, 0]))
        #expect(queue.dequeue() == .tabletHasCursor(false))
        #expect(queue.dequeue() == nil)
    }

    @Test("Joined motion that would pass a signed byte stays in range")
    func clampsJoinedMotion() {
        var queue = TabletWifiSendQueue()
        queue.enqueue(.mouse(sentMicros: 1, report: [0, 100, 0x9C, 0, 0]))
        queue.enqueue(.mouse(sentMicros: 2, report: [0, 50, 0x9C, 0, 0]))
        #expect(queue.dequeue() == .mouse(sentMicros: 2, report: [0, 127, 0x81, 0, 0]))
    }
}

@Suite("Wi-Fi radio awake window")
struct RadioAwakeTests {
    @Test("The radio stays awake only while a keep-awake request is still in force")
    func awakeWindow() {
        var radio = RadioAwake()
        #expect(!radio.isAwake(now: 0))
        radio.keepAwake(forSeconds: 2, now: 1_000_000_000)
        #expect(radio.isAwake(now: 2_000_000_000))
        #expect(!radio.isAwake(now: 3_000_000_000))
        radio.keepAwakeUntilReleased()
        #expect(radio.isAwake(now: .max - 1))
        radio.allowSleep(afterSeconds: 5, now: 10_000_000_000)
        #expect(radio.isAwake(now: 14_000_000_000))
        #expect(!radio.isAwake(now: 15_000_000_000))
    }
}
