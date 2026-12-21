import Testing
@testable import Crosspad
@testable import CrosspadCore

@Suite("PC device applies session actions")
@MainActor
struct PCDeviceTests {
    @Test("When the PC is main, ENTER places the Mac cursor through the injector")
    func enterPlacesCursor() {
        let injector = FakeMacInput()
        PCDevice.apply(.parkMacPointer(edge: .left, height: 32768), to: injector)
        #expect(injector.placed?.edge == .left)
        #expect(abs((injector.placed?.height ?? 0) - 0.5) < 0.0001)
    }

    @Test("Moves, buttons, scroll and keys from the PC go to the injector")
    func pcInputGoesToTheMac() {
        let injector = FakeMacInput()
        PCDevice.apply(.applyMove(dx: 5, dy: -3), to: injector)
        PCDevice.apply(.applyButtons(1), to: injector)
        PCDevice.apply(.applyScroll(vertical: -120, horizontal: 0), to: injector)
        PCDevice.apply(.applyKeys([0x02, 0, 0x04, 0, 0, 0, 0, 0]), to: injector)
        #expect(injector.moves == [FakeMacInput.Delta(dx: 5, dy: -3)])
        #expect(injector.buttons == [1])
        #expect(injector.scrolls == [FakeMacInput.Scroll(vertical: -120, horizontal: 0)])
        #expect(injector.keys == [[0x02, 0, 0x04, 0, 0, 0, 0, 0]])
    }

    @Test("Leaving the Mac releases everything the PC was holding")
    func releaseClearsHeldInput() {
        let injector = FakeMacInput()
        PCDevice.apply(.releaseHeldInput, to: injector)
        #expect(injector.released == 1)
    }

    @Test("A push out through the edge facing the PC is reported to the session")
    func edgePushIsReported() {
        let injector = FakeMacInput()
        var seen: [PCSessionInput] = []
        injector.onPushedOut = { height, held in
            seen.append(.macCursorPushedOut(height: PCWire.height(height), buttonHeld: held))
        }
        injector.pushOut(height: 0.25, buttonHeld: false)
        #expect(seen == [.macCursorPushedOut(height: 16384, buttonHeld: false)])
    }
}

@MainActor
final class FakeMacInput: MacInputApplying {
    struct Place: Equatable { var edge: PCEdge; var height: Double }
    struct Delta: Equatable { var dx: Int16; var dy: Int16 }
    struct Scroll: Equatable { var vertical: Int16; var horizontal: Int16 }

    var placed: Place?
    var moves: [Delta] = []
    var buttons: [UInt8] = []
    var scrolls: [Scroll] = []
    var keys: [[UInt8]] = []
    var released = 0
    var onPushedOut: ((Double, Bool) -> Void)?

    func placeCursor(edge: PCEdge, height: Double) {
        placed = Place(edge: edge, height: height)
    }

    func move(dx: Int16, dy: Int16) {
        moves.append(Delta(dx: dx, dy: dy))
    }

    func setButtons(_ mask: UInt8) {
        buttons.append(mask)
    }

    func scroll(vertical: Int16, horizontal: Int16) {
        scrolls.append(Scroll(vertical: vertical, horizontal: horizontal))
    }

    func applyKeys(_ report: [UInt8]) {
        keys.append(report)
    }

    func releaseEverything() {
        released += 1
    }

    func pushOut(height: Double, buttonHeld: Bool) {
        onPushedOut?(height, buttonHeld)
    }
}
