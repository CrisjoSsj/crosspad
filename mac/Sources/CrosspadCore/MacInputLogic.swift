import CoreGraphics
import Foundation

public enum MacPointerKind: Equatable, Sendable {
    case moved
    case leftDragged
    case rightDragged
    case otherDragged
}

public struct MacPointerMove: Equatable, Sendable {
    public var position: CGPoint
    public var deltaX: Int
    public var deltaY: Int
    public var kind: MacPointerKind

    public init(position: CGPoint, deltaX: Int, deltaY: Int, kind: MacPointerKind) {
        self.position = position
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.kind = kind
    }
}

/// Pointer position kept inside a real display. Deltas stay as requested so a frozen cursor still moves the remote side.
public struct MacPointerState: Sendable {
    public var position: CGPoint
    public var displays: [CGRect]

    public init(position: CGPoint, displays: [CGRect]) {
        self.position = position
        self.displays = displays
    }

    public mutating func move(dx: Int, dy: Int, buttons: MouseButtons) -> MacPointerMove {
        let next = CGPoint(x: position.x + CGFloat(dx), y: position.y + CGFloat(dy))
        position = Self.clamp(next, to: displays)
        return MacPointerMove(position: position, deltaX: dx, deltaY: dy, kind: Self.kind(for: buttons))
    }

    public static func clamp(_ point: CGPoint, to displays: [CGRect]) -> CGPoint {
        guard !displays.isEmpty else { return point }
        if displays.contains(where: { contains($0, point) }) {
            return point
        }
        let nearest = displays.min { distance(point, to: $0) < distance(point, to: $1) } ?? displays[0]
        return CGPoint(
            x: min(max(point.x, nearest.minX), nearest.maxX - 1),
            y: min(max(point.y, nearest.minY), nearest.maxY - 1))
    }

    static func kind(for buttons: MouseButtons) -> MacPointerKind {
        if buttons.contains(.left) { return .leftDragged }
        if buttons.contains(.right) { return .rightDragged }
        if !buttons.isEmpty { return .otherDragged }
        return .moved
    }

    private static func contains(_ display: CGRect, _ point: CGPoint) -> Bool {
        point.x >= display.minX && point.x <= display.maxX
            && point.y >= display.minY && point.y < display.maxY
    }

    private static func distance(_ point: CGPoint, to display: CGRect) -> CGFloat {
        let clamped = CGPoint(
            x: min(max(point.x, display.minX), display.maxX),
            y: min(max(point.y, display.minY), display.maxY))
        let dx = point.x - clamped.x
        let dy = point.y - clamped.y
        return dx * dx + dy * dy
    }
}

public struct ClickCounter: Sendable {
    public var interval: TimeInterval
    public var distance: Double
    private var lastButton: MouseButtons = []
    private var lastTime: TimeInterval = 0
    private var lastPosition = CGPoint.zero
    private var count = 0

    public init(interval: TimeInterval, distance: Double) {
        self.interval = interval
        self.distance = distance
    }

    public mutating func register(button: MouseButtons, at time: TimeInterval, position: CGPoint) -> Int {
        let dx = Double(position.x - lastPosition.x)
        let dy = Double(position.y - lastPosition.y)
        let close = (dx * dx + dy * dy).squareRoot() <= distance
        if button == lastButton, time - lastTime <= interval, close {
            count = min(count + 1, 3)
        } else {
            count = 1
        }
        lastButton = button
        lastTime = time
        lastPosition = position
        return count
    }

    /// Count of the click in progress, used again on mouse-up and on drags.
    public var currentCount: Int { count }
}

/// Remote pointer on this Mac: frozen while another device has the cursor, resynced after a pause.
public struct MacRemotePointer: Sendable {
    public static let staleAfter: TimeInterval = 0.1

    public struct Outcome: Equatable, Sendable {
        public var move: MacPointerMove
        public var exit: MacEdgeCrossing?
    }

    public private(set) var position: CGPoint
    public var displays: [CGRect]
    private var pointer: MacPointerState
    private var cursorAway = false
    private var lastRemoteMoveAt: TimeInterval?

    public init(position: CGPoint, displays: [CGRect]) {
        self.position = position
        self.displays = displays
        pointer = MacPointerState(position: position, displays: displays)
    }

    public mutating func cursorLeft(frozenAt place: CGPoint) {
        cursorAway = true
        position = place
        pointer.position = place
        lastRemoteMoveAt = nil
    }

    public mutating func cursorCameHome(realPosition: CGPoint) {
        cursorAway = false
        pointer.displays = displays
        position = MacPointerState.clamp(realPosition, to: displays)
        pointer.position = position
        lastRemoteMoveAt = nil
    }

    public mutating func displaysChanged(_ displays: [CGRect]) {
        self.displays = displays
        pointer.displays = displays
        if !cursorAway {
            position = MacPointerState.clamp(position, to: displays)
            pointer.position = position
        }
    }

    /// True when the next home move must start from the real cursor, not from the stored position.
    public func shouldReadRealPosition(now: TimeInterval) -> Bool {
        if cursorAway { return false }
        guard let lastRemoteMoveAt else { return true }
        return now - lastRemoteMoveAt > Self.staleAfter
    }

    public mutating func applyMove(
        dx: Int, dy: Int, buttons: MouseButtons, now: TimeInterval, realPosition: CGPoint
    ) -> Outcome {
        pointer.displays = displays
        if cursorAway {
            let kind = MacPointerState.kind(for: buttons)
            return Outcome(
                move: MacPointerMove(position: position, deltaX: dx, deltaY: dy, kind: kind),
                exit: nil)
        }
        if lastRemoteMoveAt == nil || now - lastRemoteMoveAt! > Self.staleAfter {
            position = MacPointerState.clamp(realPosition, to: displays)
            pointer.position = position
        }
        lastRemoteMoveAt = now
        let moved = pointer.move(dx: dx, dy: dy, buttons: buttons)
        position = moved.position
        let exit = MacCursorExit.pushedOut(
            edge: MacEdge(displays: displays), location: moved.position,
            deltaX: Double(dx), buttons: buttons)
        return Outcome(move: moved, exit: exit)
    }
}

public enum MacPostedButton {
    public static func number(for button: MouseButtons) -> Int64 {
        switch button {
        case .left: 0
        case .right: 1
        case .middle: 2
        case .back: 3
        case .forward: 4
        default: 2
        }
    }
}

public struct MacPostedKeyFlags: OptionSet, Sendable, Equatable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let shift = MacPostedKeyFlags(rawValue: 1 << 0)
    public static let control = MacPostedKeyFlags(rawValue: 1 << 1)
    public static let option = MacPostedKeyFlags(rawValue: 1 << 2)
    public static let command = MacPostedKeyFlags(rawValue: 1 << 3)
    public static let numericPad = MacPostedKeyFlags(rawValue: 1 << 4)
    public static let function = MacPostedKeyFlags(rawValue: 1 << 5)

    /// Flags arrows, navigation, function and keypad keys carry even with no modifier held.
    public static func inherent(forKeyCode keyCode: UInt16) -> MacPostedKeyFlags {
        var flags: MacPostedKeyFlags = []
        if functionKeyCodes.contains(keyCode) { flags.insert(.function) }
        if numericPadKeyCodes.contains(keyCode) { flags.insert(.numericPad) }
        return flags
    }

    public static func merge(inherent: MacPostedKeyFlags, modifiers: MacPostedKeyFlags) -> MacPostedKeyFlags {
        inherent.union(modifiers)
    }

    private static let functionKeyCodes: Set<UInt16> = [
        0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, // F1–F12
        0x69, 0x6B, 0x71, // F13–F15
        0x7B, 0x7C, 0x7D, 0x7E, // arrows
        0x73, 0x77, 0x74, 0x79, 0x75, // Home, End, Page Up, Page Down, Forward Delete
        0x72, // Help
    ]

    private static let numericPadKeyCodes: Set<UInt16> = [
        0x7B, 0x7C, 0x7D, 0x7E, // arrows also carry the numeric-pad flag
        0x41, 0x43, 0x45, 0x47, 0x4B, 0x4C, 0x4E, 0x51,
        0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5B, 0x5C,
    ]
}

public struct ButtonChange: Equatable, Sendable {
    public var button: MouseButtons
    public var pressed: Bool

    public init(button: MouseButtons, pressed: Bool) {
        self.button = button
        self.pressed = pressed
    }
}

public enum ButtonDiff {
    public static func changes(from previous: MouseButtons, to next: MouseButtons) -> [ButtonChange] {
        let order: [MouseButtons] = [.left, .right, .middle, .back, .forward]
        return order.compactMap { button in
            let was = previous.contains(button)
            let now = next.contains(button)
            guard was != now else { return nil }
            return ButtonChange(button: button, pressed: now)
        }
    }
}

public struct KeyReportChange: Equatable, Sendable {
    public var modifiersPressed: UInt8
    public var modifiersReleased: UInt8
    public var keysPressed: [UInt8]
    public var keysReleased: [UInt8]
}

public enum KeyReportDiff {
    public static func changes(from previous: [UInt8], to next: [UInt8]) -> KeyReportChange {
        let oldMods = previous.first ?? 0
        let newMods = next.first ?? 0
        let oldKeys = keys(in: previous)
        let newKeys = keys(in: next)
        return KeyReportChange(
            modifiersPressed: newMods & ~oldMods,
            modifiersReleased: oldMods & ~newMods,
            keysPressed: newKeys.filter { !oldKeys.contains($0) },
            keysReleased: oldKeys.filter { !newKeys.contains($0) })
    }

    public static func keys(in report: [UInt8]) -> [UInt8] {
        guard report.count >= 8 else { return [] }
        return report[2..<8].filter { $0 != 0 }
    }
}

/// Whole button and key state, so `releaseAll` can lift whatever is still down.
public struct MacHeldInput: Sendable {
    public var buttons: MouseButtons = []
    public var keys: [UInt8] = HIDKeyboard.releasedReport

    public init() {}

    public mutating func releaseAll() -> (buttons: [ButtonChange], keys: KeyReportChange) {
        let buttonChanges = ButtonDiff.changes(from: buttons, to: [])
        let keyChanges = KeyReportDiff.changes(from: keys, to: HIDKeyboard.releasedReport)
        buttons = []
        keys = HIDKeyboard.releasedReport
        return (buttonChanges, keyChanges)
    }
}

public enum MacScroll {
    public static let unitsPerNotch = 120
    /// Tune on the real Mac: one wheel notch in pixels. Positive protocol units mean up.
    public static let pixelsPerNotch = 50.0

    /// Converts 1/120 of a notch into pixels. The sender already applied its own natural scrolling.
    public static func pixels(units: Int, remainder: inout Double) -> Int {
        let value = Double(units) / Double(unitsPerNotch) * pixelsPerNotch + remainder
        let whole = Int(value)
        remainder = value - Double(whole)
        return whole
    }

    /// Protocol positive is right; CGEvent positive is left.
    public static func horizontalPixels(units: Int, remainder: inout Double) -> Int {
        -pixels(units: units, remainder: &remainder)
    }
}

public enum MacCursorExit {
    /// Side and height when the pointer is pushed out a free edge with no button held.
    public static func pushedOut(
        edge: MacEdge, location: CGPoint, deltaX: Double, buttons: MouseButtons
    ) -> MacEdgeCrossing? {
        guard buttons.isEmpty else { return nil }
        return edge.pushedEdge(at: location, deltaX: deltaX)
    }
}

public struct KeyRepeatClock: Sendable {
    public var delay: TimeInterval
    public var interval: TimeInterval

    public init(delay: TimeInterval, interval: TimeInterval) {
        self.delay = delay
        self.interval = interval
    }

    public func shouldFire(heldFor: TimeInterval, sinceLastFire: TimeInterval) -> Bool {
        guard delay > 0, interval > 0, heldFor >= delay else { return false }
        if sinceLastFire >= delay { return true }
        return sinceLastFire >= interval
    }
}
