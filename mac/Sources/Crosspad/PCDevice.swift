import CoreGraphics
import CrosspadArrange
import CrosspadCore

/// The Windows laptop: one `SharedDevice` over `PCLink`. The session decides every frame.
/// It works both ways: this Mac's cursor goes to the laptop, or the laptop's input comes here.
@MainActor
final class PCDevice: SharedDevice {
    private static let drawnSize = CGSize(width: 1440, height: 900)

    let id = MacCrossing.pcID
    /// Windows reads keys with its own layout, so symbols go as text when the laptop can type them.
    private(set) var typesText = false
    let typesEveryCharacter = true
    let keepsPlainKeys = true
    let usesTouchpadScroll = false

    private let link: PCLink
    private let preferences: Preferences
    private let input: any MacInputApplying
    private weak var host: (any SharedDeviceHost)?
    private var linkState: PCLinkState = .stopped
    private var main: PCComputer = .mac
    private var keyboard = WindowsKeyboard()
    private var scroll = PCScroll()
    private var lastButtons: UInt8?
    private var crossingHeight: UInt16 = 0
    /// This Mac's cursor is on the laptop.
    private var hasMacCursor = false
    /// The laptop's mouse and keyboard are being used on this Mac.
    private var controlsMac = false

    var isPaired: Bool { preferences.pcIsPaired }
    var isConnected: Bool { linkState == .connected }
    var name: String { PCArrangementStatus.name(preferences.pcName ?? "") }
    var placement: DevicePlacement { preferences.pcPlacement }

    var arrangedDevice: ArrangedDevice {
        ArrangedDevice(id: id, size: Self.drawnSize, placement: placement)
    }

    var arrangementRow: ArrangementDevice {
        ArrangementDevice(
            id: id, name: name, status: shortStatus, isConnected: isConnected, symbol: "laptopcomputer")
    }

    /// The line under the laptop's name in the menu. A problem says what to do about it.
    var menuDetail: String { problemText ?? shortStatus }

    var menuStatus: DeviceMenuStatus {
        DeviceMenuStatus(
            id: id,
            hasCursor: hasMacCursor || controlsMac,
            usingText: controlsMac
                ? "\(name) controla esta Mac · Control+Opción+Esc para recuperarla"
                : "Usando \(name) · Control+Opción+Esc para volver",
            problemText: problemText,
            waitingText: isConnected || linkState == .stopped ? nil : "Buscando \(name)…",
            readyEdge: isConnected && main == .mac ? (placement.side == .right ? "derecho" : "izquierdo") : nil)
    }

    private var shortStatus: String {
        PCArrangementStatus.text(sharingOn: preferences.isEnabled, connected: isConnected, main: main)
    }

    private var problemText: String? {
        if case .attention(let text) = linkState { return text }
        return nil
    }

    init(preferences: Preferences, link: PCLink, input: any MacInputApplying) {
        self.preferences = preferences
        self.link = link
        self.input = input
        input.onPushedOut = { [weak self] height in
            self?.link.handle(.macCursorPushedOut(height: PCWire.height(height), buttonHeld: false))
        }
    }

    func attach(host: any SharedDeviceHost) {
        self.host = host
    }

    // MARK: Link

    /// Until a laptop is paired, or while Crosspad is off, the link costs nothing.
    func startIfNeeded() {
        guard isPaired, preferences.isEnabled else { return }
        link.allowPCControl(preferences.pcAllowsControl)
        link.setMacEdge(placement.side)
        link.start()
    }

    func shutdown() {
        link.stop()
    }

    func setSharingEnabled(_ enabled: Bool) {
        if enabled {
            startIfNeeded()
        } else {
            link.handle(.turnedOff)
            link.stop()
        }
    }

    func notePaired(name: String) {
        preferences.pcIsPaired = true
        preferences.pcName = name
        link.allowPCControl(preferences.pcAllowsControl)
        // Kept from now on, so moving the tablet later does not move the laptop too.
        applyPlacement(placement)
    }

    func forget() {
        preferences.pcIsPaired = false
        preferences.pcAllowsControl = false
        main = .mac
        link.allowPCControl(false)
        link.forget()
    }

    func allowControl(_ allowed: Bool) {
        preferences.pcAllowsControl = allowed
        link.allowPCControl(allowed)
    }

    func noteLink(_ state: PCLinkState) {
        linkState = state
        if !isConnected, hasMacCursor || controlsMac {
            // The session normally did this already. Without a link, the emergency shortcut could not.
            input.releaseAll()
            release(height: nil)
        }
        host?.deviceDidChange(self)
    }

    func noteTypesText(_ typesText: Bool) {
        self.typesText = typesText
    }

    func noteMain(_ computer: PCComputer) {
        guard main != computer else { return }
        main = computer
        host?.deviceDidChange(self)
    }

    var mainComputer: PCComputer { main }

    /// What ENTERED tells the laptop, so its long push back is longer than everything it can cross here.
    func setDesktop(displays: [CGRect], devicesBeyond: [CGRect]) {
        link.setDesktopWidth(UInt16(clamping: PCDesktop.width(displays: displays, devices: devicesBeyond)))
    }

    func setMacLocked(_ locked: Bool) {
        link.setMacLocked(locked)
    }

    func applyPlacement(_ placement: DevicePlacement) {
        if placement.side != self.placement.side {
            link.handle(.emergencyRelease)
        }
        preferences.pcPlacement = placement
        link.setMacEdge(placement.side)
        host?.deviceDidChange(self)
    }

    // MARK: This Mac's input, going to the laptop

    func canTakeCursor(on side: TabletSide, at height: Double) -> Bool {
        isConnected && main == .mac && side == placement.side
    }

    func takeCursor(on side: TabletSide, at height: Double) {
        crossingHeight = PCWire.height(height)
        link.handle(.macPointerPushedEdge(height: crossingHeight))
    }

    /// Wheel and pan are ignored: scrolling arrives in points, and counting both would double it.
    func receiveMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        if dx != 0 || dy != 0 {
            link.handle(.pointerMoved(dx: dx, buttonHeld: !buttons.isEmpty))
            link.handle(.macInput(.move(dx: Int16(clamping: dx), dy: Int16(clamping: dy))))
        }
        let mask = PCWire.buttons(buttons)
        if mask != lastButtons {
            lastButtons = mask
            link.handle(.macInput(.buttons(mask)))
        }
    }

    func receivePixelScroll(vertical: Double, horizontal: Double) {
        let delta = scroll.add(macVertical: vertical, macHorizontal: horizontal)
        guard delta.vertical != 0 || delta.horizontal != 0 else { return }
        link.handle(.macInput(.scroll(vertical: delta.vertical, horizontal: delta.horizontal)))
    }

    func receiveKeyboard(_ report: [UInt8]) {
        link.handle(.macInput(.keys(report)))
    }

    func receiveText(_ text: String) {
        for chunk in PCText.chunks(text) {
            link.handle(.macInput(.text(chunk)))
        }
    }

    func pressKey(_ usage: UInt8, modifiers: MacModifiers) -> [[UInt8]] {
        keyboard.press(usage, modifiers: modifiers)
    }

    func releaseKey(_ usage: UInt8, modifiers: MacModifiers) -> [[UInt8]] {
        keyboard.release(usage, modifiers: modifiers)
    }

    func setKeyModifiers(_ modifiers: MacModifiers) -> [[UInt8]] {
        keyboard.setModifiers(modifiers)
    }

    func emergencyRelease() {
        link.handle(.emergencyRelease)
    }

    // MARK: What the session decided

    func handle(action: PCSessionAction) {
        switch action {
        case .captureMac:
            capture()
        case .releaseMac(let height):
            release(height: height.map(PCWire.fraction))
        case .parkMacPointer(let edge, let height):
            controlsMac = true
            // A tablet that still had this Mac's cursor would swallow everything the laptop sends.
            host?.bringCursorHome()
            input.placeCursor(edge: edge, height: PCWire.fraction(height))
            host?.deviceStatusChanged(self)
        case .releaseHeldInput:
            input.releaseAll()
        case .applyMove(let dx, let dy):
            input.applyMove(dx: Int(dx), dy: Int(dy))
        case .applyButtons(let mask):
            input.applyButtons(MouseButtons(rawValue: mask))
        case .applyScroll(let vertical, let horizontal):
            input.applyScroll(vertical: Int(vertical), horizontal: Int(horizontal))
        case .applyKeys(let report):
            input.applyKeys(report)
        case .send, .startLink, .stopLink, .endSession:
            break // The link itself carries these out.
        }
    }

    private func capture() {
        lastButtons = nil
        keyboard = WindowsKeyboard()
        scroll = PCScroll()
        guard host?.deviceWantsCursor(self, on: placement.side, at: PCWire.fraction(crossingHeight)) == true else {
            // Something else took the cursor first, so the laptop must not wait for it.
            link.handle(.emergencyRelease)
            return
        }
        hasMacCursor = true
        host?.deviceStatusChanged(self)
    }

    private func release(height: Double?) {
        if controlsMac {
            controlsMac = false
            // The laptop may have been using the tablet through this Mac.
            host?.bringCursorHome()
        }
        if hasMacCursor {
            hasMacCursor = false
            host?.stopForwarding(self)
            host?.deviceGaveCursorBack(self, at: height)
        }
        host?.deviceStatusChanged(self)
    }
}
