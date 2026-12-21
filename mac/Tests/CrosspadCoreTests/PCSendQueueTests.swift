import Testing
@testable import CrosspadCore

@Suite("PC send queue")
struct PCSendQueueTests {
    @Test("Waiting mouse moves merge into one so a slow network does not keep old deltas")
    func mergesWaitingMoves() {
        var queue = PCSendQueue()
        queue.enqueue(.move(dx: 3, dy: 1))
        queue.enqueue(.move(dx: 4, dy: -2))
        queue.enqueue(.move(dx: -1, dy: 5))
        #expect(queue.dequeue() == .move(dx: 6, dy: 4))
        #expect(queue.dequeue() == nil)
    }

    @Test("Clicks, keys, scrolls and other messages keep their order and are never merged")
    func keepsOrderOfEverythingElse() {
        var queue = PCSendQueue()
        queue.enqueue(.move(dx: 1, dy: 0))
        queue.enqueue(.buttons(1))
        queue.enqueue(.move(dx: 2, dy: 0))
        queue.enqueue(.move(dx: 3, dy: 1))
        queue.enqueue(.keys([0, 0, 0x04, 0, 0, 0, 0, 0]))
        queue.enqueue(.scroll(vertical: 120, horizontal: 0))
        queue.enqueue(.leave)
        #expect(queue.dequeue() == .move(dx: 1, dy: 0))
        #expect(queue.dequeue() == .buttons(1))
        #expect(queue.dequeue() == .move(dx: 5, dy: 1))
        #expect(queue.dequeue() == .keys([0, 0, 0x04, 0, 0, 0, 0, 0]))
        #expect(queue.dequeue() == .scroll(vertical: 120, horizontal: 0))
        #expect(queue.dequeue() == .leave)
        #expect(queue.dequeue() == nil)
    }

    @Test("A merged move that would overflow a 16-bit delta stays at the limit")
    func clampsMergedMove() {
        var queue = PCSendQueue()
        queue.enqueue(.move(dx: 30_000, dy: -30_000))
        queue.enqueue(.move(dx: 10_000, dy: -10_000))
        #expect(queue.dequeue() == .move(dx: 32_767, dy: -32_768))
    }
}
