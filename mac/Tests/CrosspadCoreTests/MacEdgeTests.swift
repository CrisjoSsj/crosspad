import CoreGraphics
import Testing
@testable import CrosspadCore

@Suite("Mac screen edge geometry")
struct MacEdgeTests {
    // Built-in display at the origin, external monitor to its right and 100 pt lower.
    private let edge = MacEdge(displays: [
        CGRect(x: 0, y: 0, width: 1470, height: 956),
        CGRect(x: 1470, y: 100, width: 1920, height: 1080),
    ])

    @Test("Pushing right at the right edge of the rightmost display gives the height fraction")
    func pushOnRightmostDisplay() {
        let y = edge.pushedRightEdge(at: CGPoint(x: 3389.4, y: 640), deltaX: 3)
        #expect(y == 0.5)
    }

    @Test("Resting at the edge without pushing right does not trigger")
    func noPushNoTrigger() {
        #expect(edge.pushedRightEdge(at: CGPoint(x: 3389.4, y: 640), deltaX: 0) == nil)
        #expect(edge.pushedRightEdge(at: CGPoint(x: 3389.4, y: 640), deltaX: -2) == nil)
    }

    @Test("The right edge of a display that has another display to its right does not trigger")
    func innerEdgeDoesNotTrigger() {
        #expect(edge.pushedRightEdge(at: CGPoint(x: 1469.5, y: 400), deltaX: 5) == nil)
    }

    @Test("Away from the edge nothing triggers")
    func middleDoesNotTrigger() {
        #expect(edge.pushedRightEdge(at: CGPoint(x: 2000, y: 400), deltaX: 5) == nil)
    }

    @Test("Near the right edge the tablet link is woken up ahead of the crossing")
    func nearEdge() {
        #expect(edge.isNearRightEdge(CGPoint(x: 3300, y: 640), within: 150))
        #expect(!edge.isNearRightEdge(CGPoint(x: 3000, y: 640), within: 150))
        #expect(!edge.isNearRightEdge(CGPoint(x: 1400, y: 400), within: 150))
    }

    @Test("The return point sits just inside the rightmost display at the same height")
    func returnPoint() {
        #expect(edge.returnPoint(y: 0.5) == CGPoint(x: 3388, y: 640))
        #expect(edge.returnPoint(y: 1.0) == CGPoint(x: 3388, y: 1179))
        #expect(edge.returnPoint(y: -3) == CGPoint(x: 3388, y: 100))
    }
}
