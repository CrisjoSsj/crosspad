import AppKit
import ApplicationServices
import CrosspadArrange
import CrosspadCore

/// Wires the bridge state machine to the event tap, the cursor and the tablet connection.
@MainActor
final class AppController: InputTapDelegate {
    private static let reconnectDelay: Duration = .seconds(3)
    /// How often automatic mode looks for a cable that appeared while on Wi-Fi.
    private static let cableWatchInterval: Duration = .seconds(2)
    private static let armTimeout: Duration = .milliseconds(1500)
    /// Within this many points of the crossing edge the tablet radio is woken ahead of time.
    private static let wakeDistance = 150.0
    private static let awakeNearEdge = 2.0
    private static let awakeAfterReturn = 5.0

    private let adb: Adb
    private let tap = InputTap()
    private let cursor = CursorControl()
    private let preferences = Preferences()
    private var clipboard = ClipboardSync()
    private let status: StatusMenu
    private let sharingNotifications = SharingNotifications()
    private var bridge: Bridge
    private var macEdge: MacEdge
    private var arrangement: DeviceArrangement
    private let arrangeSession: ArrangementSession
    private let arrangeWindow: ArrangementWindowController
    /// Display and side the pointer left on the current crossing, so the cursor returns there.
    private var crossingDisplay: CGRect?
    private var crossingSide: TabletSide?
    private var connection: TabletConnection?
    private var armTimer: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var cableWatchTask: Task<Void, Never>?
    /// Identifies the current connection attempt so late callbacks from an old one are ignored.
    private var generation = 0
    private var connecting = false
    /// Edge loss while scrcpy or the input server is still starting; applied when the attempt ends.
    private var pendingLoss = PendingLinkLoss()
    /// Counts a silent push toward the return edge when the strip does not answer.
    private var returnEscape: ReturnEscape?
    /// Last Wi-Fi identity failure, so the arrangement window can say why the tablet is unused.
    private var lastConnectError: Error?

    init(adb: Adb) {
        self.adb = adb
        bridge = Bridge(enabled: preferences.isEnabled)
        let displays = AppController.displayBounds()
        macEdge = MacEdge(displays: displays)
        arrangement = AppController.arrangement(displays: displays, placement: preferences.tabletPlacement)
        arrangeSession = ArrangementSession(arrangement: arrangement)
        arrangeWindow = ArrangementWindowController(session: arrangeSession)
        status = StatusMenu(
            speed: preferences.pointerSpeed, commandRole: preferences.commandRole,
            smoothness: preferences.wifiSmoothness, enabled: preferences.isEnabled,
            linkMode: preferences.linkMode)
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
        arrangeSession.onPlacementChange = { [weak self] placement in
            self?.applyPlacement(placement)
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
            connection?.setSmoothness(smoothness)
        }
        status.onLinkModeChange = { [weak self] mode in
            self?.setLinkMode(mode)
        }
    }

    func start() {
        sharingNotifications.start()
        sharingNotifications.publish(isOn: bridge.state != .off)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.connection?.noteSystemWake() }
        }
        installTap(prompt: true)
        startCableWatch()
    }

    func shutdown() {
        if case .remote = bridge.state {
            endRemote()
            cursor.release(at: nil)
        }
        tap.forwarding = false
        cableWatchTask?.cancel()
        connection?.stop()
        sharingNotifications.publishOff()
    }

    // MARK: Startup and links

    private func installTap(prompt: Bool) {
        // Value of kAXTrustedCheckOptionPrompt; the global itself is not concurrency-safe in Swift 6.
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
        if bridge.state == .off {
            showState()
        } else {
            connect()
        }
    }

    private func connect() {
        guard bridge.state != .off, !connecting, connection == nil else { return }
        connecting = true
        generation += 1
        pendingLoss.reset()
        let attempt = generation
        status.show("Buscando la tablet…")
        let adb = self.adb
        let lastWirelessAddress = preferences.lastWirelessAddress
        let lastWirelessSerial = preferences.lastWirelessSerial
        let smoothness = preferences.wifiSmoothness
        let mode = preferences.linkMode
        Task.detached { [weak self] in
            let lost: @Sendable (String) -> Void = { reason in
                DispatchQueue.main.async { self?.linkLost(reason, attempt: attempt) }
            }
            let onEvent: @Sendable (HelperEvent) -> Void = { event in
                DispatchQueue.main.async { self?.handleHelper(event, attempt: attempt) }
            }
            do {
                let connection = try Self.connect(
                    mode: mode, adb: adb, lastWirelessAddress: lastWirelessAddress,
                    lastWirelessSerial: lastWirelessSerial, smoothness: smoothness,
                    onEvent: onEvent, onLost: lost,
                    onClipboard: { text in DispatchQueue.main.async { self?.tabletCopied(text) } })
                DispatchQueue.main.async { self?.connected(connection, attempt: attempt) }
            } catch {
                DispatchQueue.main.async { self?.connectFailed(error, attempt: attempt) }
            }
        }
    }

    /// Opens exactly one link for the chosen mode. Wi-Fi only never touches USB accessory mode.
    nonisolated private static func connect(
        mode: TabletLinkMode, adb: Adb, lastWirelessAddress: String?, lastWirelessSerial: String?,
        smoothness: WifiSmoothness,
        onEvent: @escaping @Sendable (HelperEvent) -> Void, onLost: @escaping @Sendable (String) -> Void,
        onClipboard: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection {
        // Decided without asking adb: running it would start its server, which takes the cable.
        let cablePresent = mode != .wifiOnly && UsbAccessoryConnection.cableTabletPresent()
        if TabletLinkChooser.choose(
            mode: mode, cablePresent: cablePresent, devices: [], preferredWireless: nil) == .usbAccessory,
            let usb = try connectOverUSB(onEvent: onEvent, onLost: onLost) {
            return usb
        }
        // No cable, or adb already holds it.
        let hasKey = TabletKeyStore.load() != nil
        func devices() -> [AdbDevice] { (try? TabletLinks.devices(adb: adb)) ?? [] }
        func chooseAdb() -> TabletLinkChoice {
            TabletLinkChooser.choose(
                mode: mode, cablePresent: false, devices: devices(),
                preferredWireless: lastWirelessSerial, hasKey: hasKey)
        }
        var choice = chooseAdb()
        if choice == .unavailable, mode != .cableOnly, hasKey {
            TabletLinks.reconnectKnownWireless(
                adb: adb, serial: lastWirelessSerial, address: lastWirelessAddress)
            choice = chooseAdb()
        }
        if case .adb(let serial) = choice, !AdbDevices.isWireless(serial) {
            return try connectOverAdb(
                adb: adb, serial: serial, smoothness: smoothness,
                onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
        }
        let candidates = TabletLinkChooser.wirelessCandidates(
            mode: mode, devices: devices(), preferredWireless: lastWirelessSerial, hasKey: hasKey)
        var lastAuthError: Error?
        for serial in candidates {
            do {
                return try connectOverAdb(
                    adb: adb, serial: serial, smoothness: smoothness,
                    onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
            } catch {
                lastAuthError = error
            }
        }
        if let lastAuthError { throw lastAuthError }
        if !hasKey, mode != .cableOnly { throw EdgeLinkError.noKey }
        throw TabletLinksError.noTablet
    }

    /// USB accessory first: it needs no developer options. Nil when there is no USB tablet, or when
    /// adb holds it (developers with USB debugging on), so the adb path is tried instead.
    nonisolated private static func connectOverUSB(
        onEvent: @escaping @Sendable (HelperEvent) -> Void, onLost: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection? {
        let usb = UsbAccessoryConnection()
        do {
            try usb.start(onEvent: onEvent, onLost: onLost)
            return usb
        } catch let error as UsbAccessoryError where error == .noTablet || error == .busy {
            Log.app.notice("USB accessory not used: \(error.description, privacy: .public)")
            usb.stop()
            return nil
        } catch {
            usb.stop()
            throw error
        }
    }

    nonisolated private static func connectOverAdb(
        adb: Adb, serial: String, smoothness: WifiSmoothness,
        onEvent: @escaping @Sendable (HelperEvent) -> Void, onLost: @escaping @Sendable (String) -> Void,
        onClipboard: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection {
        let links = TabletLinks(adb: adb, serial: serial)
        do {
            try links.start(
                smoothness: smoothness, onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
            return links
        } catch {
            links.stop()
            throw error
        }
    }

    private func connected(_ connection: TabletConnection, attempt: Int) {
        guard attempt == generation else {
            Task.detached { connection.stop() }
            return
        }
        connecting = false
        lastConnectError = nil
        self.connection = connection
        tap.typesText = connection.typesText
        tap.usesTouchpadScroll = connection.supportsTouchpad
        if let links = connection as? TabletLinks, links.isWireless {
            preferences.lastWirelessSerial = links.serial
            if links.serial.contains(":") {
                preferences.lastWirelessAddress = links.serial
            }
        }
        Log.app.notice("Tablet connected over \(connection.summary, privacy: .public)")
        if let name = connection.deviceName {
            preferences.tabletName = name
        }
        connection.send(tabletSide.returnStripCommand)
        refreshArrangeWindow()
        if let reason = pendingLoss.reason {
            linkLost(reason, attempt: attempt)
            return
        }
        handle(.linksUp)
    }

    private func connectFailed(_ error: Error, attempt: Int) {
        guard attempt == generation else { return }
        connecting = false
        lastConnectError = error
        Log.app.error("Connection failed: \(String(describing: error), privacy: .public)")
        status.show(Self.statusText(for: error, mode: preferences.linkMode))
        refreshArrangeWindow()
        scheduleReconnect()
    }

    private static func arrangementMissing(mode: TabletLinkMode, error: Error?) -> String {
        if let edge = error as? EdgeLinkError {
            switch edge {
            case .noKey: return TabletAuth.noKeyArrangement
            case .proofFailed: return TabletAuth.proofFailedArrangement
            case .helperNotRunning: break
            }
        }
        return TabletLinkChooser.missingStatus(for: mode, hasKey: TabletKeyStore.load() != nil)
    }

    /// What the person can do about it, in the menu bar.
    private static func statusText(for error: Error, mode: TabletLinkMode) -> String {
        if let edge = error as? EdgeLinkError {
            switch edge {
            case .noKey: return TabletAuth.noKeyStatus
            case .proofFailed: return TabletAuth.proofFailedStatus
            case .helperNotRunning: break
            }
        }
        switch error as? UsbAccessoryError {
        case .helperNotAnswering:
            return "Abre Crosspad en la tablet y acepta el aviso del accesorio USB"
        case .protocolTooOld:
            return "Esta tablet no permite mouse y teclado por USB"
        default:
            return TabletLinkChooser.missingStatus(for: mode, hasKey: TabletKeyStore.load() != nil)
        }
    }

    private func linkLost(_ reason: String, attempt: Int) {
        guard attempt == generation else { return }
        guard let old = connection else {
            pendingLoss.record(reason)
            return
        }
        Log.app.error("Link lost: \(reason, privacy: .public)")
        handle(.linkLost)
        connection = nil
        generation += 1
        Task.detached {
            old.stop()
        }
        status.show("Sin conexión con la tablet. Reintentando…")
        refreshArrangeWindow()
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: AppController.reconnectDelay)
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    /// Drops the current attempt so a late callback cannot revive it or change the status text.
    private func stopLink() {
        reconnectTask?.cancel()
        reconnectTask = nil
        generation += 1
        connecting = false
        pendingLoss.reset()
        let old = connection
        connection = nil
        if let old {
            Task.detached { old.stop() }
        }
        refreshArrangeWindow()
    }

    // MARK: Sharing and arrangement

    private func setSharingEnabled(_ enabled: Bool) {
        preferences.isEnabled = enabled
        handle(enabled ? .turnedOn : .turnedOff)
        refreshArrangeWindow()
    }

    /// Changing the menu choice drops the current link so nothing reconnects with the old mode.
    private func setLinkMode(_ mode: TabletLinkMode) {
        guard mode != preferences.linkMode else { return }
        preferences.linkMode = mode
        status.mark(linkMode: mode)
        if case .remote = bridge.state {
            handle(.emergencyRelease)
        }
        if bridge.state != .off, bridge.state != .offline {
            handle(.linkLost)
        }
        stopLink()
        if bridge.state != .off {
            connect()
        }
        refreshArrangeWindow()
    }

    private func startCableWatch() {
        cableWatchTask?.cancel()
        cableWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: AppController.cableWatchInterval)
                guard !Task.isCancelled else { return }
                self?.moveToCableIfIdle()
            }
        }
    }

    /// Automatic mode takes the cable only while the Mac has the cursor, never mid-crossing.
    private func moveToCableIfIdle() {
        // Looking for USB devices costs; it only matters while on Wi-Fi.
        guard connection?.isWireless == true else { return }
        let macHasCursor: Bool
        if case .remote = bridge.state {
            macHasCursor = false
        } else {
            macHasCursor = bridge.state != .off
        }
        guard TabletLinkChooser.shouldMoveToCable(
            mode: preferences.linkMode,
            usingWireless: connection?.isWireless == true,
            cablePresent: UsbAccessoryConnection.cableTabletPresent(),
            macHasCursor: macHasCursor),
            !connecting
        else { return }
        handle(.linkLost)
        stopLink()
        connect()
    }

    private func openArrangeWindow() {
        refreshArrangeWindow()
        arrangeWindow.show()
    }

    private func applyPlacement(_ placement: DevicePlacement) {
        let sideChanged = placement.side != tabletSide
        if sideChanged, case .remote = bridge.state {
            handle(.emergencyRelease)
        }
        preferences.tabletPlacement = placement
        rebuildArrangement()
        if sideChanged {
            connection?.send(placement.side.returnStripCommand)
        }
        showState()
        refreshArrangeWindow()
    }

    private func displaysChanged() {
        MacDisplaySnapshot.invalidate()
        rebuildMacEdge()
        rebuildArrangement()
        refreshArrangeWindow()
    }

    private func rebuildMacEdge() {
        macEdge = MacEdge(displays: AppController.displayBounds())
    }

    private func rebuildArrangement() {
        arrangement = AppController.arrangement(
            displays: AppController.displayBounds(), placement: preferences.tabletPlacement)
    }

    private var tabletSide: TabletSide {
        preferences.tabletPlacement.side
    }

    private func refreshArrangeWindow() {
        let displays = MacDisplaySnapshot.displays()
        let frames = displays.map(\.frame)
        let current = frames.isEmpty ? [MacDisplaySnapshot.mainDisplay()] : frames
        arrangement = AppController.arrangement(displays: current, placement: preferences.tabletPlacement)
        arrangeSession.displays = displays.isEmpty
            ? [ArrangementDisplay(
                id: 0, name: "Pantalla", frame: MacDisplaySnapshot.mainDisplay(), isMain: true, wallpaper: nil)]
            : displays
        arrangeSession.arrangement = arrangement
        let paused = bridge.state == .paused
        let connected = connection != nil
        let wireless = connection?.isWireless ?? false
        arrangeSession.devices = [
            ArrangementDevice(
                id: MacCrossing.tabletID,
                name: TabletArrangementStatus.name(connection?.deviceName ?? preferences.tabletName),
                status: TabletArrangementStatus.text(
                    sharingOn: bridge.state != .off,
                    pause: paused ? bridge.tabletAvailability : nil,
                    connected: connected, wireless: wireless,
                    missing: Self.arrangementMissing(
                        mode: preferences.linkMode, error: lastConnectError)),
                isConnected: connected && bridge.state != .off && !paused),
        ]
    }

    private static func arrangement(displays: [CGRect], placement: DevicePlacement) -> DeviceArrangement {
        DeviceArrangement(
            displays: displays,
            devices: [ArrangedDevice(id: MacCrossing.tabletID, size: MacDisplaySnapshot.tabletSize, placement: placement)])
    }

    // MARK: Bridge

    private func handleHelper(_ event: HelperEvent, attempt: Int) {
        guard attempt == generation else { return }
        switch event {
        case .edge(let edge):
            // The strip answered, so a later long push is ordinary use, not a silent escape.
            returnEscape?.reset()
            handle(.tabletEdge(edge))
        case .availability(let availability):
            handle(.tabletAvailability(availability))
        case .proof, .noKey:
            break
        }
    }

    private func handle(_ input: BridgeInput, attempt: Int) {
        guard attempt == generation else { return }
        handle(input)
    }

    private func handle(_ input: BridgeInput) {
        let before = bridge.state
        let actions = bridge.handle(input)
        if bridge.state != before {
            Log.bridge.notice(
                "\(String(describing: before), privacy: .public) -> \(String(describing: self.bridge.state), privacy: .public) on \(String(describing: input), privacy: .public)")
        }
        actions.forEach(perform)
        showState()
        if bridge.state != before {
            refreshArrangeWindow()
        }
    }

    private func perform(_ action: BridgeAction) {
        switch action {
        case .captureMac:
            sendMacClipboardToTablet()
            connection?.keepAwakeUntilReleased()
            cursor.capture()
            tap.forwarding = true
            connection?.setTabletHasCursor(true)
            returnEscape = ReturnEscape(returnEdge: tabletSide.returnEdge)
            armTimer?.cancel()
            armTimer = Task { [weak self] in
                try? await Task.sleep(for: AppController.armTimeout)
                guard !Task.isCancelled else { return }
                self?.handle(.armTimeout)
            }
        case .parkTabletPointer:
            connection?.parkPointer(at: tabletSide.returnEdge)
        case let .releaseMac(y):
            endRemote()
            cursor.release(at: macEdge.returnPoint(y: y, from: crossingDisplay, side: crossingSide ?? tabletSide))
            moveToCableIfIdle()
        case .releaseMacInPlace:
            endRemote()
            cursor.release(at: nil)
            moveToCableIfIdle()
        case .startLink:
            connect()
        case .stopLink:
            stopLink()
        }
    }

    private func endRemote() {
        clipboard.controlReturnedToMac(at: ProcessInfo.processInfo.systemUptime)
        connection?.allowSleep(afterSeconds: Self.awakeAfterReturn)
        armTimer?.cancel()
        armTimer = nil
        tap.forwarding = false
        connection?.setTabletHasCursor(false)
        returnEscape = nil
        // Release any button, key or touchpad contact still held on the tablet, so a drag, a key
        // or a scroll does not stay stuck. The sends are queued; stop() drains them before closing.
        connection?.sendMouse(dx: 0, dy: 0, wheel: 0, pan: 0, buttons: [])
        connection?.sendKeyboard(HIDKeyboard.releasedReport)
        let scan = TwoFingerScroll.scanTime(micros: clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000)
        connection?.sendTouchpad(HIDTouchpad.report(contacts: [], scanTime: scan))
    }

    private func showState() {
        switch bridge.state {
        case .off:
            status.setSharingEnabled(false)
            status.show("Desactivado")
        case .offline:
            status.setSharingEnabled(true)
        case .local:
            status.setSharingEnabled(true)
            let edge = tabletSide == .right ? "derecho" : "izquierdo"
            status.show("Listo: lleva el cursor al borde \(edge)")
        case .paused:
            status.setSharingEnabled(true)
            status.show(bridge.tabletAvailability.pauseStatus)
        case .remote:
            status.setSharingEnabled(true)
            status.show("Usando la tablet · Control+Opción+Esc para volver")
        }
        sharingNotifications.publish(isOn: bridge.state != .off)
    }

    // MARK: Shared clipboard

    /// Pasteboard types password managers use to say "do not sync this" (nspasteboard.org).
    private static let privatePasteboardTypes: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType"),
    ]

    /// Like Universal Clipboard: what was copied on the Mac is ready to paste on the tablet.
    private func sendMacClipboardToTablet() {
        let pasteboard = NSPasteboard.general
        let isPrivate = !Self.privatePasteboardTypes.isDisjoint(with: pasteboard.types ?? [])
        if let text = clipboard.textToSend(
            changeCount: pasteboard.changeCount, text: pasteboard.string(forType: .string), isConcealed: isPrivate) {
            connection?.sendClipboard(text)
        }
    }

    /// What was copied on the tablet is ready to paste on the Mac.
    private func tabletCopied(_ text: String) {
        let pasteboard = NSPasteboard.general
        var tabletHasControl = false
        if case .remote = bridge.state { tabletHasControl = true }
        guard clipboard.shouldApply(
            tabletText: text, macText: pasteboard.string(forType: .string),
            tabletHasControl: tabletHasControl, now: ProcessInfo.processInfo.systemUptime)
        else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        clipboard.didWriteMac(changeCount: pasteboard.changeCount)
    }

    // MARK: InputTapDelegate

    func tapSawMacMotion(location: CGPoint, deltaX: Double) {
        if macEdge.isNearEdge(location, within: Self.wakeDistance) {
            connection?.keepAwake(forSeconds: Self.awakeNearEdge)
        }
        guard let crossing = macEdge.pushedEdge(at: location, deltaX: deltaX) else { return }
        guard let id = MacCrossing.deviceID(
            arrangement: arrangement, crossing: crossing, buttonHeld: tap.buttonsHeld),
            id == MacCrossing.tabletID
        else { return }
        crossingDisplay = crossing.display
        crossingSide = crossing.side
        handle(.macPointerPushedEdge(y: crossing.y))
    }

    func tapForwardMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        connection?.sendMouse(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
        guard case .remote = bridge.state, var escape = returnEscape else { return }
        let escaped = escape.moved(dx: dx, buttonHeld: !buttons.isEmpty)
        returnEscape = escape
        if escaped {
            Log.bridge.error("Return strip silent; giving the cursor back after a long push toward the return edge")
            handle(.returnEscape)
        }
    }

    func tapForwardKeyboard(_ report: [UInt8]) {
        connection?.sendKeyboard(report)
    }

    func tapForwardTouchpad(_ report: [UInt8]) {
        connection?.sendTouchpad(report)
    }

    func tapTypeText(_ text: String) {
        connection?.sendText(text)
    }

    func tapTabletGesture(_ command: HelperCommand) {
        Log.bridge.notice("Three-finger swipe: \(String(describing: command), privacy: .public)")
        connection?.send(command)
    }

    func tapEmergencyRelease() {
        handle(.emergencyRelease)
    }

    func tapWasDisabledBySystem() {
        Log.app.error("Event tap was disabled by the system")
        // Input would reach the Mac again while its cursor is still frozen: give it back.
        if case .remote = bridge.state {
            handle(.emergencyRelease)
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
