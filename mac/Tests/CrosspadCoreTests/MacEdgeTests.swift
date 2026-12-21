import CoreGraphics
import Testing
@testable import CrosspadCore

@Suite("Mac screen edge geometry")
struct MacEdgeTests {
    // Built-in display at the origin, external monitor to its right and 100 pt lower.
    private let rightward = MacEdge(displays: [
        CGRect(x: 0, y: 0, width: 1470, height: 956),
        CGRect(x: 1470, y: 100, width: 1920, height: 1080),
    ])

    // External monitor to the left of the built-in display.
    private let leftward = MacEdge(displays: [
        CGRect(x: 0, y: 0, width: 1470, height: 956),
        CGRect(x: -1920, y: 100, width: 1920, height: 1080),
    ])

    // The reporter's Mac: external at the origin, built-in display below it and inset.
    private let stackedExternal = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let stackedBuiltIn = CGRect(x: 298, y: 1080, width: 1470, height: 956)
    private var stacked: MacEdge {
        MacEdge(displays: [stackedExternal, stackedBuiltIn])
    }

    @Test("Pushing right at the right edge of the rightmost display gives the height fraction")
    func pushOnRightmostDisplay() {
        let crossing = rightward.pushedEdge(at: CGPoint(x: 3389.4, y: 640), deltaX: 3)
        #expect(crossing?.y == 0.5)
        #expect(crossing?.display == CGRect(x: 1470, y: 100, width: 1920, height: 1080))
        #expect(crossing?.side == .right)
    }

    @Test("Resting at the right edge without pushing right does not trigger")
    func noPushNoTriggerOnRight() {
        #expect(rightward.pushedEdge(at: CGPoint(x: 3389.4, y: 640), deltaX: 0) == nil)
        #expect(rightward.pushedEdge(at: CGPoint(x: 3389.4, y: 640), deltaX: -2) == nil)
    }

    @Test("The right edge of a display that has another display to its right does not trigger")
    func innerRightEdgeDoesNotTrigger() {
        #expect(rightward.pushedEdge(at: CGPoint(x: 1469.5, y: 400), deltaX: 5) == nil)
    }

    @Test("Away from the right edge nothing triggers")
    func middleDoesNotTriggerOnRight() {
        #expect(rightward.pushedEdge(at: CGPoint(x: 2000, y: 400), deltaX: 5) == nil)
    }

    @Test("Near the right edge the tablet link is woken up ahead of the crossing")
    func nearRightEdge() {
        #expect(rightward.isNearEdge(CGPoint(x: 3300, y: 640), within: 150))
        #expect(!rightward.isNearEdge(CGPoint(x: 3000, y: 640), within: 150))
        #expect(!rightward.isNearEdge(CGPoint(x: 1400, y: 400), within: 150))
    }

    @Test("The return point sits just inside the rightmost display at the same height")
    func returnPointOnRight() {
        #expect(rightward.returnPoint(y: 0.5, side: .right) == CGPoint(x: 3388, y: 640))
        #expect(rightward.returnPoint(y: 1.0, side: .right) == CGPoint(x: 3388, y: 1179))
        #expect(rightward.returnPoint(y: -3, side: .right) == CGPoint(x: 3388, y: 100))
    }

    @Test("Pushing left at the left edge of the leftmost display gives the height fraction")
    func pushOnLeftmostDisplay() {
        let crossing = leftward.pushedEdge(at: CGPoint(x: -1919.4, y: 640), deltaX: -3)
        #expect(crossing?.y == 0.5)
        #expect(crossing?.display == CGRect(x: -1920, y: 100, width: 1920, height: 1080))
        #expect(crossing?.side == .left)
    }

    @Test("Resting at the left edge without pushing left does not trigger")
    func noPushNoTriggerOnLeft() {
        #expect(leftward.pushedEdge(at: CGPoint(x: -1919.4, y: 640), deltaX: 0) == nil)
        #expect(leftward.pushedEdge(at: CGPoint(x: -1919.4, y: 640), deltaX: 2) == nil)
    }

    @Test("The left edge of a display that has another display to its left does not trigger")
    func innerLeftEdgeDoesNotTrigger() {
        #expect(leftward.pushedEdge(at: CGPoint(x: 0.5, y: 400), deltaX: -5) == nil)
    }

    @Test("A pointer that is not yet past minX + 1 does not trigger on the left")
    func leftTriggerRequiresCrossingMinXPlusOne() {
        #expect(leftward.pushedEdge(at: CGPoint(x: -1919, y: 640), deltaX: -3) == nil)
        #expect(leftward.pushedEdge(at: CGPoint(x: -1919.1, y: 640), deltaX: -3) != nil)
    }

    @Test("Near the left edge the tablet link is woken up ahead of the crossing")
    func nearLeftEdge() {
        #expect(leftward.isNearEdge(CGPoint(x: -1800, y: 640), within: 150))
        #expect(!leftward.isNearEdge(CGPoint(x: -1700, y: 640), within: 150))
        #expect(!leftward.isNearEdge(CGPoint(x: 100, y: 400), within: 150))
    }

    @Test("The return point sits just inside the leftmost display at the same height")
    func returnPointOnLeft() {
        #expect(leftward.returnPoint(y: 0.5, side: .left) == CGPoint(x: -1919, y: 640))
        #expect(leftward.returnPoint(y: 1.0, side: .left) == CGPoint(x: -1919, y: 1179))
        #expect(leftward.returnPoint(y: -3, side: .left) == CGPoint(x: -1919, y: 100))
    }

    @Test("When several displays share the left edge, the tallest one hosts the crossing")
    func tallestLeftmostDisplayHostsCrossing() {
        let edge = MacEdge(displays: [
            CGRect(x: 0, y: 0, width: 800, height: 600),
            CGRect(x: 0, y: 0, width: 1000, height: 900),
        ])
        #expect(edge.pushedEdge(at: CGPoint(x: 0.4, y: 450), deltaX: -2)?.y == 0.5)
        #expect(edge.returnPoint(y: 0.5, side: .left) == CGPoint(x: 1, y: 450))
    }

    @Test("On the stacked layout the pointer can cross from the external display's right edge")
    func stackedRightCrossesFromExternal() {
        let crossing = stacked.pushedEdge(at: CGPoint(x: 1919.4, y: 540), deltaX: 3)
        #expect(crossing?.y == 0.5)
        #expect(crossing?.display == stackedExternal)
        #expect(stacked.isNearEdge(CGPoint(x: 1800, y: 540), within: 150))
    }

    @Test("On the stacked layout the pointer can cross from the built-in display's right edge")
    func stackedRightCrossesFromBuiltIn() {
        let crossing = stacked.pushedEdge(at: CGPoint(x: 1767.4, y: 1558), deltaX: 3)
        #expect(crossing?.y == 0.5)
        #expect(crossing?.display == stackedBuiltIn)
        #expect(stacked.isNearEdge(CGPoint(x: 1650, y: 1558), within: 150))
        #expect(stacked.pushedEdge(at: CGPoint(x: 1767.4, y: 1558), deltaX: 0) == nil)
    }

    @Test("On the stacked layout the pointer can cross from the external display's left edge")
    func stackedLeftCrossesFromExternal() {
        let crossing = stacked.pushedEdge(at: CGPoint(x: 0.4, y: 540), deltaX: -3)
        #expect(crossing?.y == 0.5)
        #expect(crossing?.display == stackedExternal)
        #expect(stacked.isNearEdge(CGPoint(x: 100, y: 540), within: 150))
    }

    @Test("On the stacked layout the pointer can cross from the built-in display's left edge")
    func stackedLeftCrossesFromBuiltIn() {
        let crossing = stacked.pushedEdge(at: CGPoint(x: 298.4, y: 1558), deltaX: -3)
        #expect(crossing?.y == 0.5)
        #expect(crossing?.display == stackedBuiltIn)
        #expect(stacked.isNearEdge(CGPoint(x: 400, y: 1558), within: 150))
        #expect(stacked.pushedEdge(at: CGPoint(x: 299, y: 1558), deltaX: -3) == nil)
    }

    @Test("A side-by-side neighbour covers only the overlapping part of the edge")
    func partialNeighbourLeavesTheRestOfTheEdgeFree() {
        let left = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let right = CGRect(x: 1000, y: 0, width: 1000, height: 500)
        let edge = MacEdge(displays: [left, right])
        #expect(edge.pushedEdge(at: CGPoint(x: 999.5, y: 200), deltaX: 4) == nil)
        #expect(!edge.isNearEdge(CGPoint(x: 900, y: 200), within: 150))
        let crossing = edge.pushedEdge(at: CGPoint(x: 999.5, y: 650), deltaX: 4)
        #expect(crossing?.display == left)
        #expect(crossing?.y == 650.0 / 800.0)
        #expect(edge.isNearEdge(CGPoint(x: 900, y: 650), within: 150))
        #expect(edge.pushedEdge(at: CGPoint(x: 1999.5, y: 250), deltaX: 4)?.display == right)
    }

    @Test("A left-side neighbour covers only the overlapping part of the edge")
    func partialLeftNeighbourLeavesTheRestOfTheEdgeFree() {
        let right = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let left = CGRect(x: -1000, y: 0, width: 1000, height: 500)
        let edge = MacEdge(displays: [right, left])
        #expect(edge.pushedEdge(at: CGPoint(x: 0.4, y: 200), deltaX: -4) == nil)
        #expect(!edge.isNearEdge(CGPoint(x: 80, y: 200), within: 150))
        let crossing = edge.pushedEdge(at: CGPoint(x: 0.4, y: 650), deltaX: -4)
        #expect(crossing?.display == right)
        #expect(crossing?.y == 650.0 / 800.0)
        #expect(edge.isNearEdge(CGPoint(x: 80, y: 650), within: 150))
    }

    @Test("The cursor returns to the display it left, at the reported height")
    func returnsToTheDisplayItLeft() {
        #expect(stacked.returnPoint(y: 0.5, from: stackedBuiltIn, side: .right) == CGPoint(x: 1766, y: 1558))
        #expect(stacked.returnPoint(y: 0.5, from: stackedExternal, side: .right) == CGPoint(x: 1918, y: 540))
        #expect(stacked.returnPoint(y: 0.5, from: stackedBuiltIn, side: .left) == CGPoint(x: 299, y: 1558))
        #expect(stacked.returnPoint(y: 0.5, from: stackedExternal, side: .left) == CGPoint(x: 1, y: 540))
        let builtInReturn = stacked.returnPoint(y: 0.5, from: stackedBuiltIn, side: .right)
        #expect(stacked.pushedEdge(at: builtInReturn, deltaX: 3) == nil)
        let builtInLeftReturn = stacked.returnPoint(y: 0.5, from: stackedBuiltIn, side: .left)
        #expect(stacked.pushedEdge(at: builtInLeftReturn, deltaX: -3) == nil)
    }

    @Test("If the display that was left is gone, the cursor returns to the outermost display")
    func missingDisplayReturnsToOutermost() {
        let remaining = MacEdge(displays: [stackedExternal])
        #expect(remaining.returnPoint(y: 0.5, from: stackedBuiltIn, side: .right) == CGPoint(x: 1918, y: 540))
        #expect(remaining.returnPoint(y: 0.5, from: stackedBuiltIn, side: .left) == CGPoint(x: 1, y: 540))
    }
}
