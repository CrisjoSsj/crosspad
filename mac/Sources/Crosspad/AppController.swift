import AppKit
import ApplicationServices
import Carbon.HIToolbox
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
    /// Input that arrives from another computer.
    private let injector: MacInputInjector
    private let laptop: PCController
    private var tapInstalled = false

    var macHasCursor: Bool { cursorOwner.holder == nil && preferences.isEnabled }

    init(adb: Adb?) {
        let displays = AppController.displayBounds()
        macEdge = MacEdge(displays: displays)
        tablet = TabletDevice(adb: adb, preferences: preferences)
        injector = MacInputInjector(isISO: KBGetLayoutType(Int16(LMGetKbdType())) == kKeyboardISO)
        laptop = PCController(preferences: preferences, input: injector)
        arrangement = DeviceArrangement(displays: displays, devices: [tablet.arrangedDevice])
        arrangeSession = ArrangementSession(arrangement: arrangement)
        arrangeWindow = ArrangementWindowController(session: arrangeSession)
        status = StatusMenu(
            speed: preferences.pointerSpeed, commandRole: preferences.commandRole,
            smoothness: preferences.wifiSmoothness, enabled: preferences.isEnabled,
            linkMode: preferences.linkMode)
        tablet.attach(host: self)
        devices[tablet.id] = tablet
        laptop.device.attach(host: self)
        laptop.onArrange = { [weak self] in self?.openArrangeWindow() }
        laptop.onPresenceChange = { [weak self] in self?.laptopPresenceChanged() }
        status.setPCItems(laptop.menu.items)
        injector.leadsToSender = { [weak self] crossing in
            guard let self else { return false }
            return MacCrossing.deviceID(
                arrangement: arrangement, crossing: crossing, buttonHeld: false) == laptop.device.id
        }
        injector.displayFacingSender = { [weak self] in
            guard let self else { return nil }
            return arrangement.displayFacing(laptop.device.id)
        }
        laptopPresenceChanged()
        tap.delegate = self
        tap.speed = preferences.pointerSpeed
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
            self?.devices.values.forEach { $0.setCommandRole(role) }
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
        setSharingIndicator(preferences.isEnabled)
        refreshStatus()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.wakeEveryDevice() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.laptop.device.emergencyRelease()
                self?.injector.releaseAll()
            }
        }
        watchLock()
        installTap(prompt: true)
        tablet.startCableWatch()
    }

    func shutdown() {
        if let holder = cursorOwner.holder, let device = devices[holder] {
            device.emergencyRelease()
            bringCursorHome(from: device, height: nil)
        }
        tap.forwarding = false
        injector.releaseAll()
        for device in devices.values {
            device.shutdown()
        }
        sharingNotifications.publishOff()
    }

    // MARK: SharedDeviceHost

    func deviceWantsCursor(_ device: any SharedDevice, on side: TabletSide, at height: Double) -> Bool {
        guard cursorOwner.take(device.id) == .taken else { return false }
        // Input mode belongs to whoever has the cursor, read now rather than when the device connected.
        tap.typesText = device.typesText
        tap.typesEveryCharacter = device.typesEveryCharacter
        tap.keepsPlainKeys = device.keepsPlainKeys
        tap.usesTouchpadScroll = device.usesTouchpadScroll
        cursor.capture()
        tap.forwarding = true
        injector.cursorLeft()
        refreshStatus()
        return true
    }

    func deviceGaveCursorBack(_ device: any SharedDevice, at height: Double?) {
        bringCursorHome(from: device, height: height)
    }

    func deviceDidChange(_ device: any SharedDevice) {
        rebuildArrangement()
        refreshArrangeWindow()
        refreshStatus()
    }

    func deviceStatusChanged(_ device: any SharedDevice) {
        refreshStatus()
    }

    func showStatus(_ text: String) {
        status.show(text)
    }

    func stopForwarding(_ device: any SharedDevice) {
        guard cursorOwner.holder == device.id else { return }
        tap.forwarding = false
    }

    func bringCursorHome() {
        holder?.emergencyRelease()
    }

    // MARK: Startup

    /// While the Mac is locked, or shows another person's session, nobody may control it from outside.
    private func watchLock() {
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        let changes: [(NotificationCenter, Notification.Name, Bool)] = [
            (distributed, Notification.Name("com.apple.screenIsLocked"), true),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), false),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, true),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, false),
        ]
        for (center, name, locked) in changes {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.laptop.device.setMacLocked(locked)
                    if locked { self?.injector.releaseAll() }
                }
            }
        }
    }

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
        tapInstalled = true
        tablet.start()
        laptop.device.startIfNeeded()
        refreshStatus()
    }

    private func setSharingEnabled(_ enabled: Bool) {
        preferences.isEnabled = enabled
        setSharingIndicator(enabled)
        for device in devices.values {
            device.setSharingEnabled(enabled)
        }
        if !enabled, let holder = cursorOwner.holder {
            _ = cursorOwner.switchedOff(holder)
            tap.forwarding = false
            cursor.release(at: nil)
            injector.cursorCameHome()
        }
        if !enabled {
            injector.releaseAll()
        }
        laptop.refreshMenu()
        refreshArrangeWindow()
        refreshStatus()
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
        injector.displaysChanged()
        rebuildArrangement()
        refreshArrangeWindow()
    }

    private func rebuildArrangement() {
        arrangement = DeviceArrangement(
            displays: AppController.displayBounds(),
            devices: arrangedDevices())
    }

    private var shownDevices: [any SharedDevice] {
        laptop.device.isPaired ? [tablet, laptop.device] : [tablet]
    }

    private func laptopPresenceChanged() {
        devices[laptop.device.id] = laptop.device.isPaired ? laptop.device : nil
        rebuildArrangement()
        refreshArrangeWindow()
        refreshStatus()
    }

    private func arrangedDevices() -> [ArrangedDevice] {
        shownDevices.map(\.arrangedDevice)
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
        arrangeSession.devices = shownDevices.map(\.arrangementRow)
        laptop.device.setDesktop(displays: current, devicesBeyond: [arrangement.frame(of: tablet.id)].compactMap(\.self))
    }

    private func bringCursorHome(from device: any SharedDevice, height: Double?) {
        guard cursorOwner.giveBack(device.id) == .cameHome else { return }
        tap.forwarding = false
        refreshStatus()
        if let height {
            cursor.release(at: macEdge.returnPoint(
                y: height, from: crossingDisplay, side: crossingSide ?? device.placement.side))
        } else {
            cursor.release(at: nil)
        }
        injector.cursorCameHome()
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

    func tapForwardPixelScroll(vertical: Double, horizontal: Double) {
        holder?.receivePixelScroll(vertical: vertical, horizontal: horizontal)
    }

    func tapForwardKeyboard(_ report: [UInt8]) {
        holder?.receiveKeyboard(report)
    }

    func tapForwardKeyPress(_ usage: UInt8, modifiers: MacModifiers) {
        holder?.pressKey(usage, modifiers: modifiers).forEach { holder?.receiveKeyboard($0) }
    }

    func tapForwardKeyRelease(_ usage: UInt8, modifiers: MacModifiers) {
        holder?.releaseKey(usage, modifiers: modifiers).forEach { holder?.receiveKeyboard($0) }
    }

    func tapForwardModifiers(_ modifiers: MacModifiers) {
        holder?.setKeyModifiers(modifiers).forEach { holder?.receiveKeyboard($0) }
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
        laptop.device.emergencyRelease()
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

    private func setSharingIndicator(_ enabled: Bool) {
        status.setSharingEnabled(enabled)
        sharingNotifications.publish(isOn: enabled)
    }

    private func refreshStatus() {
        guard tapInstalled || !preferences.isEnabled else { return }
        status.show(StatusComposer.line(
            sharingOn: preferences.isEnabled,
            devices: devices.values.map(\.menuStatus)))
    }

    private func wakeEveryDevice() {
        injector.releaseAll()
        for device in devices.values {
            device.noteSystemWake()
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
