import AppKit
import CrosspadArrange
import CrosspadCore

/// The Android tablet: its link, bridge, clipboard, placement and the texts that describe it.
@MainActor
final class TabletDevice: SharedDevice {
    let id = MacCrossing.tabletID
    private static let armTimeout: Duration = .milliseconds(1500)
    private static let awakeAfterReturn = 5.0
    /// Pasteboard types password managers use to say "do not sync this" (nspasteboard.org).
    private static let privatePasteboardTypes: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType"),
    ]

    private let preferences: Preferences
    private let connector: TabletConnector
    private weak var host: (any SharedDeviceHost)?
    private var clipboard = ClipboardSync()
    private var bridge: Bridge
    private var armTimer: Task<Void, Never>?
    /// Counts a silent push toward the return edge when the strip does not answer.
    private var returnEscape: ReturnEscape?
    /// Last menu line this device asked for, including searching and reconnecting.
    private var problemText: String?
    private var waitingText: String?
    /// Height of the last crossing, passed back when the Mac captures the cursor.
    private var crossingHeight = 0.5
    private var keyboard: HIDKeyboard

    var placement: DevicePlacement { preferences.tabletPlacement }

    var arrangedDevice: ArrangedDevice {
        ArrangedDevice(id: id, size: MacDisplaySnapshot.tabletSize, placement: placement)
    }

    var arrangementRow: ArrangementDevice {
        let paused = bridge.state == .paused
        let connected = connector.connection != nil
        return ArrangementDevice(
            id: id,
            name: TabletArrangementStatus.name(connector.connection?.deviceName ?? preferences.tabletName),
            status: TabletArrangementStatus.text(
                sharingOn: bridge.state != .off,
                pause: paused ? bridge.tabletAvailability : nil,
                connected: connected, wireless: connector.connection?.isWireless ?? false,
                missing: Self.arrangementMissing(
                    mode: preferences.linkMode, error: connector.lastConnectError)),
            isConnected: connected && bridge.state != .off && !paused)
    }


    var typesText: Bool { connector.connection?.typesText ?? true }
    var typesEveryCharacter: Bool { connector.connection?.typesEveryCharacter ?? false }
    var usesTouchpadScroll: Bool { connector.connection?.supportsTouchpad ?? false }

    var menuStatus: DeviceMenuStatus {
        let remote: Bool
        if case .remote = bridge.state { remote = true } else { remote = false }
        let ready: String?
        if bridge.state == .local {
            ready = placement.side == .right ? "derecho" : "izquierdo"
        } else {
            ready = nil
        }
        return DeviceMenuStatus(
            id: id,
            hasCursor: remote,
            usingText: "Usando la tablet · Control+Opción+Esc para volver",
            problemText: problemText,
            waitingText: waitingText,
            readyEdge: ready)
    }

    init(adb: Adb?, preferences: Preferences) {
        self.preferences = preferences
        connector = TabletConnector(adb: adb, preferences: preferences)
        bridge = Bridge(enabled: preferences.isEnabled)
        keyboard = HIDKeyboard(mode: preferences.commandRole)
        connector.sharingIsOn = { [weak self] in self?.bridge.state != .off }
        // The host is attached later, so it is read when asked and not captured here.
        connector.macHasCursor = { [weak self] in self?.host?.macHasCursor == true }
        connector.onConnected = { [weak self] connection, attempt in
            self?.connected(connection, attempt: attempt)
        }
        connector.onFailed = { [weak self] error, attempt in
            self?.connectFailed(error, attempt: attempt)
        }
        connector.onLost = { [weak self] reason, attempt in
            self?.linkLost(reason, attempt: attempt)
        }
        connector.onHelper = { [weak self] event, attempt in
            self?.handleHelper(event, attempt: attempt)
        }
        connector.onClipboard = { [weak self] text in
            self?.tabletCopied(text)
        }
        connector.retryConnect = { [weak self] in
            self?.connect()
        }
        connector.onSwitchToCable = { [weak self] in
            self?.switchToCable()
        }
    }

    func attach(host: any SharedDeviceHost) {
        self.host = host
    }

    func startCableWatch() {
        connector.startCableWatch()
    }

    func start() {
        if bridge.state != .off {
            connect()
        } else {
            showState()
        }
    }

    func shutdown() {
        connector.stopCableWatch()
        connector.connection?.stop()
        connector.stopLink()
    }

    func noteSystemWake() {
        connector.connection?.noteSystemWake()
    }

    func setCommandRole(_ role: CommandRole) {
        keyboard = HIDKeyboard(mode: role)
    }

    func pressKey(_ usage: UInt8, modifiers: MacModifiers) -> [[UInt8]] {
        [keyboard.press(usage, modifiers: modifiers)]
    }

    func releaseKey(_ usage: UInt8, modifiers: MacModifiers) -> [[UInt8]] {
        [keyboard.release(usage, modifiers: modifiers)]
    }

    func setKeyModifiers(_ modifiers: MacModifiers) -> [[UInt8]] {
        [keyboard.setModifiers(modifiers)]
    }

    func setSmoothness(_ smoothness: WifiSmoothness) {
        connector.connection?.setSmoothness(smoothness)
    }

    /// Changing the menu choice drops the current link so nothing reconnects with the old mode.
    func setLinkMode(_ mode: TabletLinkMode) {
        guard mode != preferences.linkMode else { return }
        preferences.linkMode = mode
        if case .remote = bridge.state {
            handle(.emergencyRelease)
        }
        if bridge.state != .off, bridge.state != .offline {
            handle(.linkLost)
        }
        connector.stopLink()
        if bridge.state != .off {
            connect()
        }
        host?.deviceDidChange(self)
    }

    func canTakeCursor(on side: TabletSide, at height: Double) -> Bool {
        bridge.state == .local
    }

    func takeCursor(on side: TabletSide, at height: Double) {
        crossingHeight = height
        handle(.macPointerPushedEdge(y: height))
    }

    func receiveMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        connector.connection?.sendMouse(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
        guard case .remote = bridge.state, var escape = returnEscape else { return }
        let escaped = escape.moved(dx: dx, buttonHeld: !buttons.isEmpty)
        returnEscape = escape
        if escaped {
            Log.bridge.error("Return strip silent; giving the cursor back after a long push toward the return edge")
            handle(.returnEscape)
        }
    }

    func receiveKeyboard(_ report: [UInt8]) {
        connector.connection?.sendKeyboard(report)
    }

    func receiveTouchpad(_ report: [UInt8]) {
        connector.connection?.sendTouchpad(report)
    }

    func receiveText(_ text: String) {
        connector.connection?.sendText(text)
    }

    func receiveGesture(_ command: HelperCommand) {
        Log.bridge.notice("Three-finger swipe: \(String(describing: command), privacy: .public)")
        connector.connection?.send(command)
    }

    func emergencyRelease() {
        handle(.emergencyRelease)
    }

    func setSharingEnabled(_ enabled: Bool) {
        preferences.isEnabled = enabled
        handle(enabled ? .turnedOn : .turnedOff)
        host?.deviceDidChange(self)
    }

    func applyPlacement(_ placement: DevicePlacement) {
        let sideChanged = placement.side != self.placement.side
        if sideChanged, case .remote = bridge.state {
            handle(.emergencyRelease)
        }
        preferences.tabletPlacement = placement
        if sideChanged {
            connector.connection?.send(placement.side.returnStripCommand)
        }
        showState()
        host?.deviceDidChange(self)
    }

    func pointerNearEdge() {
        connector.connection?.keepAwake(forSeconds: 2.0)
    }

    /// Same as the old AppController path: drop Wi-Fi for the cable without a lost-link banner.
    private func switchToCable() {
        handle(.linkLost)
        connector.stopLink()
        connect()
        host?.deviceDidChange(self)
    }

    private func connect() {
        guard bridge.state != .off, !connector.connecting, connector.connection == nil else { return }
        waitingText = "Buscando la tablet…"
        problemText = nil
        host?.deviceStatusChanged(self)
        connector.connect()
    }

    private func connected(_ connection: TabletConnection, attempt: Int) {
        guard connector.connected(connection, attempt: attempt) else { return }
        if let links = connection as? TabletLinks, links.isWireless {
            preferences.lastWirelessSerial = links.serial
            if links.serial.contains(":") {
                preferences.lastWirelessAddress = links.serial
            }
        }
        if let wifi = connection as? TabletWifiConnection, let host = wifi.connectedHost {
            preferences.lastTabletWifiHost = host
        }
        Log.app.notice("Tablet connected over \(connection.summary, privacy: .public)")
        if let name = connection.deviceName {
            preferences.tabletName = name
        }
        connection.send(placement.side.returnStripCommand)
        host?.deviceDidChange(self)
        if let reason = connector.takePendingLoss(attempt: attempt) {
            connector.linkLost(reason, attempt: attempt)
            return
        }
        handle(.linksUp)
    }

    private func connectFailed(_ error: Error, attempt: Int) {
        Log.app.error("Connection failed: \(String(describing: error), privacy: .public)")
        let text = Self.statusText(for: error, mode: preferences.linkMode)
        problemText = text
        waitingText = nil
        host?.deviceStatusChanged(self)
        host?.deviceDidChange(self)
    }

    private func linkLost(_ reason: String, attempt: Int) {
        guard attempt == connector.generation else { return }
        handle(.linkLost)
        waitingText = "Sin conexión con la tablet. Reintentando…"
        problemText = nil
        host?.deviceStatusChanged(self)
        host?.deviceDidChange(self)
    }

    private func handleHelper(_ event: HelperEvent, attempt: Int) {
        guard attempt == connector.generation else { return }
        switch event {
        case .edge(let edge):
            returnEscape?.reset()
            handle(.tabletEdge(edge))
        case .availability(let availability):
            handle(.tabletAvailability(availability))
        case .proof, .noKey:
            break
        }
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
            host?.deviceDidChange(self)
        }
    }

    private func perform(_ action: BridgeAction) {
        switch action {
        case .captureMac:
            sendMacClipboardToTablet()
            connector.connection?.keepAwakeUntilReleased()
            _ = host?.deviceWantsCursor(self, on: placement.side, at: crossingHeight)
            connector.connection?.setTabletHasCursor(true)
            returnEscape = ReturnEscape(returnEdge: placement.side.returnEdge)
            armTimer?.cancel()
            armTimer = Task { [weak self] in
                try? await Task.sleep(for: TabletDevice.armTimeout)
                guard !Task.isCancelled else { return }
                self?.handle(.armTimeout)
            }
        case .parkTabletPointer:
            connector.connection?.parkPointer(at: placement.side.returnEdge)
        case let .releaseMac(y):
            host?.stopForwarding(self)
            endRemote()
            host?.deviceGaveCursorBack(self, at: y)
            connector.moveToCableIfIdle()
        case .releaseMacInPlace:
            host?.stopForwarding(self)
            endRemote()
            host?.deviceGaveCursorBack(self, at: nil)
            connector.moveToCableIfIdle()
        case .startLink:
            connect()
        case .stopLink:
            connector.stopLink()
            host?.deviceDidChange(self)
        }
    }

    private func endRemote() {
        clipboard.controlReturnedToMac(at: ProcessInfo.processInfo.systemUptime)
        connector.connection?.allowSleep(afterSeconds: Self.awakeAfterReturn)
        armTimer?.cancel()
        armTimer = nil
        connector.connection?.setTabletHasCursor(false)
        returnEscape = nil
        connector.connection?.sendMouse(dx: 0, dy: 0, wheel: 0, pan: 0, buttons: [])
        connector.connection?.sendKeyboard(HIDKeyboard.releasedReport)
        _ = keyboard.releaseAll()
        let scan = TwoFingerScroll.scanTime(micros: clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000)
        connector.connection?.sendTouchpad(HIDTouchpad.report(contacts: [], scanTime: scan))
    }

    private func showState() {
        switch bridge.state {
        case .off, .local, .remote:
            problemText = nil
            waitingText = nil
        case .offline:
            break
        case .paused:
            problemText = bridge.tabletAvailability.pauseStatus
            waitingText = nil
        }
        host?.deviceStatusChanged(self)
    }

    private func sendMacClipboardToTablet() {
        let pasteboard = NSPasteboard.general
        let isPrivate = !Self.privatePasteboardTypes.isDisjoint(with: pasteboard.types ?? [])
        if let text = clipboard.textToSend(
            changeCount: pasteboard.changeCount, text: pasteboard.string(forType: .string), isConcealed: isPrivate) {
            connector.connection?.sendClipboard(text)
        }
    }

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

    private static func arrangementMissing(mode: TabletLinkMode, error: Error?) -> String {
        if let edge = error as? EdgeLinkError {
            switch edge {
            case .noKey: return TabletAuth.noKeyArrangement
            case .proofFailed: return TabletAuth.proofFailedArrangement
            case .helperNotRunning: break
            }
        }
        if let wifi = error as? TabletWifiError {
            switch wifi {
            case .noKey: return TabletAuth.noKeyArrangement
            case .proofFailed: return TabletAuth.proofFailedArrangement
            case .localNetworkDenied: return TabletWifiAuth.localNetworkDeniedStatus
            case .noTablet, .helperNotAnswering: break
            }
        }
        return TabletLinkChooser.missingStatus(for: mode, hasKey: TabletKeyStore.hasKey)
    }

    private static func statusText(for error: Error, mode: TabletLinkMode) -> String {
        if let edge = error as? EdgeLinkError {
            switch edge {
            case .noKey: return TabletAuth.noKeyStatus
            case .proofFailed: return TabletAuth.proofFailedStatus
            case .helperNotRunning: break
            }
        }
        if let wifi = error as? TabletWifiError {
            switch wifi {
            case .noKey: return TabletAuth.noKeyStatus
            case .proofFailed: return TabletAuth.proofFailedStatus
            case .localNetworkDenied: return TabletWifiAuth.localNetworkDeniedStatus
            case .noTablet, .helperNotAnswering: break
            }
        }
        switch error as? UsbAccessoryError {
        case .helperNotAnswering:
            return "Abre Crosspad en la tablet y acepta el aviso del accesorio USB"
        case .protocolTooOld:
            return "Esta tablet no permite mouse y teclado por USB"
        default:
            return TabletLinkChooser.missingStatus(for: mode, hasKey: TabletKeyStore.hasKey)
        }
    }
}
