import CoreGraphics
import CrosspadArrange
import CrosspadCore

/// The Windows laptop: one `SharedDevice` over `PCLink`. The session decides every frame.
@MainActor
final class PCDevice: SharedDevice {
    static let deviceID = "pc"
    static let drawnSize = CGSize(width: 1440, height: 900)

    let id = PCDevice.deviceID
    private let link: PCLink
    private let preferences: Preferences
    private let input: any MacInputApplying
    private weak var host: (any SharedDeviceHost)?
    private var scroll = PCScroll()
    private var lastButtons: UInt8?
    private var connected = false
    private var main: PCComputer = .mac
    private var crossingHeight: UInt16 = 0

    var placement: DevicePlacement { preferences.pcPlacement }

    var arrangedDevice: ArrangedDevice {
        ArrangedDevice(id: id, size: Self.drawnSize, placement: placement)
    }

    var arrangementRow: ArrangementDevice {
        ArrangementDevice(
            id: id,
            name: PCArrangementStatus.name(preferences.pcName ?? "Laptop"),
            status: PCArrangementStatus.text(connected: connected, main: main),
            isConnected: connected,
            symbol: "laptopcomputer")
    }

    var statusText: String? {
        connected ? PCArrangementStatus.text(connected: true, main: main) : "Sin conexión con la laptop"
    }

    var showsRow: Bool { PCPresence.showsRow(paired: preferences.pcIsPaired) }

    init(preferences: Preferences, link: PCLink, input: any MacInputApplying = IdleMacInput()) {
        self.preferences = preferences
        self.link = link
        self.input = input
        link.setMacEdge(preferences.pcPlacement.side)
        link.allowPCControl(preferences.pcAllowsControl)
        input.onPushedOut = { [weak self] height, held in
            self?.link.handle(.macCursorPushedOut(height: PCWire.height(height), buttonHeld: held))
        }
    }

    func attach(host: any SharedDeviceHost) {
        self.host = host
    }

    func startIfNeeded() {
        guard PCPresence.runsLink(paired: preferences.pcIsPaired, pairing: false) else { return }
        link.allowPCControl(preferences.pcAllowsControl)
        link.setMacEdge(preferences.pcPlacement.side)
        link.start()
    }

    func shutdown() {
        link.stop()
    }

    func notePaired(name: String) {
        preferences.pcIsPaired = true
        preferences.pcName = name
        if preferences.pcPlacementWasChosen == false {
            preferences.pcPlacement = DevicePlacement(
                side: PCPlacement.firstSide(tabletSide: preferences.tabletPlacement.side),
                centerY: preferences.tabletPlacement.centerY)
        }
        link.setMacEdge(preferences.pcPlacement.side)
        host?.deviceDidChange(self)
    }

    func noteForgotten() {
        preferences.pcIsPaired = false
        preferences.pcAllowsControl = false
        link.allowPCControl(false)
        link.forget()
        host?.deviceDidChange(self)
    }

    func setDesktop(displays: [CGRect], devices: [CGRect]) {
        let width = PCDesktop.width(displays: displays, devices: devices)
        link.setDesktopWidth(UInt16(clamping: width))
    }

    func allowControl(_ allowed: Bool) {
        preferences.pcAllowsControl = allowed
        link.allowPCControl(allowed)
        if allowed {
            link.chooseMain(.pc)
        }
        host?.deviceDidChange(self)
    }

    func chooseMain(_ computer: PCComputer) {
        link.chooseMain(computer)
    }

    func canTakeCursor(on side: TabletSide, at height: Double) -> Bool {
        connected && main == .mac && side == placement.side
    }

    func takeCursor(on side: TabletSide, at height: Double) {
        crossingHeight = PCWire.height(height)
        link.handle(.macPointerPushedEdge(height: crossingHeight))
    }

    func receiveMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        let held = !buttons.isEmpty
        if dx != 0 || dy != 0 {
            link.handle(.pointerMoved(dx: dx, buttonHeld: held))
            link.handle(.macInput(.move(dx: Int16(clamping: dx), dy: Int16(clamping: dy))))
        }
        let mask = PCWire.buttons(buttons)
        if mask != lastButtons {
            lastButtons = mask
            link.handle(.macInput(.buttons(mask)))
        }
        // Scroll reaches the PC only as pixels, so a trackpad swipe is not also counted as wheel ticks.
        _ = wheel
        _ = pan
    }

    func receivePixelScroll(vertical: Double, horizontal: Double, momentum: Bool) {
        let mac = PCScroll.fromMac(vertical: vertical, horizontal: horizontal)
        let delta = scroll.add(verticalPixels: mac.vertical, horizontalPixels: mac.horizontal, momentum: momentum)
        guard delta.vertical != 0 || delta.horizontal != 0 else { return }
        link.handle(.macInput(.scroll(vertical: delta.vertical, horizontal: delta.horizontal)))
    }

    func receiveKeyboard(_ report: [UInt8]) {
        sendKeys([report])
    }

    /// One KEYS frame per report, in order. WindowsKeyboard can return several for one press.
    func sendKeys(_ reports: [[UInt8]]) {
        for report in PCKeyboard.frames(from: reports) {
            link.handle(.macInput(.keys(report)))
        }
    }

    func releaseCursor(at height: Double?) {
        link.handle(.emergencyRelease)
    }

    func emergencyRelease() {
        link.handle(.emergencyRelease)
    }

    func setSharingEnabled(_ enabled: Bool) {
        link.handle(enabled ? .turnedOn : .turnedOff)
    }

    func applyPlacement(_ placement: DevicePlacement) {
        preferences.pcPlacement = placement
        preferences.pcPlacementWasChosen = true
        link.setMacEdge(placement.side)
        host?.deviceDidChange(self)
    }

    func handleLink(state: PCLinkState, code: String?, error: String?, found: [PCFound]) {
        connected = state == .connected
        if case .attention = state { connected = false }
        host?.deviceDidChange(self)
        _ = (code, error, found)
    }

    func handle(action: PCSessionAction) {
        switch action {
        case .captureMac:
            _ = host?.deviceWantsCursor(self, on: placement.side, at: PCWire.fraction(crossingHeight))
        case .releaseMac(let height):
            host?.stopForwarding()
            input.releaseEverything()
            host?.deviceGaveCursorBack(self, at: height.map { PCWire.fraction($0) })
        case .releaseHeldInput:
            input.releaseEverything()
        case .parkMacPointer(let edge, let height):
            input.placeCursor(edge: edge, height: PCWire.fraction(height))
        case .applyMove(let dx, let dy):
            input.move(dx: dx, dy: dy)
        case .applyButtons(let mask):
            input.setButtons(mask)
        case .applyScroll(let vertical, let horizontal):
            input.scroll(vertical: vertical, horizontal: horizontal)
        case .applyKeys(let report):
            input.applyKeys(report)
        case .startLink:
            startIfNeeded()
        case .stopLink:
            link.stop()
        default:
            break
        }
        host?.deviceDidChange(self)
    }

    func noteMain(_ computer: PCComputer) {
        guard main != computer else { return }
        main = computer
        host?.deviceDidChange(self)
    }

    static func apply(_ action: PCSessionAction, to injector: any MacInputApplying) {
        switch action {
        case .parkMacPointer(let edge, let height):
            injector.placeCursor(edge: edge, height: PCWire.fraction(height))
        case .applyMove(let dx, let dy):
            injector.move(dx: dx, dy: dy)
        case .applyButtons(let mask):
            injector.setButtons(mask)
        case .applyScroll(let vertical, let horizontal):
            injector.scroll(vertical: vertical, horizontal: horizontal)
        case .applyKeys(let report):
            injector.applyKeys(report)
        case .releaseHeldInput:
            injector.releaseEverything()
        default:
            break
        }
    }
}
