import CoreGraphics
import Testing
@testable import CrosspadCore

@Suite("Free edge pushes on either side of the Mac")
struct MacEdgeBothSidesTests {
    private let stackedExternal = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let stackedBuiltIn = CGRect(x: 298, y: 1080, width: 1470, height: 956)
    private var stacked: MacEdge {
        MacEdge(displays: [stackedExternal, stackedBuiltIn])
    }

    @Test("A right-edge push reports the right side")
    func rightPushReportsRight() {
        let crossing = stacked.pushedEdge(at: CGPoint(x: 1919.4, y: 540), deltaX: 3)
        #expect(crossing?.side == .right)
        #expect(crossing?.display == stackedExternal)
        #expect(crossing?.y == 0.5)
    }

    @Test("A left-edge push reports the left side")
    func leftPushReportsLeft() {
        let crossing = stacked.pushedEdge(at: CGPoint(x: 0.4, y: 540), deltaX: -3)
        #expect(crossing?.side == .left)
        #expect(crossing?.display == stackedExternal)
        #expect(crossing?.y == 0.5)
    }

    @Test("The same desktop can be left from either free side")
    func eitherSideOnTheSameDesktop() {
        #expect(stacked.pushedEdge(at: CGPoint(x: 1767.4, y: 1558), deltaX: 3)?.side == .right)
        #expect(stacked.pushedEdge(at: CGPoint(x: 298.4, y: 1558), deltaX: -3)?.side == .left)
        #expect(stacked.isNearEdge(CGPoint(x: 1800, y: 540), within: 150))
        #expect(stacked.isNearEdge(CGPoint(x: 100, y: 540), within: 150))
    }

    @Test("The cursor returns to the display and side it left")
    func returnsToTheSideItLeft() {
        #expect(stacked.returnPoint(y: 0.5, from: stackedBuiltIn, side: .right) == CGPoint(x: 1766, y: 1558))
        #expect(stacked.returnPoint(y: 0.5, from: stackedBuiltIn, side: .left) == CGPoint(x: 299, y: 1558))
        #expect(stacked.returnPoint(y: 0.5, from: stackedExternal, side: .right) == CGPoint(x: 1918, y: 540))
        #expect(stacked.returnPoint(y: 0.5, from: stackedExternal, side: .left) == CGPoint(x: 1, y: 540))
    }

    @Test("If the display that was left is gone, the cursor returns to the outermost display of that side")
    func missingDisplayReturnsToOutermostOfThatSide() {
        let remaining = MacEdge(displays: [stackedExternal])
        #expect(remaining.returnPoint(y: 0.5, from: stackedBuiltIn, side: .right) == CGPoint(x: 1918, y: 540))
        #expect(remaining.returnPoint(y: 0.5, from: stackedBuiltIn, side: .left) == CGPoint(x: 1, y: 540))
    }
}
