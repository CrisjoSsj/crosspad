import AppKit
import CoreGraphics
import CrosspadCore
import IOKit
import IOKit.hid

/// Applies moves, buttons, scroll and keyboard reports that arrive from another computer.
/// Pure decisions live in CrosspadCore; this type only posts CGEvents.
@MainActor
final class MacInputInjector: MacInputApplying {
    var onPushedOut: ((Double) -> Void)?
    /// Whether leaving this edge leads to the computer whose input is applied here.
    var leadsToSender: ((MacEdgeCrossing) -> Bool)?
    /// The display that computer sits beside, where its cursor comes in.
    var displayFacingSender: (() -> CGRect?)?

    private static let clickDistance = 5.0

    private var remote: MacRemotePointer
    private var held = MacHeldInput()
    private var clicks: ClickCounter
    private var scrollRemainder = (vertical: 0.0, horizontal: 0.0)
    private var repeatingUsage: UInt8?
    private var repeatTimer: Timer?
    private var keyHeldSince: TimeInterval = 0
    private var lastRepeatAt: TimeInterval = 0
    private let isISO: Bool

    init(isISO: Bool) {
        self.isISO = isISO
        let displays = Self.displayBounds()
        remote = MacRemotePointer(position: CGEvent(source: nil)?.location ?? .zero, displays: displays)
        clicks = ClickCounter(interval: NSEvent.doubleClickInterval, distance: Self.clickDistance)
    }

    func displaysChanged() {
        remote.displaysChanged(Self.displayBounds())
    }

    /// Another device took the Mac cursor: freeze the injector at this place.
    func cursorLeft() {
        let place = CGEvent(source: nil)?.location ?? remote.position
        remote.cursorLeft(frozenAt: place)
    }

    /// The Mac has the cursor again: the next move starts from the real position.
    func cursorCameHome() {
        remote.cursorCameHome(realPosition: CGEvent(source: nil)?.location ?? remote.position)
    }

    func placeCursor(edge: PCEdge, height: Double) {
        let displays = Self.displayBounds()
        remote.displaysChanged(displays)
        let point = MacEdge(displays: displays).returnPoint(
            y: height, from: displayFacingSender?(), side: edge == .left ? .left : .right)
        remote.cursorCameHome(realPosition: point)
        postMouse(MacPointerMove(position: point, deltaX: 0, deltaY: 0, kind: .moved))
    }

    func applyMove(dx: Int, dy: Int) {
        remote.displaysChanged(Self.displayBounds())
        let now = ProcessInfo.processInfo.systemUptime
        // A posted event may not have been applied yet, so the real cursor is read only after a pause.
        let real = remote.shouldReadRealPosition(now: now)
            ? (CGEvent(source: nil)?.location ?? remote.position)
            : remote.position
        let outcome = remote.applyMove(
            dx: dx, dy: dy, buttons: held.buttons, now: now, realPosition: real)
        postMouse(outcome.move)
        if let exit = outcome.exit, leadsToSender?(exit) == true {
            onPushedOut?(exit.y)
        }
    }

    func applyButtons(_ buttons: MouseButtons) {
        for change in ButtonDiff.changes(from: held.buttons, to: buttons) {
            postButton(change)
        }
        held.buttons = buttons
    }

    func applyScroll(vertical: Int, horizontal: Int) {
        let dy = MacScroll.pixels(units: vertical, remainder: &scrollRemainder.vertical)
        let dx = MacScroll.horizontalPixels(units: horizontal, remainder: &scrollRemainder.horizontal)
        guard dy != 0 || dx != 0 else { return }
        postScroll(vertical: dy, horizontal: dx)
    }

    func applyKeys(_ report: [UInt8]) {
        let change = KeyReportDiff.changes(from: held.keys, to: report)
        let modifiers = Self.postedModifiers(MacKeyMap.modifierFlags(fromHID: report.first ?? 0))
        for bit in Self.modifierBits where change.modifiersReleased & bit != 0 {
            postModifier(bit: bit, pressed: false, modifiers: modifiers)
        }
        for usage in change.keysReleased {
            postKey(usage: usage, pressed: false, modifiers: modifiers, repeat: false)
        }
        for bit in Self.modifierBits where change.modifiersPressed & bit != 0 {
            postModifier(bit: bit, pressed: true, modifiers: modifiers)
        }
        for usage in change.keysPressed {
            postKey(usage: usage, pressed: true, modifiers: modifiers, repeat: false)
            startRepeat(usage: usage)
        }
        held.keys = report
        if change.keysReleased.contains(where: { $0 == repeatingUsage }) {
            stopRepeat()
        }
    }

    /// Lifts every button and key. Safe to call twice.
    func releaseAll() {
        stopRepeat()
        let lifted = held.releaseAll()
        for change in lifted.buttons {
            postButton(change)
        }
        for usage in lifted.keys.keysReleased {
            postKey(usage: usage, pressed: false, modifiers: [], repeat: false)
        }
        for bit in Self.modifierBits where lifted.keys.modifiersReleased & bit != 0 {
            postModifier(bit: bit, pressed: false, modifiers: [])
        }
        scrollRemainder = (0, 0)
    }

    private func postMouse(_ moved: MacPointerMove) {
        let type: CGEventType
        let button: CGMouseButton
        switch moved.kind {
        case .moved:
            type = .mouseMoved
            button = .left
        case .leftDragged:
            type = .leftMouseDragged
            button = .left
        case .rightDragged:
            type = .rightMouseDragged
            button = .right
        case .otherDragged:
            type = .otherMouseDragged
            button = .center
        }
        guard let event = CGEvent(
            mouseEventSource: nil, mouseType: type, mouseCursorPosition: moved.position, mouseButton: button)
        else { return }
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(moved.deltaX))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(moved.deltaY))
        event.setIntegerValueField(.mouseEventClickState, value: Int64(max(clicks.currentCount, 1)))
        if moved.kind == .otherDragged {
            event.setIntegerValueField(.mouseEventButtonNumber, value: Self.otherButtonNumber(held.buttons))
        }
        event.post(tap: .cghidEventTap)
    }

    private func postButton(_ change: ButtonChange) {
        let type: CGEventType
        let button: CGMouseButton
        switch change.button {
        case .left:
            type = change.pressed ? .leftMouseDown : .leftMouseUp
            button = .left
        case .right:
            type = change.pressed ? .rightMouseDown : .rightMouseUp
            button = .right
        default:
            type = change.pressed ? .otherMouseDown : .otherMouseUp
            button = .center
        }
        let count: Int
        if change.pressed {
            clicks.interval = NSEvent.doubleClickInterval
            count = clicks.register(
                button: change.button, at: ProcessInfo.processInfo.systemUptime, position: remote.position)
        } else {
            count = max(clicks.currentCount, 1)
        }
        guard let event = CGEvent(
            mouseEventSource: nil, mouseType: type, mouseCursorPosition: remote.position, mouseButton: button)
        else { return }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        if change.button != .left, change.button != .right {
            event.setIntegerValueField(
                .mouseEventButtonNumber, value: MacPostedButton.number(for: change.button))
        }
        event.post(tap: .cghidEventTap)
    }

    private func postScroll(vertical: Int, horizontal: Int) {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
            wheel1: Int32(vertical), wheel2: Int32(horizontal), wheel3: 0)
        else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(vertical))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(horizontal))
        event.post(tap: .cghidEventTap)
    }

    private func postKey(usage: UInt8, pressed: Bool, modifiers: MacPostedKeyFlags, repeat isRepeat: Bool) {
        if usage == 0x39 {
            if pressed { Self.toggleCapsLock() }
            return
        }
        guard let code = MacKeyMap.keyCode(forUsage: usage, isISO: isISO) else { return }
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: pressed)
        else { return }
        let inherent = MacPostedKeyFlags.inherent(forKeyCode: code)
        event.flags = Self.eventFlags(MacPostedKeyFlags.merge(inherent: inherent, modifiers: modifiers))
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        event.post(tap: .cghidEventTap)
    }

    private func postModifier(bit: UInt8, pressed: Bool, modifiers: MacPostedKeyFlags) {
        let usage: UInt8
        switch bit {
        case 0x01: usage = 0xE0
        case 0x02: usage = 0xE1
        case 0x04: usage = 0xE2
        case 0x08: usage = 0xE3
        case 0x10: usage = 0xE4
        case 0x20: usage = 0xE5
        case 0x40: usage = 0xE6
        case 0x80: usage = 0xE7
        default: return
        }
        guard let code = MacKeyMap.keyCode(forUsage: usage, isISO: isISO) else { return }
        postModifierKey(code: code, pressed: pressed, modifiers: modifiers)
    }

    private func postModifierKey(code: UInt16, pressed: Bool, modifiers: MacPostedKeyFlags) {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: pressed)
        else { return }
        event.type = .flagsChanged
        event.flags = Self.eventFlags(modifiers)
        event.post(tap: .cghidEventTap)
    }

    private func startRepeat(usage: UInt8) {
        stopRepeat()
        repeatingUsage = usage
        keyHeldSince = ProcessInfo.processInfo.systemUptime
        lastRepeatAt = keyHeldSince
        let delay = NSEvent.keyRepeatDelay
        guard delay > 0 else { return }
        repeatTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fireRepeat() }
        }
    }

    private func fireRepeat() {
        guard let usage = repeatingUsage else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let clock = KeyRepeatClock(delay: NSEvent.keyRepeatDelay, interval: NSEvent.keyRepeatInterval)
        if clock.shouldFire(heldFor: now - keyHeldSince, sinceLastFire: now - lastRepeatAt) {
            let modifiers = Self.postedModifiers(MacKeyMap.modifierFlags(fromHID: held.keys.first ?? 0))
            postKey(usage: usage, pressed: true, modifiers: modifiers, repeat: true)
            lastRepeatAt = now
        }
        let interval = NSEvent.keyRepeatInterval
        guard interval > 0 else { return }
        repeatTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fireRepeat() }
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        repeatingUsage = nil
    }

    /// Caps Lock posted as flagsChanged does not change the lock. IOHIDSetModifierLockState
    /// talks to IOHIDSystem and does not need Input Monitoring; Crosspad already has Accessibility
    /// for posting the other events. If the HID system cannot be opened, the lock stays as it was.
    private static func toggleCapsLock() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return }
        var connect: io_connect_t = 0
        let opened = IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect)
        IOObjectRelease(service)
        guard opened == KERN_SUCCESS else { return }
        var locked = false
        IOHIDGetModifierLockState(connect, Int32(kIOHIDCapsLockState), &locked)
        IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), !locked)
        IOServiceClose(connect)
    }

    private static let modifierBits: [UInt8] = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80]

    private static func postedModifiers(_ modifiers: MacModifiers) -> MacPostedKeyFlags {
        var flags: MacPostedKeyFlags = []
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }

    private static func eventFlags(_ flags: MacPostedKeyFlags) -> CGEventFlags {
        var event: CGEventFlags = []
        if flags.contains(.shift) { event.insert(.maskShift) }
        if flags.contains(.control) { event.insert(.maskControl) }
        if flags.contains(.option) { event.insert(.maskAlternate) }
        if flags.contains(.command) { event.insert(.maskCommand) }
        if flags.contains(.numericPad) { event.insert(.maskNumericPad) }
        if flags.contains(.function) { event.insert(.maskSecondaryFn) }
        return event
    }

    private static func otherButtonNumber(_ buttons: MouseButtons) -> Int64 {
        if buttons.contains(.back) { return 3 }
        if buttons.contains(.forward) { return 4 }
        return 2
    }

    private static func displayBounds() -> [CGRect] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let rects = ids.prefix(Int(count)).map(CGDisplayBounds)
        return rects.isEmpty ? [CGDisplayBounds(CGMainDisplayID())] : Array(rects)
    }
}
