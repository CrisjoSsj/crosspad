import AppKit
import Carbon.HIToolbox
import CoreGraphics
import CrosspadCore

@MainActor
protocol InputTapDelegate: AnyObject {
    func tapSawMacMotion(location: CGPoint, deltaX: Double)
    func tapForwardMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons)
    func tapForwardPixelScroll(vertical: Double, horizontal: Double)
    func tapForwardKeyboard(_ report: [UInt8])
    func tapForwardKeyPress(_ usage: UInt8, modifiers: MacModifiers)
    func tapForwardKeyRelease(_ usage: UInt8, modifiers: MacModifiers)
    func tapForwardModifiers(_ modifiers: MacModifiers)
    func tapForwardTouchpad(_ report: [UInt8])
    func tapTypeText(_ text: String)
    func tapTabletGesture(_ command: HelperCommand)
    func tapEmergencyRelease()
    func tapWasDisabledBySystem()
}

/// Session event tap: watches the Mac edge while local, and swallows and forwards input while remote.
@MainActor
final class InputTap {
    weak var delegate: InputTapDelegate?

    var forwarding = false {
        didSet {
            if !forwarding {
                buttons = []
                scrollRemainder = (0, 0)
                scaler.factor = speed.factor
                textKeys = []
                translator.reset()
                // Returning to the Mac mid-scroll must not leave virtual fingers on the tablet's pad.
                for report in touchpadScroll.handle(phase: .ended, dx: 0, dy: 0, momentum: false, micros: 0) {
                    delegate?.tapForwardTouchpad(report)
                }
            }
        }
    }

    var speed: PointerSpeed = .standard {
        didSet { scaler.factor = speed.factor }
    }

    /// False over USB: printable keys then go as HID keys, since there is no text injection.
    var typesText = true
    /// True on the helper Wi-Fi link: ¡ and ¿ go as text. scrcpy still types those two as Spanish keys.
    var typesEveryCharacter = false
    /// True for the PC: letters, digits and space go as keys, so they can be held.
    var keepsPlainKeys = false
    /// True when the connection has a virtual touchpad: trackpad scrolling then goes there.
    var usesTouchpadScroll = false

    /// Mac scroll points to touchpad units (40 units per mm); tuned so a swipe feels like on the Mac.
    private static let touchpadUnitsPerPoint = 2.0
    private var touchpadScroll = TwoFingerScroll(unitsPerPoint: InputTap.touchpadUnitsPerPoint)

    /// True while a Mac mouse button is down, so a window drag to the edge does not cross.
    var buttonsHeld: Bool { !buttons.isEmpty }

    private static let escapeKeyCode: Int64 = 53
    private static let capsLockKeyCode: Int64 = 57
    private static let hidCapsLock: UInt8 = 0x39
    /// Trackpad gesture events (rotate, begin/end gesture, gesture, magnify, swipe, smart magnify,
    /// pressure). Swallowed while on the tablet so Mission Control and Spaces do not react.
    private static let gestureEventTypes: [UInt32] = [18, 19, 20, 29, 30, 31, 32, 34]
    /// Trackpad scrolling arrives in points; this many points make one wheel notch on the tablet.
    private static let pointsPerWheelTick = 24.0

    private var port: CFMachPort?
    private var buttons: MouseButtons = []
    private var scrollRemainder = (vertical: 0.0, horizontal: 0.0)
    private var scaler = MotionScaler(factor: PointerSpeed.standard.factor)
    private let translator = MacKeyTranslator()
    /// Keys whose press was typed as text, so their release sends nothing to the tablet.
    private var textKeys: Set<Int64> = []
    /// ISO keyboards (most Spanish ones) swap two key codes; read once at launch.
    private let isISO = KBGetLayoutType(Int16(LMGetKbdType())) == kKeyboardISO

    /// Fails when Crosspad lacks the Accessibility permission.
    func install() -> Bool {
        guard port == nil else { return true }
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .scrollWheel, .keyDown, .keyUp, .flagsChanged,
        ]
        let mask = (types.map(\.rawValue) + Self.gestureEventTypes)
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: inputTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        return true
    }

    /// Returns true when the event must not reach the Mac.
    fileprivate func handle(_ event: TapEvent) -> Bool {
        let type = event.type
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            delegate?.tapWasDisabledBySystem()
            return false
        }
        // Track Mac buttons even while local: crossing must see a drag in progress.
        switch type {
        case .leftMouseDown: buttons.insert(.left)
        case .leftMouseUp: buttons.remove(.left)
        case .rightMouseDown: buttons.insert(.right)
        case .rightMouseUp: buttons.remove(.right)
        case .otherMouseDown: buttons.insert(Self.otherButton(event.buttonNumber))
        case .otherMouseUp: buttons.remove(Self.otherButton(event.buttonNumber))
        default: break
        }
        guard forwarding else {
            if Self.isMotion(type) {
                delegate?.tapSawMacMotion(location: event.location, deltaX: Double(event.deltaX))
            }
            // Another computer may be controlling this Mac: the shortcut sends it home too.
            if type == .keyDown, Self.isEmergency(event) {
                delegate?.tapEmergencyRelease()
            }
            return false
        }
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let moved = scaler.scale(dx: event.deltaX, dy: event.deltaY)
            if moved.dx != 0 || moved.dy != 0 {
                forward(dx: moved.dx, dy: moved.dy)
            }
        case .leftMouseDown: setButton(.left, pressed: true)
        case .leftMouseUp: setButton(.left, pressed: false)
        case .rightMouseDown: setButton(.right, pressed: true)
        case .rightMouseUp: setButton(.right, pressed: false)
        case .otherMouseDown, .otherMouseUp:
            setButton(Self.otherButton(event.buttonNumber), pressed: type == .otherMouseDown)
        case .scrollWheel:
            scroll(event)
        case .keyDown:
            if Self.isEmergency(event) {
                delegate?.tapEmergencyRelease()
            } else {
                keyDown(event)
            }
        case .keyUp:
            keyUp(event)
        case .flagsChanged:
            if event.keyCode != Self.capsLockKeyCode {
                delegate?.tapForwardModifiers(Self.modifiers(event.flags))
            } else if !typesText {
                // With HID keys the device applies Caps Lock itself; macOS reports only the toggle.
                let modifiers = Self.modifiers(event.flags)
                delegate?.tapForwardKeyPress(Self.hidCapsLock, modifiers: modifiers)
                delegate?.tapForwardKeyRelease(Self.hidCapsLock, modifiers: modifiers)
            }
            // With text typing, Caps Lock is applied on the Mac when the characters are produced.
        default:
            // Trackpad gestures are swallowed so the Mac does not react while the tablet has the input;
            // a finished three-finger swipe switches apps or shows all apps on the tablet instead.
            if type.rawValue == AppSwitchSwipe.cgEventType, event.gestureHIDType == AppSwitchSwipe.dockSwipeHIDType,
               let command = AppSwitchSwipe.gesture(
                   motion: event.swipeMotion, phase: event.swipePhase, progress: event.swipeProgress) {
                delegate?.tapTabletGesture(command)
            }
        }
        return true
    }

    /// Printable keys are typed as the characters the Mac's layout gives; the rest go as HID keys.
    private func keyDown(_ event: TapEvent) {
        let modifiers = Self.modifiers(event.flags)
        if typesText, TypedKey.typesText(with: modifiers),
           let output = translator.translate(keyCode: UInt16(truncatingIfNeeded: event.keyCode), flags: event.flags) {
            switch TypedKey.classify(output: output.text, deadKeyPending: output.deadKeyPending) {
            case let .text(text) where !staysAsKey(text, event: event, modifiers: modifiers):
                textKeys.insert(event.keyCode)
                type(text, modifiers: modifiers)
                return
            case .deadKey:
                textKeys.insert(event.keyCode)
                return
            case .text:
                break
            case .notText:
                translator.reset()
            }
        } else {
            translator.reset()
        }
        // Android repeats a held HID key by itself, so macOS auto-repeat is not forwarded.
        guard !event.isAutorepeat, let usage = usage(of: event) else { return }
        delegate?.tapForwardKeyPress(usage, modifiers: modifiers)
    }

    private func staysAsKey(_ text: String, event: TapEvent, modifiers: MacModifiers) -> Bool {
        guard keepsPlainKeys, let usage = usage(of: event) else { return false }
        return PCText.goesAsKey(text, usage: usage, modifiers: modifiers)
    }

    private func keyUp(_ event: TapEvent) {
        if textKeys.remove(event.keyCode) != nil {
            return
        }
        if let usage = usage(of: event) {
            delegate?.tapForwardKeyRelease(usage, modifiers: Self.modifiers(event.flags))
        }
    }

    private func type(_ text: String, modifiers: MacModifiers) {
        var pending = ""
        for character in text {
            guard let key = AndroidSpanishLayout.key(
                for: character, typingEveryCharacterAsText: typesEveryCharacter)
            else {
                pending.append(character)
                continue
            }
            if !pending.isEmpty {
                delegate?.tapTypeText(pending)
                pending = ""
            }
            delegate?.tapForwardKeyPress(key.usage, modifiers: key.shift ? [.shift] : [])
            delegate?.tapForwardKeyRelease(key.usage, modifiers: modifiers)
        }
        if !pending.isEmpty {
            delegate?.tapTypeText(pending)
        }
    }

    private func forward(dx: Int, dy: Int, wheel: Int = 0, pan: Int = 0) {
        delegate?.tapForwardMouse(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
    }

    private func setButton(_ button: MouseButtons, pressed: Bool) {
        if pressed {
            buttons.insert(button)
        } else {
            buttons.remove(button)
        }
        forward(dx: 0, dy: 0)
    }

    private func scroll(_ event: TapEvent) {
        if usesTouchpadScroll, event.scrollIsContinuous {
            let reports = touchpadScroll.handle(
                phase: event.scrollPhase, dx: event.scrollPoints.horizontal, dy: event.scrollPoints.vertical,
                momentum: event.scrollIsMomentum, micros: clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000)
            reports.forEach { delegate?.tapForwardTouchpad($0) }
            return
        }
        let vertical: Int
        let horizontal: Int
        if event.scrollIsContinuous {
            // The PC turns pixels into 1/120 of a notch; the tablet still gets whole ticks below.
            delegate?.tapForwardPixelScroll(
                vertical: event.scrollPoints.vertical, horizontal: event.scrollPoints.horizontal)
            scrollRemainder.vertical += event.scrollPoints.vertical
            scrollRemainder.horizontal += event.scrollPoints.horizontal
            vertical = Int(scrollRemainder.vertical / Self.pointsPerWheelTick)
            horizontal = Int(scrollRemainder.horizontal / Self.pointsPerWheelTick)
            scrollRemainder.vertical -= Double(vertical) * Self.pointsPerWheelTick
            scrollRemainder.horizontal -= Double(horizontal) * Self.pointsPerWheelTick
        } else {
            vertical = event.scrollLines.vertical
            horizontal = event.scrollLines.horizontal
            delegate?.tapForwardPixelScroll(
                vertical: PCScroll.pixels(forWheelLines: vertical),
                horizontal: PCScroll.pixels(forWheelLines: horizontal))
        }
        guard vertical != 0 || horizontal != 0 else { return }
        // macOS reports leftward content motion as positive; HID pan is positive to the right.
        forward(dx: 0, dy: 0, wheel: vertical, pan: -horizontal)
    }

    private func usage(of event: TapEvent) -> UInt8? {
        MacKeyMap.usage(forKeyCode: UInt16(truncatingIfNeeded: event.keyCode), isISO: isISO)
    }

    private static func modifiers(_ flags: CGEventFlags) -> MacModifiers {
        var modifiers: MacModifiers = []
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        if flags.contains(.maskSecondaryFn) { modifiers.insert(.function) }
        return modifiers
    }

    private static func isEmergency(_ event: TapEvent) -> Bool {
        event.keyCode == escapeKeyCode && event.flags.contains([.maskControl, .maskAlternate])
    }

    private static func isMotion(_ type: CGEventType) -> Bool {
        type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged
    }

    private static func otherButton(_ number: Int64) -> MouseButtons {
        switch number {
        case 2: .middle
        case 3: .back
        case 4: .forward
        default: []
        }
    }
}

private func inputTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<InputTap>.fromOpaque(userInfo).takeUnretainedValue()
    let snapshot = TapEvent(type: type, event: event)
    // The tap's run loop source is on the main run loop, so this runs on the main thread.
    let swallow = MainActor.assumeIsolated { tap.handle(snapshot) }
    return swallow ? nil : Unmanaged.passUnretained(event)
}

/// The fields Crosspad reads from a CGEvent, copied so they can cross into main-actor code.
struct TapEvent: Sendable {
    let type: CGEventType
    let location: CGPoint
    let deltaX: Int
    let deltaY: Int
    let buttonNumber: Int64
    let keyCode: Int64
    let isAutorepeat: Bool
    let flags: CGEventFlags
    let scrollIsContinuous: Bool
    let scrollPoints: (vertical: Double, horizontal: Double)
    let scrollLines: (vertical: Int, horizontal: Int)
    let scrollPhase: ScrollPhase
    let scrollIsMomentum: Bool
    let gestureHIDType: Int64
    let swipeMotion: Int64
    let swipePhase: Int64
    let swipeProgress: Double

    init(type: CGEventType, event: CGEvent) {
        self.type = type
        location = event.location
        deltaX = Int(event.getIntegerValueField(.mouseEventDeltaX))
        deltaY = Int(event.getIntegerValueField(.mouseEventDeltaY))
        buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
        keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        flags = event.flags
        scrollIsContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        scrollPoints = (
            event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1),
            event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2))
        scrollLines = (
            Int(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
            Int(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)))
        scrollPhase = switch event.getIntegerValueField(.scrollWheelEventScrollPhase) {
        case 1: .began
        case 2: .changed
        case 4: .ended
        case 8: .cancelled
        case 128: .mayBegin
        default: .none
        }
        scrollIsMomentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
        // Private gesture fields; CGEventField(rawValue:) accepts any field number.
        func field(_ number: UInt32) -> CGEventField { CGEventField(rawValue: number)! }
        gestureHIDType = event.getIntegerValueField(field(AppSwitchSwipe.hidTypeField))
        swipeMotion = event.getIntegerValueField(field(AppSwitchSwipe.motionField))
        swipePhase = event.getIntegerValueField(field(AppSwitchSwipe.phaseField))
        swipeProgress = event.getDoubleValueField(field(AppSwitchSwipe.progressField))
    }
}
