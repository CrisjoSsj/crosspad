import Testing
@testable import CrosspadCore

@Suite("Pushing toward the return edge when the strip is silent")
struct ReturnEscapeTests {
    @Test("More than the parking distance toward the return edge gives the cursor back")
    func pastParkingDistanceEscapes() {
        var escape = ReturnEscape(returnEdge: .left)
        let atParking = escape.moved(dx: -4000, buttonHeld: false)
        let pastParking = escape.moved(dx: -1, buttonHeld: false)
        #expect(!atParking)
        #expect(pastParking)
    }

    @Test("The parking distance itself does not escape")
    func parkingDistanceDoesNotEscape() {
        var escape = ReturnEscape(returnEdge: .left)
        let atParking = escape.moved(dx: -4000, buttonHeld: false)
        #expect(!atParking)
    }

    @Test("A right-hand return edge counts positive motion")
    func rightReturnEdge() {
        var escape = ReturnEscape(returnEdge: .right)
        let first = escape.moved(dx: 2500, buttonHeld: false)
        let pastParking = escape.moved(dx: 1501, buttonHeld: false)
        #expect(!first)
        #expect(pastParking)
    }

    @Test("Moving away from the return edge resets the count")
    func movingAwayResets() {
        var escape = ReturnEscape(returnEdge: .left)
        let toward = escape.moved(dx: -3000, buttonHeld: false)
        let away = escape.moved(dx: 10, buttonHeld: false)
        let afterReset = escape.moved(dx: -4000, buttonHeld: false)
        let pastParking = escape.moved(dx: -1, buttonHeld: false)
        #expect(!toward)
        #expect(!away)
        #expect(!afterReset)
        #expect(pastParking)
    }

    @Test("A held button resets the count")
    func heldButtonResets() {
        var escape = ReturnEscape(returnEdge: .left)
        let toward = escape.moved(dx: -3000, buttonHeld: false)
        let held = escape.moved(dx: -2000, buttonHeld: true)
        let afterReset = escape.moved(dx: -4000, buttonHeld: false)
        #expect(!toward)
        #expect(!held)
        #expect(!afterReset)
    }

    @Test("A wider desktop raises the long-push distance above the tablet parking distance")
    func widerDesktopRaisesDistance() {
        var escape = ReturnEscape(returnEdge: .left, distance: ReturnEscape.distance(forDesktopWidth: 5000))
        let atTabletParking = escape.moved(dx: -4001, buttonHeld: false)
        let atDesktop = escape.moved(dx: -1999, buttonHeld: false)
        let pastDesktop = escape.moved(dx: -1, buttonHeld: false)
        #expect(!atTabletParking)
        #expect(!atDesktop)
        #expect(pastDesktop)
    }

    @Test("The long-push distance is the larger of 4000 and the desktop width plus 1000")
    func distanceUsesWidthPlusMargin() {
        #expect(ReturnEscape.distance(forDesktopWidth: 1920) == 4000)
        #expect(ReturnEscape.distance(forDesktopWidth: 3000) == 4000)
        #expect(ReturnEscape.distance(forDesktopWidth: 3001) == 4001)
        #expect(ReturnEscape.distance(forDesktopWidth: 5000) == 6000)
    }

    @Test("A strip event or a new crossing resets the count")
    func stripOrCrossingResets() {
        var escape = ReturnEscape(returnEdge: .left)
        let toward = escape.moved(dx: -3000, buttonHeld: false)
        escape.reset()
        let afterStrip = escape.moved(dx: -4000, buttonHeld: false)
        escape.reset()
        let afterCrossing = escape.moved(dx: -4000, buttonHeld: false)
        let pastParking = escape.moved(dx: -1, buttonHeld: false)
        #expect(!toward)
        #expect(!afterStrip)
        #expect(!afterCrossing)
        #expect(pastParking)
    }
}
