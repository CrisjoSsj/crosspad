import Foundation
import Network
import CrosspadCore

enum TabletWifiError: Error, Equatable, CustomStringConvertible {
    case noTablet
    case noKey
    case proofFailed
    case localNetworkDenied
    case helperNotAnswering

    var description: String {
        switch self {
        case .noTablet: "no tablet helper on this Wi-Fi network"
        case .noKey: TabletAuth.noKeyStatus
        case .proofFailed: TabletAuth.proofFailedStatus
        case .localNetworkDenied: TabletWifiAuth.localNetworkDeniedStatus
        case .helperNotAnswering: "the Crosspad helper on the tablet did not answer"
        }
    }
}

/// Mouse, keyboard, text and the helper link to the tablet app over TLS on the local Wi-Fi.
/// Needs no adb: the helper draws the pointer and turns frames into gestures.
final class TabletWifiConnection: TabletConnection, @unchecked Sendable {
    private static let greetingTimeout: TimeInterval = 3
    /// Closing must not stall stop(); a live tablet reads the release well under this.
    private static let releaseTimeout: TimeInterval = 0.2
    private static let radioInterval: DispatchTimeInterval = .milliseconds(20)

    let summary = "Wi‑Fi"
    let isWireless = true
    let typesText = true
    /// This link injects every character as text, including ¡ and ¿.
    let typesEveryCharacter = true
    let supportsTouchpad = true
    /// Host that answered, kept so the next launch can skip a blocked mDNS. Never logged as public.
    private(set) var connectedHost: String?
    /// Host reached on this attempt, even when the proof later fails, so discovery is not retried as last host.
    private(set) var reachedHost: String?

    private let queue = DispatchQueue(label: "app.crosspad.tablet.wifi")
    private let fingerprintBox = FingerprintBox()
    private let key: [UInt8]
    private var connection: NWConnection?
    private var handshake = TabletWifiHandshake()
    private var decoder = EdgeEventDecoder()
    private var sendQueue = TabletWifiSendQueue()
    private var sending = false
    private var started = false
    private var closed = false
    private var stopping = false
    private var trusted = false
    private var sawGreeting = false
    private var lostReported = false
    private var heartbeat: LinkHeartbeat?
    private var heartbeatTimer: DispatchSourceTimer?
    private var radioTimer: DispatchSourceTimer?
    private var radio = RadioAwake()
    private var tabletHasCursor = false
    private var smoothness: WifiSmoothness
    private var lostHandler: (@Sendable (String) -> Void)?
    private var eventHandler: (@Sendable (HelperEvent) -> Void)?
    private var startWait: DispatchSemaphore?
    private var startError: TabletWifiError?
    private var pendingEvents: [HelperEvent] = []
    /// Hold helper events until `start` has handed the greeting to the caller, so availability cannot be overtaken.
    private var bufferingStartEvents = false
    private let hostHint: String?

    init(host: String, port: UInt16, key: [UInt8], smoothness: WifiSmoothness) {
        self.key = key
        self.smoothness = smoothness
        hostHint = host
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(rawValue: TabletWifiAuth.port)!,
            using: Self.parameters(box: fingerprintBox, queue: queue)
        )
    }

    init(endpoint: NWEndpoint, key: [UInt8], smoothness: WifiSmoothness) {
        self.key = key
        self.smoothness = smoothness
        hostHint = nil
        connection = NWConnection(to: endpoint, using: Self.parameters(box: fingerprintBox, queue: queue))
    }

    /// Blocking: TLS, proofs and the helper greeting. Call off the main thread.
    /// `TabletKeyStore.load()` belongs to the caller, also off the main thread.
    func start(
        timeout: TimeInterval? = nil,
        onEvent: @escaping @Sendable (HelperEvent) -> Void,
        onLost: @escaping @Sendable (String) -> Void
    ) throws {
        let wait = DispatchSemaphore(value: 0)
        var refused: TabletWifiError?
        queue.sync {
            if stopping || closed {
                refused = .noTablet
                return
            }
            eventHandler = onEvent
            lostHandler = onLost
            startWait = wait
            bufferingStartEvents = true
        }
        if let refused {
            throw refused
        }
        queue.async { [self] in
            begin()
        }
        let limit = timeout ?? (TabletWifiAuth.handshakeTimeout + Self.greetingTimeout + 1)
        if wait.wait(timeout: .now() + limit) == .timedOut {
            queue.sync { failStart(.helperNotAnswering) }
            throw TabletWifiError.helperNotAnswering
        }
        let error = queue.sync { startError }
        if let error {
            throw error
        }
        // Deliver on the same queue that receives helper events, then open direct delivery,
        // so a switched-off that arrives now cannot overtake the greeting.
        queue.sync {
            let events = pendingEvents
            pendingEvents = []
            events.forEach { eventHandler?($0) }
            bufferingStartEvents = false
        }
    }

    func sendMouse(dx: Int, dy: Int, wheel: Int, pan: Int, buttons: MouseButtons) {
        let sent = Self.nowMicros()
        let reports = HIDMouse.reports(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
        queue.async { [self] in
            guard trusted, !closed else { return }
            for report in reports {
                enqueue(.mouse(sentMicros: sent, report: report))
            }
        }
    }

    func parkPointer(at returnEdge: TabletSide) {
        for move in PointerParking.moves(onto: returnEdge) {
            sendMouse(dx: move.dx, dy: move.dy, wheel: 0, pan: 0, buttons: [])
        }
    }

    func sendKeyboard(_ report: [UInt8]) {
        queue.async { [self] in
            guard trusted, !closed else { return }
            enqueue(.keyboard(report))
        }
    }

    func sendTouchpad(_ report: [UInt8]) {
        queue.async { [self] in
            guard trusted, !closed else { return }
            enqueue(.touchpad(report))
        }
    }

    func sendText(_ text: String) {
        let chunks = TabletWifiText.typedChunks(text)
        queue.async { [self] in
            guard trusted, !closed else { return }
            for chunk in chunks {
                enqueue(.text(chunk))
            }
        }
    }

    func sendClipboard(_ text: String) {
        guard let payload = TabletWifiText.clipboard(text) else { return }
        queue.async { [self] in
            guard trusted, !closed else { return }
            enqueue(.clipboard(payload))
        }
    }

    func send(_ command: HelperCommand) {
        queue.async { [self] in
            guard trusted, !closed else { return }
            enqueue(.command(command))
        }
    }

    func keepAwake(forSeconds seconds: Double) {
        queue.async { [self] in
            radio.keepAwake(forSeconds: seconds, now: Self.nowNanos())
        }
    }

    func keepAwakeUntilReleased() {
        queue.async { [self] in
            radio.keepAwakeUntilReleased()
        }
    }

    func allowSleep(afterSeconds seconds: Double) {
        queue.async { [self] in
            radio.allowSleep(afterSeconds: seconds, now: Self.nowNanos())
        }
    }

    func setSmoothness(_ smoothness: WifiSmoothness) {
        queue.async { [self] in
            self.smoothness = smoothness
            guard trusted, !closed else { return }
            enqueue(.smoothness(smoothness.bufferMillis))
        }
    }

    func noteSystemWake() {
        queue.async { [self] in
            heartbeat?.woke(at: Self.now())
        }
    }

    func setTabletHasCursor(_ tabletHasCursor: Bool) {
        queue.async { [self] in
            self.tabletHasCursor = tabletHasCursor
            guard trusted, !closed else { return }
            enqueue(.tabletHasCursor(tabletHasCursor))
            scheduleHeartbeatTimer()
        }
    }

    func stop() {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            stopping = true
            lostHandler = nil
            cancelTimers()
            if startWait != nil, !trusted {
                failStart(startError ?? .noTablet)
                done.signal()
                return
            }
            if trusted, !closed {
                enqueue(.tabletHasCursor(false))
                enqueue(.keyboard(HIDKeyboard.releasedReport))
                enqueue(.mouse(sentMicros: Self.nowMicros(), report: [0, 0, 0, 0, 0]))
                pump()
                queue.asyncAfter(deadline: .now() + Self.releaseTimeout) { [self] in
                    finish()
                    done.signal()
                }
                return
            }
            finish()
            done.signal()
        }
        _ = done.wait(timeout: .now() + Self.releaseTimeout + 0.3)
    }

    private func begin() {
        guard !started else { return }
        guard !stopping, !closed, let connection else {
            failStart(.noTablet)
            return
        }
        started = true
        connection.stateUpdateHandler = { [weak self] state in
            self?.handle(state)
        }
        connection.start(queue: queue)
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            reachedHost = hostHint ?? remoteHost()
            guard let fingerprint = fingerprintBox.fingerprint else {
                failStart(.helperNotAnswering)
                return
            }
            handshake.start(
                key: key, macNonce: Self.randomNonce(), fingerprint: fingerprint, now: Self.now())
            queue.asyncAfter(deadline: .now() + TabletWifiAuth.handshakeTimeout) { [weak self] in
                self?.handshakeTimedOut()
            }
            receive()
        case .waiting(let error):
            if LocalTLS.isLocalNetworkDenied(error) {
                failStart(.localNetworkDenied)
            } else {
                // Connection refused or no route: fail now. The connector already retries.
                failStart(.noTablet)
            }
        case .failed(let error):
            if LocalTLS.isLocalNetworkDenied(error) {
                failStart(.localNetworkDenied)
            } else if !trusted {
                failStart(.noTablet)
            } else {
                reportLost("Wi-Fi link failed")
            }
        case .cancelled:
            if trusted, !stopping {
                reportLost("Wi-Fi link closed")
            } else if !trusted {
                failStart(startError ?? .noTablet)
            }
        default:
            break
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let content, !content.isEmpty {
                self.heard()
                self.ingest(Array(content))
            }
            if isComplete || error != nil {
                if !self.trusted {
                    let actions = self.handshake.linkClosed()
                    self.applyHandshake(actions, leftover: [])
                    if self.startError == nil {
                        self.failStart(.noTablet)
                    }
                } else {
                    self.reportLost("Wi-Fi link ended")
                }
                return
            }
            self.receive()
        }
    }

    private func ingest(_ bytes: [UInt8]) {
        if !trusted {
            let feed = handshake.feed(bytes)
            applyHandshake(feed.actions, leftover: feed.leftover)
            return
        }
        decodeHelper(bytes)
    }

    private func applyHandshake(_ actions: [TabletWifiHandshakeAction], leftover: [UInt8]) {
        for action in actions {
            switch action {
            case .sendProof(let proof):
                sendRaw(proof)
            case .trusted:
                trusted = true
                connectedHost = hostHint ?? remoteHost()
                enqueue(.smoothness(smoothness.bufferMillis))
                queue.asyncAfter(deadline: .now() + Self.greetingTimeout) { [weak self] in
                    self?.greetingTimedOut()
                }
                if !leftover.isEmpty {
                    decodeHelper(leftover)
                }
            case .rejected(let reason):
                failStart(Self.error(for: reason))
            }
        }
    }

    private func decodeHelper(_ bytes: [UInt8]) {
        do {
            let events = try decoder.feed(bytes)
            for event in events {
                if case .availability = event { sawGreeting = true }
                if bufferingStartEvents {
                    pendingEvents.append(event)
                } else {
                    eventHandler?(event)
                }
            }
            if sawGreeting, bufferingStartEvents, startWait != nil {
                succeedStart()
            }
        } catch {
            if startWait != nil {
                failStart(.helperNotAnswering)
            } else {
                reportLost("helper sent invalid data")
            }
        }
    }

    private func handshakeTimedOut() {
        guard !trusted, !closed else { return }
        handshake.advance(seconds: TabletWifiAuth.handshakeTimeout)
        let actions = handshake.timeout()
        if !actions.isEmpty {
            applyHandshake(actions, leftover: [])
        }
    }

    private func greetingTimedOut() {
        guard trusted, !sawGreeting, bufferingStartEvents, !closed else { return }
        failStart(.helperNotAnswering)
    }

    private func succeedStart() {
        startHeartbeat()
        startRadio()
        startWait?.signal()
        startWait = nil
    }

    private func failStart(_ error: TabletWifiError) {
        guard startWait != nil || !trusted else {
            if trusted { reportLost("Wi-Fi handshake failed") }
            return
        }
        startError = error
        finish()
        startWait?.signal()
        startWait = nil
    }

    private func enqueue(_ message: TabletWifiMessage) {
        sendQueue.enqueue(message)
        pump()
    }

    private func pump() {
        guard !sending, !closed, trusted, let connection, connection.state == .ready else { return }
        guard let message = sendQueue.dequeue() else { return }
        guard let payload = TabletWifiFrame.encode(message) else {
            pump()
            return
        }
        sending = true
        connection.send(content: Data(payload), completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.sending = false
            if error != nil {
                if self.trusted, !self.stopping {
                    self.reportLost("Wi-Fi send failed")
                }
                return
            }
            self.pump()
        })
    }

    private func sendRaw(_ bytes: [UInt8]) {
        connection?.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    private func startHeartbeat() {
        heartbeat = LinkHeartbeat(now: Self.now())
        tabletHasCursor = false
        scheduleHeartbeatTimer()
    }

    private func scheduleHeartbeatTimer() {
        heartbeatTimer?.cancel()
        guard heartbeat != nil, !closed else { return }
        let interval = LinkHeartbeat.tickInterval(tabletHasCursor: tabletHasCursor)
        let leeway = DispatchTimeInterval.milliseconds(
            Int((LinkHeartbeat.tickLeeway(tabletHasCursor: tabletHasCursor) * 1000).rounded()))
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: leeway)
        timer.setEventHandler { [weak self] in
            self?.tickHeartbeat()
        }
        heartbeatTimer = timer
        timer.resume()
    }

    private func tickHeartbeat() {
        guard var beat = heartbeat else { return }
        let action = beat.tick(now: Self.now())
        heartbeat = beat
        switch action {
        case .wait:
            break
        case .sendHello:
            enqueue(.command(.hello))
        case .lost:
            reportLost("Wi-Fi helper silent for 3 seconds")
        }
    }

    private func startRadio() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.radioInterval)
        timer.setEventHandler { [weak self] in
            guard let self, self.trusted, !self.closed else { return }
            if RadioHeartbeatGate.shouldSend(
                awake: self.radio.isAwake(now: Self.nowNanos()),
                sending: self.sending,
                queueEmpty: self.sendQueue.isEmpty)
            {
                self.enqueue(.radioHeartbeat(sentMicros: Self.nowMicros()))
            }
        }
        timer.resume()
        radioTimer = timer
    }

    private func heard() {
        heartbeat?.heard(at: Self.now())
    }

    private func reportLost(_ reason: String) {
        guard !stopping, !lostReported else { return }
        lostReported = true
        cancelTimers()
        let handler = lostHandler
        lostHandler = nil
        finish()
        handler?(reason)
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        cancelTimers()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    private func cancelTimers() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        radioTimer?.cancel()
        radioTimer = nil
        heartbeat = nil
    }

    private func remoteHost() -> String? {
        guard let endpoint = connection?.currentPath?.remoteEndpoint else { return nil }
        if case .hostPort(let host, _) = endpoint {
            switch host {
            case .ipv4(let address):
                return "\(address)"
            case .ipv6(let address):
                return "\(address)"
            case .name(let name, _):
                return name
            @unknown default:
                return nil
            }
        }
        return nil
    }

    private static func parameters(box: FingerprintBox, queue: DispatchQueue) -> NWParameters {
        LocalTLS.clientParameters(queue: queue) { trust, complete in
            guard let fingerprint = LocalTLS.fingerprint(from: trust) else {
                complete(false)
                return
            }
            // The fingerprint is only for the proofs; the self-signed leaf is not pinned.
            box.fingerprint = fingerprint
            complete(true)
        }
    }

    private static func error(for reason: TabletWifiHandshakeReject) -> TabletWifiError {
        switch reason {
        case .noKeyOnTablet: .noKey
        case .notYourTablet: .proofFailed
        case .brokenAnswer, .timeout: .helperNotAnswering
        }
    }

    private static func randomNonce() -> [UInt8] {
        (0..<TabletAuth.keySize).map { _ in UInt8.random(in: .min ... .max) }
    }

    private static func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private static func nowNanos() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    private static func nowMicros() -> UInt64 {
        nowNanos() / 1000
    }
}

private final class FingerprintBox: @unchecked Sendable {
    var fingerprint: [UInt8]?
}
