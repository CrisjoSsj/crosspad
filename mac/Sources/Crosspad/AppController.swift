import AppKit
import ApplicationServices
import CrosspadCore

/// Wires the bridge state machine to the event tap, the cursor and the tablet connection.
@MainActor
final class AppController: InputTapDelegate {
    private static let reconnectDelay: Duration = .seconds(3)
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
    private var bridge = Bridge()
    private var macEdge = MacEdge(displays: AppController.displayBounds())
    private var connection: TabletConnection?
    private var armTimer: Task<Void, Never>?
    /// Identifies the current connection attempt so late callbacks from an old one are ignored.
    private var generation = 0
    private var connecting = false

    init(adb: Adb) {
        self.adb = adb
        status = StatusMenu(
            speed: preferences.pointerSpeed, commandRole: preferences.commandRole,
            smoothness: preferences.wifiSmoothness)
        tap.delegate = self
        tap.speed = preferences.pointerSpeed
        tap.commandRole = preferences.commandRole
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
    }

    func start() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.macEdge = MacEdge(displays: AppController.displayBounds()) }
        }
        installTap(prompt: true)
    }

    func shutdown() {
        if case .remote = bridge.state {
            cursor.release(at: nil)
        }
        tap.forwarding = false
        connection?.stop()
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
        connect()
    }

    private func connect() {
        guard !connecting, connection == nil else { return }
        connecting = true
        generation += 1
        let attempt = generation
        status.show("Buscando la tablet…")
        let adb = self.adb
        let lastWirelessAddress = preferences.lastWirelessAddress
        let smoothness = preferences.wifiSmoothness
        Task.detached { [weak self] in
            let lost: @Sendable (String) -> Void = { reason in
                DispatchQueue.main.async { self?.linkLost(reason, attempt: attempt) }
            }
            let onEdge: @Sendable (TabletEdgeEvent) -> Void = { event in
                DispatchQueue.main.async { self?.handle(.tabletEdge(event), attempt: attempt) }
            }
            do {
                let connection = try Self.connectOverUSB(onEdge: onEdge, onLost: lost)
                    ?? Self.connectOverAdb(adb: adb, lastWirelessAddress: lastWirelessAddress, smoothness: smoothness,
                                           onEdge: onEdge, onLost: lost,
                                           onClipboard: { text in DispatchQueue.main.async { self?.tabletCopied(text) } })
                await self?.connected(connection, attempt: attempt)
            } catch {
                await self?.connectFailed(error, attempt: attempt)
            }
        }
    }

    /// USB accessory first: it needs no developer options. Nil when there is no USB tablet, or when
    /// adb holds it (developers with USB debugging on), so the adb path is tried instead.
    nonisolated private static func connectOverUSB(
        onEdge: @escaping @Sendable (TabletEdgeEvent) -> Void, onLost: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection? {
        let usb = UsbAccessoryConnection()
        do {
            try usb.start(onEvent: onEdge, onLost: onLost)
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
        adb: Adb, lastWirelessAddress: String?, smoothness: WifiSmoothness,
        onEdge: @escaping @Sendable (TabletEdgeEvent) -> Void, onLost: @escaping @Sendable (String) -> Void,
        onClipboard: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection {
        let serial = try TabletLinks.chooseSerial(adb: adb, lastWirelessAddress: lastWirelessAddress)
        let links = TabletLinks(adb: adb, serial: serial)
        do {
            try links.edge.start(onEvent: onEdge, onLost: onLost)
            try links.scrcpy.start(onClipboard: onClipboard, onLost: onLost)
            try links.input.start(
                bufferMillis: InputFrame.bufferMillis(forSerial: serial, smoothness: smoothness), onLost: onLost)
            return links
        } catch {
            links.stop()
            throw error
        }
    }

    private func connected(_ connection: TabletConnection, attempt: Int) {
        guard attempt == generation else {
            connection.stop()
            return
        }
        connecting = false
        self.connection = connection
        tap.typesText = connection.typesText
        tap.usesTouchpadScroll = connection.supportsTouchpad
        if let links = connection as? TabletLinks, links.isWireless, links.serial.contains(":") {
            preferences.lastWirelessAddress = links.serial
        }
        Log.app.notice("Tablet connected over \(connection.summary, privacy: .public)")
        handle(.linksUp)
    }

    private func connectFailed(_ error: Error, attempt: Int) {
        guard attempt == generation else { return }
        connecting = false
        Log.app.error("Connection failed: \(String(describing: error), privacy: .public)")
        status.show(Self.statusText(for: error))
        scheduleReconnect()
    }

    /// What the person can do about it, in the menu bar.
    private static func statusText(for error: Error) -> String {
        switch error as? UsbAccessoryError {
        case .helperNotAnswering:
            "Abre Crosspad en la tablet y acepta el aviso del accesorio USB"
        case .protocolTooOld:
            "Esta tablet no permite mouse y teclado por USB"
        default:
            "Conecta la tablet con el cable USB…"
        }
    }

    private func linkLost(_ reason: String, attempt: Int) {
        guard attempt == generation, let old = connection else { return }
        Log.app.error("Link lost: \(reason, privacy: .public)")
        handle(.linkLost)
        connection = nil
        generation += 1
        Task.detached {
            old.stop()
        }
        status.show("Sin conexión con la tablet. Reintentando…")
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        Task { [weak self] in
            try? await Task.sleep(for: AppController.reconnectDelay)
            self?.connect()
        }
    }

    // MARK: Bridge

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
    }

    private func perform(_ action: BridgeAction) {
        switch action {
        case .captureMac:
            sendMacClipboardToTablet()
            connection?.keepAwakeUntilReleased()
            cursor.capture()
            tap.forwarding = true
            armTimer?.cancel()
            armTimer = Task { [weak self] in
                try? await Task.sleep(for: AppController.armTimeout)
                guard !Task.isCancelled else { return }
                self?.handle(.armTimeout)
            }
        case .parkTabletPointer:
            connection?.parkPointerAtLeftEdge()
        case let .releaseMac(y):
            endRemote()
            cursor.release(at: macEdge.returnPoint(y: y))
        case .releaseMacInPlace:
            endRemote()
            cursor.release(at: nil)
        }
    }

    private func endRemote() {
        clipboard.controlReturnedToMac(at: ProcessInfo.processInfo.systemUptime)
        connection?.allowSleep(afterSeconds: Self.awakeAfterReturn)
        armTimer?.cancel()
        armTimer = nil
        tap.forwarding = false
        // Release any button or key still held on the tablet, so a drag or a key does not stay stuck.
        connection?.sendMouse(dx: 0, dy: 0, wheel: 0, pan: 0, buttons: [])
        connection?.sendKeyboard(HIDKeyboard.releasedReport)
    }

    private func showState() {
        switch bridge.state {
        case .offline:
            break
        case .local:
            status.show("Listo: lleva el cursor al borde derecho")
        case .remote:
            status.show("Usando la tablet · Control+Opción+Esc para volver")
        }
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
        if macEdge.isNearRightEdge(location, within: Self.wakeDistance) {
            connection?.keepAwake(forSeconds: Self.awakeNearEdge)
        }
        guard let y = macEdge.pushedRightEdge(at: location, deltaX: deltaX) else { return }
        handle(.macPointerPushedEdge(y: y))
    }

    func tapForwardMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        connection?.sendMouse(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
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
