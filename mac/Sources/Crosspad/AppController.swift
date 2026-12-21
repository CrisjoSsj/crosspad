import AppKit
import ApplicationServices
import CrosspadArrange
import CrosspadCore

/// Owns what every shared device uses: the tap, the Mac cursor, the arrangement, the menu,
/// the on/off switch, Control Center, and which device has the cursor now.
@MainActor
final class AppController: InputTapDelegate, SharedDeviceHost {
    /// Within this many points of the crossing edge a device may wake its link ahead of time.
    private static let wakeDistance = 150.0

    private let tap = InputTap()
    private let cursor = CursorControl()
    private let preferences = Preferences()
    private let status: StatusMenu
    private let sharingNotifications = SharingNotifications()
    private var macEdge: MacEdge
    private var arrangement: DeviceArrangement
    private let arrangeSession: ArrangementSession
    private let arrangeWindow: ArrangementWindowController
    /// Display and side the pointer left on the current crossing, so the cursor returns there.
    private var crossingDisplay: CGRect?
    private var crossingSide: TabletSide?
    private var cursorOwner = CursorOwner()
    private var devices: [String: any SharedDevice] = [:]
    private let tablet: TabletDevice
    private let pc: PCDevice
    private let pcLink: PCLink
    private let pairing: PairingWindowController
    private let pcMenu = PCMenu()

    var macHasCursor: Bool { cursorOwner.holder == nil && preferences.isEnabled }

    init(adb: Adb) {
        let displays = AppController.displayBounds()
        macEdge = MacEdge(displays: displays)
        tablet = TabletDevice(adb: adb, preferences: preferences)
        let linkBox = PCLinkBridge()
        pcLink = PCLink(callbacks: linkBox.callbacks)
        pc = PCDevice(preferences: preferences, link: pcLink)
        pairing = PairingWindowController(link: pcLink)
        arrangement = DeviceArrangement(displays: displays, devices: [tablet.arrangedDevice])
        arrangeSession = ArrangementSession(arrangement: arrangement)
        arrangeWindow = ArrangementWindowController(session: arrangeSession)
        status = StatusMenu(
            speed: preferences.pointerSpeed, commandRole: preferences.commandRole,
            smoothness: preferences.wifiSmoothness, enabled: preferences.isEnabled,
            linkMode: preferences.linkMode)
        tablet.attach(host: self)
        devices[tablet.id] = tablet
        pc.attach(host: self)
        if pc.showsRow { devices[pc.id] = pc }
        linkBox.controller = self
        pairing.onArrange = { [weak self] in self?.openArrangeWindow() }
        pairing.onPaired = { [weak self] name in self?.pcPaired(name) }
        pcMenu.onPair = { [weak self] in self?.pairing.show() }
        pcMenu.onAllow = { [weak self] allowed in self?.pc.allowControl(allowed) }
        pcMenu.onForget = { [weak self] in self?.forgetPC() }
        pcMenu.onChooseMain = { [weak self] computer in self?.pc.chooseMain(computer) }
        status.setPCItems(pcMenu.items)
        refreshPCMenu()
        tap.delegate = self
        tap.speed = preferences.pointerSpeed
        tap.commandRole = preferences.commandRole
        status.onSharingChange = { [weak self] enabled in
            self?.setSharingEnabled(enabled)
        }
        sharingNotifications.onSharingRequest = { [weak self] enabled in
            self?.setSharingEnabled(enabled)
        }
        status.onArrange = { [weak self] in
            self?.openArrangeWindow()
        }
        arrangeSession.onPlacementChange = { [weak self] id, placement in
            self?.devices[id]?.applyPlacement(placement)
            self?.rebuildArrangement()
        }
        status.onSpeedChange = { [weak self] speed in
            self?.preferences.pointerSpeed = speed
            self?.tap.speed = speed
        }
        status.onCommandRoleChange = { [weak self] role in
            self?.preferences.commandRole = role
            self?.tap.commandRole = role
        }
        status.onSmoothnessChange = { [weak self] smoothness in
            guard let self else { return }
            preferences.wifiSmoothness = smoothness
            tablet.setSmoothness(smoothness)
        }
        status.onLinkModeChange = { [weak self] mode in
            self?.setLinkMode(mode)
        }
    }

    func start() {
        sharingNotifications.start()
        sharingNotifications.publish(isOn: preferences.isEnabled)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tablet.noteSystemWake() }
        }
        installTap(prompt: true)
        tablet.startCableWatch()
        pc.startIfNeeded()
    }

    func shutdown() {
        if let holder = cursorOwner.holder, let device = devices[holder] {
            device.emergencyRelease()
            bringCursorHome(from: device, height: nil)
        }
        tap.forwarding = false
        tablet.shutdown()
        pc.shutdown()
        sharingNotifications.publishOff()
    }

    // MARK: SharedDeviceHost

    func deviceWantsCursor(_ device: any SharedDevice, on side: TabletSide, at height: Double) -> Bool {
        guard cursorOwner.take(device.id) == .taken else { return false }
        cursor.capture()
        tap.forwarding = true
        return true
    }

    func deviceGaveCursorBack(_ device: any SharedDevice, at height: Double?) {
        bringCursorHome(from: device, height: height)
    }

    func deviceDidChange(_ device: any SharedDevice) {
        rebuildArrangement()
        refreshArrangeWindow()
    }

    func showStatus(_ text: String) {
        status.show(text)
    }

    func setSharingIndicator(_ enabled: Bool) {
        status.setSharingEnabled(enabled)
        sharingNotifications.publish(isOn: enabled)
    }

    func setInputMode(typesText: Bool, touchpad: Bool) {
        tap.typesText = typesText
        tap.usesTouchpadScroll = touchpad
    }

    func stopForwarding() {
        tap.forwarding = false
    }

    // MARK: Startup

    private func installTap(prompt: Bool) {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options), tap.install() else {
            status.show("Falta el permiso de Accesibilidad para Crosspad")
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.installTap(prompt: false)
            }
            return
        }
        Log.app.notice("Event tap installed")
        tablet.start()
        pc.startIfNeeded()
    }

    private func setSharingEnabled(_ enabled: Bool) {
        preferences.isEnabled = enabled
        for device in devices.values {
            device.setSharingEnabled(enabled)
        }
        if !enabled, let holder = cursorOwner.holder {
            _ = cursorOwner.switchedOff(holder)
            tap.forwarding = false
            cursor.release(at: nil)
        }
        refreshArrangeWindow()
    }

    private func setLinkMode(_ mode: TabletLinkMode) {
        guard mode != preferences.linkMode else { return }
        status.mark(linkMode: mode)
        tablet.setLinkMode(mode)
        refreshArrangeWindow()
    }

    private func openArrangeWindow() {
        refreshArrangeWindow()
        arrangeWindow.show()
    }

    private func displaysChanged() {
        MacDisplaySnapshot.invalidate()
        macEdge = MacEdge(displays: AppController.displayBounds())
        rebuildArrangement()
        refreshArrangeWindow()
    }

    private func rebuildArrangement() {
        arrangement = DeviceArrangement(
            displays: AppController.displayBounds(),
            devices: arrangedDevices())
    }

    private func arrangedDevices() -> [ArrangedDevice] {
        var list = [tablet.arrangedDevice]
        if pc.showsRow { list.append(pc.arrangedDevice) }
        return list
    }

    private func refreshArrangeWindow() {
        let displays = MacDisplaySnapshot.displays()
        let frames = displays.map(\.frame)
        let current = frames.isEmpty ? [MacDisplaySnapshot.mainDisplay()] : frames
        arrangement = DeviceArrangement(
            displays: current, devices: arrangedDevices())
        arrangeSession.displays = displays.isEmpty
            ? [ArrangementDisplay(
                id: 0, name: "Pantalla", frame: MacDisplaySnapshot.mainDisplay(), isMain: true, wallpaper: nil)]
            : displays
        arrangeSession.arrangement = arrangement
        var rows = [tablet.arrangementRow]
        if pc.showsRow { rows.append(pc.arrangementRow) }
        arrangeSession.devices = rows
        let beyond = arrangedDevices().compactMap { arrangement.frame(of: $0.id) }
        pc.setDesktop(displays: current, devices: beyond)
        refreshPCMenu()
    }

    func pcLinkState(_ state: PCLinkState) {
        pc.handleLink(state: state, code: nil, error: nil, found: [])
        if state == .connected, pairing.isShowing { pairing.notePaired() }
        if case .attention(let text) = state { pairing.noteFailed(text) }
        refreshPCMenu()
    }

    func pcLinkCode(_ code: String) { pairing.noteCode(code) }
    func pcLinkError(_ text: String) { pairing.noteFailed(text) }
    func pcLinkFound(_ found: [PCFound]) { pairing.noteFound(found) }
    func pcLinkAction(_ action: PCSessionAction) { pc.handle(action: action) }
    func pcNeedsPermission() { askPCPermission() }

    private func pcPaired(_ name: String) {
        pc.notePaired(name: name)
        devices[pc.id] = pc
        pc.startIfNeeded()
        refreshArrangeWindow()
    }

    private func forgetPC() {
        pc.noteForgotten()
        devices[pc.id] = nil
        refreshArrangeWindow()
    }

    private func askPCPermission() {
        guard PCPermissionAsk.shouldAsk(reason: .needsPermission, alreadyAllowed: preferences.pcAllowsControl)
        else { return }
        let alert = NSAlert()
        alert.messageText = PCPermissionCopy.question(name: preferences.pcName ?? "la laptop")
        alert.addButton(withTitle: PCPermissionCopy.deny)
        alert.addButton(withTitle: PCPermissionCopy.allow)
        if alert.runModal() == .alertSecondButtonReturn {
            pc.allowControl(true)
        }
    }

    private func refreshPCMenu() {
        let main = PCKeyStore().load()?.main.computer ?? .mac
        pc.noteMain(main)
        pcMenu.refresh(
            paired: preferences.pcIsPaired,
            name: PCArrangementStatus.name(preferences.pcName ?? "Laptop"),
            status: pc.statusText ?? "Sin conexión",
            allowsControl: preferences.pcAllowsControl,
            main: main,
            connected: pc.arrangementRow.isConnected)
    }

    private func bringCursorHome(from device: any SharedDevice, height: Double?) {
        guard cursorOwner.giveBack(device.id) == .cameHome else { return }
        tap.forwarding = false
        if let height {
            cursor.release(at: macEdge.returnPoint(
                y: height, from: crossingDisplay, side: crossingSide ?? device.placement.side))
        } else {
            cursor.release(at: nil)
        }
    }

    // MARK: InputTapDelegate

    func tapSawMacMotion(location: CGPoint, deltaX: Double) {
        if macEdge.isNearEdge(location, within: Self.wakeDistance) {
            devices.values.forEach { $0.pointerNearEdge() }
        }
        guard cursorOwner.holder == nil else { return }
        guard let crossing = macEdge.pushedEdge(at: location, deltaX: deltaX) else { return }
        guard let id = MacCrossing.deviceID(
            arrangement: arrangement, crossing: crossing, buttonHeld: tap.buttonsHeld),
            let device = devices[id],
            cursorOwner.canTake(id),
            device.canTakeCursor(on: crossing.side, at: crossing.y)
        else { return }
        crossingDisplay = crossing.display
        crossingSide = crossing.side
        device.takeCursor(on: crossing.side, at: crossing.y)
    }

    func tapForwardMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        holder?.receiveMouse(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
    }

    func tapForwardPixelScroll(vertical: Double, horizontal: Double, momentum: Bool) {
        holder?.receivePixelScroll(vertical: vertical, horizontal: -horizontal, momentum: momentum)
    }

    func tapForwardKeyboard(_ report: [UInt8]) {
        holder?.receiveKeyboard(report)
    }

    func tapForwardTouchpad(_ report: [UInt8]) {
        holder?.receiveTouchpad(report)
    }

    func tapTypeText(_ text: String) {
        holder?.receiveText(text)
    }

    func tapTabletGesture(_ command: HelperCommand) {
        holder?.receiveGesture(command)
    }

    func tapEmergencyRelease() {
        holder?.emergencyRelease()
    }

    func tapWasDisabledBySystem() {
        Log.app.error("Event tap was disabled by the system")
        if cursorOwner.holder != nil {
            holder?.emergencyRelease()
        }
    }

    private var holder: (any SharedDevice)? {
        cursorOwner.holder.flatMap { devices[$0] }
    }

    /// Hops PC link callbacks onto the main actor.
    fileprivate final class PCLinkBridge: @unchecked Sendable {
        weak var controller: AppController?
        var callbacks: PCLinkCallbacks {
            PCLinkCallbacks(
                onState: { [weak self] state in
                    DispatchQueue.main.async { self?.controller?.pcLinkState(state) }
                },
                onCode: { [weak self] code in
                    DispatchQueue.main.async { self?.controller?.pcLinkCode(code) }
                },
                onAction: { [weak self] action in
                    DispatchQueue.main.async { self?.controller?.pcLinkAction(action) }
                },
                onError: { [weak self] text in
                    DispatchQueue.main.async { self?.controller?.pcLinkError(text) }
                },
                onFound: { [weak self] found in
                    DispatchQueue.main.async { self?.controller?.pcLinkFound(found) }
                },
                onPermissionNeeded: { [weak self] in
                    DispatchQueue.main.async { self?.controller?.pcNeedsPermission() }
                })
        }
    }

    private static func displayBounds() -> [CGRect] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let rects = ids.prefix(Int(count)).map(CGDisplayBounds)
        return rects.isEmpty ? [CGDisplayBounds(CGMainDisplayID())] : rects
    }
}
