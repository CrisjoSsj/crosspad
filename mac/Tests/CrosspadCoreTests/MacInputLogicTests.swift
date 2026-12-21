import CoreGraphics
import Testing
@testable import CrosspadCore

@Suite("HID usages back to Mac key codes")
struct MacKeyMapReverseTests {
    @Test("Every mapped key code round-trips through its HID usage")
    func roundTrip() {
        for keyCode: UInt16 in [0x00, 0x06, 0x24, 0x30, 0x31, 0x33, 0x7B, 0x7E, 0x39] {
            let usage = MacKeyMap.usage(forKeyCode: keyCode, isISO: false)!
            #expect(MacKeyMap.keyCode(forUsage: usage, isISO: false) == keyCode)
        }
    }

    @Test("The ISO swap is reversed: Grave and the non-US key land on the codes macOS reports")
    func isoSwap() {
        #expect(MacKeyMap.keyCode(forUsage: 0x35, isISO: false) == 0x32)
        #expect(MacKeyMap.keyCode(forUsage: 0x64, isISO: false) == 0x0A)
        #expect(MacKeyMap.keyCode(forUsage: 0x35, isISO: true) == 0x0A)
        #expect(MacKeyMap.keyCode(forUsage: 0x64, isISO: true) == 0x32)
    }

    @Test("Modifier usages map to the Mac modifier key codes")
    func modifiers() {
        #expect(MacKeyMap.keyCode(forUsage: 0xE0, isISO: false) == 0x3B) // Left Control
        #expect(MacKeyMap.keyCode(forUsage: 0xE1, isISO: false) == 0x38) // Left Shift
        #expect(MacKeyMap.keyCode(forUsage: 0xE2, isISO: false) == 0x3A) // Left Option
        #expect(MacKeyMap.keyCode(forUsage: 0xE3, isISO: false) == 0x37) // Left Command
        #expect(MacKeyMap.modifierFlags(fromHID: 0x01).contains(.control))
        #expect(MacKeyMap.modifierFlags(fromHID: 0x02).contains(.shift))
        #expect(MacKeyMap.modifierFlags(fromHID: 0x04).contains(.option))
        #expect(MacKeyMap.modifierFlags(fromHID: 0x08).contains(.command))
    }
}

@Suite("Pointer, clicks, buttons and keys applied on this Mac")
struct MacPointerLogicTests {
    private let display = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test("A move adds the delta, stays inside a real display, and keeps the requested delta")
    func moveKeepsDeltaWhenClamped() {
        var pointer = MacPointerState(position: CGPoint(x: 990, y: 400), displays: [display])
        let moved = pointer.move(dx: 20, dy: -5, buttons: [])
        #expect(moved.position == CGPoint(x: 999, y: 395))
        #expect(moved.deltaX == 20)
        #expect(moved.deltaY == -5)
        #expect(moved.kind == .moved)
    }

    @Test("A point that is not on any display is pulled onto the nearest one")
    func clampOntoDisplay() {
        let clamped = MacPointerState.clamp(CGPoint(x: -40, y: 900), to: [display])
        #expect(clamped == CGPoint(x: 0, y: 799))
    }

    @Test("Dragging sends the dragged event of the held button")
    func dragKind() {
        var pointer = MacPointerState(position: CGPoint(x: 10, y: 10), displays: [display])
        #expect(pointer.move(dx: 1, dy: 0, buttons: [.left]).kind == .leftDragged)
        #expect(pointer.move(dx: 1, dy: 0, buttons: [.right]).kind == .rightDragged)
        #expect(pointer.move(dx: 1, dy: 0, buttons: [.middle]).kind == .otherDragged)
        #expect(pointer.move(dx: 1, dy: 0, buttons: [.back]).kind == .otherDragged)
        #expect(pointer.move(dx: 1, dy: 0, buttons: [.forward]).kind == .otherDragged)
    }

    @Test("While the cursor is away the frozen place stays put, deltas still go out, and no edge is reported")
    func cursorAwayKeepsFrozenPlace() {
        var remote = MacRemotePointer(position: CGPoint(x: 999, y: 400), displays: [display])
        remote.cursorLeft(frozenAt: CGPoint(x: 999, y: 400))
        let first = remote.applyMove(dx: 40, dy: 0, buttons: [], now: 1.0, realPosition: CGPoint(x: 10, y: 10))
        #expect(first.move.position == CGPoint(x: 999, y: 400))
        #expect(first.move.deltaX == 40)
        #expect(first.exit == nil)
        #expect(remote.position == CGPoint(x: 999, y: 400))
        let second = remote.applyMove(dx: 80, dy: 10, buttons: [], now: 1.05, realPosition: CGPoint(x: 10, y: 10))
        #expect(second.move.position == CGPoint(x: 999, y: 400))
        #expect(second.exit == nil)
        remote.cursorCameHome(realPosition: CGPoint(x: 200, y: 150))
        #expect(remote.position == CGPoint(x: 200, y: 150))
        let home = remote.applyMove(dx: 5, dy: 0, buttons: [], now: 1.06, realPosition: CGPoint(x: 200, y: 150))
        #expect(home.move.position == CGPoint(x: 205, y: 150))
    }

    @Test("After more than 0.1 s the next remote move starts from the real cursor, not from a stale position")
    func stalePositionResyncs() {
        var remote = MacRemotePointer(position: CGPoint(x: 100, y: 100), displays: [display])
        _ = remote.applyMove(dx: 10, dy: 0, buttons: [], now: 1.0, realPosition: CGPoint(x: 100, y: 100))
        #expect(remote.position == CGPoint(x: 110, y: 100))
        let soon = remote.applyMove(dx: 10, dy: 0, buttons: [], now: 1.05, realPosition: CGPoint(x: 400, y: 400))
        #expect(soon.move.position == CGPoint(x: 120, y: 100))
        let later = remote.applyMove(dx: 10, dy: 0, buttons: [], now: 1.20, realPosition: CGPoint(x: 400, y: 400))
        #expect(later.move.position == CGPoint(x: 410, y: 400))
    }

    @Test("The mouse-up of a double click keeps the same count, and a drag carries it too")
    func clickCountOnUpAndDrag() {
        var clicks = ClickCounter(interval: 0.5, distance: 5)
        #expect(clicks.register(button: .left, at: 1.0, position: CGPoint(x: 10, y: 10)) == 1)
        #expect(clicks.currentCount == 1)
        #expect(clicks.register(button: .left, at: 1.2, position: CGPoint(x: 11, y: 10)) == 2)
        #expect(clicks.currentCount == 2)
        var pointer = MacPointerState(position: CGPoint(x: 11, y: 10), displays: [display])
        let dragged = pointer.move(dx: 3, dy: 0, buttons: [.left])
        #expect(dragged.kind == .leftDragged)
        #expect(clicks.currentCount == 2)
    }

    @Test("Back and forward buttons use numbers 3 and 4")
    func backAndForwardNumbers() {
        #expect(MacPostedButton.number(for: .left) == 0)
        #expect(MacPostedButton.number(for: .right) == 1)
        #expect(MacPostedButton.number(for: .middle) == 2)
        #expect(MacPostedButton.number(for: .back) == 3)
        #expect(MacPostedButton.number(for: .forward) == 4)
    }

    @Test("Arrow, function and keypad keys keep the flags they carry by themselves")
    func inherentKeyFlags() {
        #expect(MacPostedKeyFlags.inherent(forKeyCode: 0x7E).contains(.function))
        #expect(MacPostedKeyFlags.inherent(forKeyCode: 0x7E).contains(.numericPad))
        #expect(MacPostedKeyFlags.inherent(forKeyCode: 0x7A).contains(.function))
        #expect(MacPostedKeyFlags.inherent(forKeyCode: 0x52).contains(.numericPad))
        #expect(MacPostedKeyFlags.inherent(forKeyCode: 0x00).isEmpty)
        let merged = MacPostedKeyFlags.merge(inherent: [.function, .numericPad], modifiers: [.control])
        #expect(merged.contains(.function))
        #expect(merged.contains(.numericPad))
        #expect(merged.contains(.control))
    }

    @Test("Click counts follow the double-click time and distance")
    func clickCounts() {
        var clicks = ClickCounter(interval: 0.5, distance: 5)
        #expect(clicks.register(button: .left, at: 1.0, position: CGPoint(x: 10, y: 10)) == 1)
        #expect(clicks.register(button: .left, at: 1.2, position: CGPoint(x: 12, y: 11)) == 2)
        #expect(clicks.register(button: .left, at: 1.3, position: CGPoint(x: 12, y: 11)) == 3)
        #expect(clicks.register(button: .left, at: 2.0, position: CGPoint(x: 12, y: 11)) == 1)
        #expect(clicks.register(button: .left, at: 2.1, position: CGPoint(x: 40, y: 11)) == 1)
        #expect(clicks.register(button: .right, at: 2.15, position: CGPoint(x: 40, y: 11)) == 1)
    }

    @Test("Buttons arrive as the whole state; only the changes are sent")
    func buttonDiff() {
        #expect(ButtonDiff.changes(from: [], to: [.left]) == [ButtonChange(button: .left, pressed: true)])
        #expect(ButtonDiff.changes(from: [.left, .right], to: [.right])
            == [ButtonChange(button: .left, pressed: false)])
        #expect(ButtonDiff.changes(from: [.left], to: [.left]).isEmpty)
    }

    @Test("A keyboard report is compared with the last one; modifiers and keys that changed are listed")
    func keyDiff() {
        let empty: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]
        let commandA: [UInt8] = [0x08, 0, 0x04, 0, 0, 0, 0, 0]
        let first = KeyReportDiff.changes(from: empty, to: commandA)
        #expect(first.modifiersPressed == 0x08)
        #expect(first.keysPressed == [0x04])
        #expect(first.keysReleased.isEmpty)
        let released = KeyReportDiff.changes(from: commandA, to: empty)
        #expect(released.keysReleased == [0x04])
        #expect(released.modifiersReleased == 0x08)
        let same = KeyReportDiff.changes(from: commandA, to: commandA)
        #expect(same.keysPressed.isEmpty && same.keysReleased.isEmpty)
        #expect(same.modifiersPressed == 0 && same.modifiersReleased == 0)
    }

    @Test("Caps Lock is a key in the report, not a modifier bit")
    func capsLockInReport() {
        let empty: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]
        let caps: [UInt8] = [0, 0, 0x39, 0, 0, 0, 0, 0]
        #expect(KeyReportDiff.changes(from: empty, to: caps).keysPressed == [0x39])
    }
}

@Suite("Scroll, edge exit and key repeat")
struct MacScrollAndRepeatTests {
    @Test("120 units are one notch of 50 pixels; leftover units stay for the next report")
    func scrollNotches() {
        var remainder = 0.0
        #expect(MacScroll.pixelsPerNotch == 50)
        #expect(MacScroll.pixels(units: 120, remainder: &remainder) == 50)
        #expect(MacScroll.pixels(units: 60, remainder: &remainder) == 25)
        #expect(remainder == 0)
        #expect(MacScroll.pixels(units: 6, remainder: &remainder) == 2)
        #expect(remainder == 0.5)
        #expect(MacScroll.pixels(units: 6, remainder: &remainder) == 3)
    }

    @Test("Scroll is not inverted: the sender already applied its own natural scrolling, and positive means up")
    func scrollNotInverted() {
        var remainder = 0.0
        #expect(MacScroll.pixels(units: 120, remainder: &remainder) == 50)
        remainder = 0
        #expect(MacScroll.pixels(units: -120, remainder: &remainder) == -50)
    }

    @Test("Horizontal scroll flips sign: the protocol says positive is right, CGEvent says positive is left")
    func horizontalSign() {
        var remainder = 0.0
        #expect(MacScroll.horizontalPixels(units: 120, remainder: &remainder) == -50)
        remainder = 0
        #expect(MacScroll.horizontalPixels(units: -120, remainder: &remainder) == 50)
    }

    @Test("Pushing out through a free edge with no button held reports the side and height")
    func pushOut() {
        let displays = [CGRect(x: 0, y: 0, width: 1000, height: 800)]
        let edge = MacEdge(displays: displays)
        let exit = MacCursorExit.pushedOut(
            edge: edge, location: CGPoint(x: 999, y: 400), deltaX: 4, buttons: [])
        #expect(exit?.side == .right)
        #expect(exit?.y == 0.5)
        #expect(MacCursorExit.pushedOut(
            edge: edge, location: CGPoint(x: 999, y: 400), deltaX: 4, buttons: [.left]) == nil)
        #expect(MacCursorExit.pushedOut(
            edge: edge, location: CGPoint(x: 500, y: 400), deltaX: 4, buttons: []) == nil)
    }

    @Test("A held key repeats after the delay, then at the interval")
    func keyRepeat() {
        let clock = KeyRepeatClock(delay: 0.5, interval: 0.1)
        #expect(!clock.shouldFire(heldFor: 0.4, sinceLastFire: 0.4))
        #expect(clock.shouldFire(heldFor: 0.5, sinceLastFire: 0.5))
        #expect(!clock.shouldFire(heldFor: 0.55, sinceLastFire: 0.05))
        #expect(clock.shouldFire(heldFor: 0.6, sinceLastFire: 0.1))
    }

    @Test("releaseAll lifts every held button and key, and a second call sends nothing")
    func releaseAllTwice() {
        var held = MacHeldInput()
        held.buttons = [.left]
        held.keys = [0x01, 0, 0x04, 0, 0, 0, 0, 0]
        let first = held.releaseAll()
        #expect(first.buttons == [ButtonChange(button: .left, pressed: false)])
        #expect(first.keys.keysReleased == [0x04])
        #expect(first.keys.modifiersReleased == 0x01)
        let second = held.releaseAll()
        #expect(second.buttons.isEmpty)
        #expect(second.keys.keysReleased.isEmpty)
        #expect(second.keys.modifiersReleased == 0)
    }
}
