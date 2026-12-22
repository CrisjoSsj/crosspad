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

    @Test("Helper commands encode as type 1")
    func encodesHelperCommands() {
        #expect(TabletWifiFrame.encode(.command(.hello)) == [1, 0, 1, 0x01])
        #expect(TabletWifiFrame.encode(.command(.home)) == [1, 0, 1, 0x24])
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
        queue.enqueue(.mouse(sentMicros: 2, report: [0, 4, 2, 0, 0]))
        #expect(queue.dequeue() == .mouse(sentMicros: 2, report: [0, 7, 3, 0, 0]))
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

    @Test("Motion joins only when both sums still fit in one HID report")
    func joinsOnlyWhenTheSumFits() {
        var fits = TabletWifiSendQueue()
        fits.enqueue(.mouse(sentMicros: 1, report: [0, 100, 0x9C, 0, 0]))
        fits.enqueue(.mouse(sentMicros: 2, report: [0, 20, 0xF6, 0, 0]))
        #expect(fits.dequeue() == .mouse(sentMicros: 2, report: [0, 120, 0x92, 0, 0]))
        #expect(fits.dequeue() == nil)

        var overflow = TabletWifiSendQueue()
        overflow.enqueue(.mouse(sentMicros: 1, report: [0, 100, 0x9C, 0, 0]))
        overflow.enqueue(.mouse(sentMicros: 2, report: [0, 50, 0x9C, 0, 0]))
        #expect(overflow.dequeue() == .mouse(sentMicros: 1, report: [0, 100, 0x9C, 0, 0]))
        #expect(overflow.dequeue() == .mouse(sentMicros: 2, report: [0, 50, 0x9C, 0, 0]))
        #expect(overflow.dequeue() == nil)

        var reverse = TabletWifiSendQueue()
        reverse.enqueue(.mouse(sentMicros: 1, report: [0, 0xC1, 0, 0, 0]))
        reverse.enqueue(.mouse(sentMicros: 2, report: [0, 6, 0, 0, 0]))
        #expect(reverse.dequeue() == .mouse(sentMicros: 1, report: [0, 0xC1, 0, 0, 0]))
        #expect(reverse.dequeue() == .mouse(sentMicros: 2, report: [0, 6, 0, 0, 0]))
        #expect(reverse.dequeue() == nil)
    }

    @Test("Whatever is enqueued, the dx and dy that come out equal what went in")
    func conservesDistance() {
        for edge in [TabletSide.left, .right] {
            var queue = TabletWifiSendQueue()
            var sent = (dx: 0, dy: 0)
            var micros: UInt64 = 1
            for move in PointerParking.moves(onto: edge) {
                for report in HIDMouse.reports(dx: move.dx, dy: move.dy, buttons: []) {
                    sent.dx += Int(Int8(bitPattern: report[1]))
                    sent.dy += Int(Int8(bitPattern: report[2]))
                    queue.enqueue(.mouse(sentMicros: micros, report: report))
                    micros += 1
                }
            }
            #expect(drained(queue) == sent)
        }

        var burst = TabletWifiSendQueue()
        var sent = (dx: 0, dy: 0)
        for step in 0..<80 {
            let dx = (step % 2 == 0) ? 40 : -25
            let dy = (step % 3 == 0) ? 18 : -11
            for report in HIDMouse.reports(dx: dx, dy: dy, buttons: []) {
                sent.dx += Int(Int8(bitPattern: report[1]))
                sent.dy += Int(Int8(bitPattern: report[2]))
                burst.enqueue(.mouse(sentMicros: UInt64(step), report: report))
            }
        }
        #expect(drained(burst) == sent)
    }

    private func drained(_ queue: TabletWifiSendQueue) -> (dx: Int, dy: Int) {
        var queue = queue
        var total = (dx: 0, dy: 0)
        while let message = queue.dequeue() {
            guard case .mouse(_, let report) = message else { continue }
            total.dx += Int(Int8(bitPattern: report[1]))
            total.dy += Int(Int8(bitPattern: report[2]))
        }
        return total
    }
}

@Suite("Wi-Fi radio heartbeat gate")
struct RadioHeartbeatGateTests {
    @Test("A radio heartbeat is skipped while a send is in flight or waiting")
    func skipsDuringStall() {
        #expect(RadioHeartbeatGate.shouldSend(awake: true, sending: false, queueEmpty: true))
        #expect(!RadioHeartbeatGate.shouldSend(awake: true, sending: true, queueEmpty: true))
        #expect(!RadioHeartbeatGate.shouldSend(awake: true, sending: false, queueEmpty: false))
        #expect(!RadioHeartbeatGate.shouldSend(awake: false, sending: false, queueEmpty: true))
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
