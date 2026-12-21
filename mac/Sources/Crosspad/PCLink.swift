import AppKit
import Foundation
import Network
import Security
import CrosspadCore

public enum PCLinkState: Equatable, Sendable {
    case stopped
    case looking
    case pairing
    case showingCode
    case connecting
    case connected
    case lost

    public var spanish: String {
        switch self {
        case .stopped: PCLinkCopy.stopped
        case .looking: PCLinkCopy.looking
        case .pairing, .showingCode: PCLinkCopy.pairing
        case .connecting: PCLinkCopy.connecting
        case .connected: PCLinkCopy.connected
        case .lost: PCLinkCopy.lost
        }
    }
}

public struct PCLinkCallbacks: Sendable {
    public var onState: @Sendable (PCLinkState) -> Void
    public var onCode: @Sendable (String) -> Void
    public var onAction: @Sendable (PCSessionAction) -> Void
    public var onError: @Sendable (String) -> Void

    public init(
        onState: @escaping @Sendable (PCLinkState) -> Void = { _ in },
        onCode: @escaping @Sendable (String) -> Void = { _ in },
        onAction: @escaping @Sendable (PCSessionAction) -> Void = { _ in },
        onError: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.onState = onState
        self.onCode = onCode
        self.onAction = onAction
        self.onError = onError
    }
}

/// Public face of the Mac–PC link: start, pair, send input, and forget.
public final class PCLink: @unchecked Sendable {
    public static let defaultPort: UInt16 = 47811

    private let queue = DispatchQueue(label: "app.crosspad.pc.link")
    private let store: PCStoring
    private let callbacks: PCLinkCallbacks
    private let browseEnabled: Bool
    private let discovery: PCDiscovery
    private let pathMonitor = NWPathMonitor()

    private var driver: PCLinkDriver?
    private var connection: PCConnection?
    private var peer: PCStoredPeer?
    private var pairing = false
    private var running = false
    private var connected = false
    private var lastHost: String?
    private var lastPort: UInt16 = defaultPort
    private var lastEndpoint: NWEndpoint?
    private var peerName = "PC"
    private var retry = PCRetryPolicy()
    private var retryWork: DispatchWorkItem?
    private var tickTimer: DispatchSourceTimer?
    private var pathStarted = false
    private var wakeObserver: NSObjectProtocol?
    private var allowsPCControl = false
    private var pcEdgeFacingMac: PCEdge = .left
    private var macDesktopWidth: UInt16 = 0
    private var ignoreNextPath = true
    private var connectTimeout: DispatchWorkItem?

    public init(
        store: PCStoring = PCKeyStore(),
        callbacks: PCLinkCallbacks = PCLinkCallbacks(),
        browse: Bool = true
    ) {
        self.store = store
        self.callbacks = callbacks
        browseEnabled = browse
        discovery = PCDiscovery(queue: queue)
        discovery.onHit = { [weak self] hit in
            guard let self else { return }
            self.queue.async { self.found(hit) }
        }
    }

    public func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            peer = store.load()
            startPathMonitor()
            observeWake()
            startTicker()
            if peer != nil {
                setState(.looking)
                lookOrConnect()
            } else {
                setState(.stopped)
            }
        }
    }

    public func stop() {
        queue.async { [self] in
            running = false
            pairing = false
            retryWork?.cancel()
            discovery.stop()
            closeConnection()
            stopTicker()
            setState(.stopped)
        }
    }

    public func pair(host: String? = nil, port: UInt16 = defaultPort, name: String = "PC") {
        queue.async { [self] in
            running = true
            pairing = true
            peerName = name
            lastHost = host
            lastPort = port
            lastEndpoint = nil
            startPathMonitor()
            observeWake()
            startTicker()
            setState(.pairing)
            if let host {
                open(host: host, port: port, pinned: nil, mode: pairingMode())
            } else {
                updateBrowsing()
            }
        }
    }

    public func confirmCode() {
        queue.async { [self] in
            apply(driver?.confirmCode(now: now()) ?? [])
        }
    }

    public func cancelPairing() {
        queue.async { [self] in
            apply(driver?.cancelPairing(now: now()) ?? [])
            pairing = false
            closeConnection()
            updateBrowsing()
        }
    }

    public func forget() {
        queue.async { [self] in
            pairing = false
            closeConnection()
            try? store.forget()
            peer = nil
            retry.reset()
            updateBrowsing()
            setState(running ? .stopped : .stopped)
        }
    }

    public func chooseMain(_ computer: PCComputer) {
        queue.async { [self] in
            apply(driver?.chooseMain(computer, now: now()) ?? [])
        }
    }

    public func send(_ message: PCMessage) {
        queue.async { [self] in
            guard connected, driver?.isSettled == true else { return }
            connection?.send(message)
        }
    }

    public func allowPCControl(_ allowed: Bool) {
        queue.async { [self] in
            allowsPCControl = allowed
        }
    }

    public func setPCEdgeFacingMac(_ edge: PCEdge) {
        queue.async { [self] in
            pcEdgeFacingMac = edge
        }
    }

    /// Width of the Mac desktop in MOVE units, including a device beyond the Mac.
    public func setDesktopWidth(_ width: UInt16) {
        queue.async { [self] in
            macDesktopWidth = width
            apply(driver?.sessionInput(.desktopWidth(width), now: now()) ?? [])
        }
    }

    /// Direct address, used when discovery is only a hint or a test talks to loopback.
    public func connect(host: String, port: UInt16) {
        queue.async { [self] in
            lastHost = host
            lastPort = port
            lastEndpoint = nil
            lookOrConnect()
        }
    }

    private func lookOrConnect() {
        guard running else { return }
        if pairing {
            if let lastHost {
                open(host: lastHost, port: lastPort, pinned: nil, mode: pairingMode())
            } else {
                updateBrowsing()
            }
            return
        }
        guard let peer else {
            updateBrowsing()
            return
        }
        if let lastHost {
            setState(.connecting)
            open(host: lastHost, port: lastPort, pinned: peer.fingerprint, mode: .authenticate(token: peer.token))
        } else if let lastEndpoint {
            setState(.connecting)
            open(endpoint: lastEndpoint, pinned: peer.fingerprint, mode: .authenticate(token: peer.token))
        } else {
            setState(.looking)
            updateBrowsing()
        }
    }

    private func found(_ hit: PCDiscovery.Hit) {
        guard running, !connected else { return }
        if pairing {
            peerName = hit.name
            lastEndpoint = hit.endpoint
            open(endpoint: hit.endpoint, pinned: nil, mode: pairingMode())
            return
        }
        guard let peer, hit.hint.matches(fingerprint: peer.fingerprint) else { return }
        peerName = hit.name
        lastEndpoint = hit.endpoint
        setState(.connecting)
        open(endpoint: hit.endpoint, pinned: peer.fingerprint, mode: .authenticate(token: peer.token))
    }

    private func open(host: String, port: UInt16, pinned: [UInt8]?, mode: PCLinkDriver.Mode) {
        closeConnection()
        driver = makeDriver(mode: mode)
        let connection = PCConnection(host: host, port: port, pinned: pinned, queue: queue)
        attach(connection)
    }

    private func open(endpoint: NWEndpoint, pinned: [UInt8]?, mode: PCLinkDriver.Mode) {
        closeConnection()
        driver = makeDriver(mode: mode)
        let connection = PCConnection(endpoint: endpoint, pinned: pinned, queue: queue)
        attach(connection)
    }

    private func attach(_ connection: PCConnection) {
        connection.onReady = { [weak self] fingerprint in
            self?.ready(fingerprint)
        }
        connection.onBytes = { [weak self] bytes in
            guard let self else { return }
            self.apply(self.driver?.receive(bytes, now: self.now()) ?? [])
        }
        connection.onEnded = { [weak self] ending in
            self?.ended(ending)
        }
        self.connection = connection
        connection.start()
        armConnectTimeout()
        updateBrowsing()
    }

    private func ready(_ fingerprint: [UInt8]) {
        connectTimeout?.cancel()
        apply(driver?.tlsReady(fingerprint: fingerprint, now: now()) ?? [])
    }

    /// NWConnection can sit in waiting when the PC is off; give up and retry.
    private func armConnectTimeout() {
        connectTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.connected else { return }
            self.connection?.close()
        }
        connectTimeout = work
        queue.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func ended(_ ending: PCConnection.Ending) {
        let wasPairing = pairing
        apply(driver?.peerClosed() ?? [])
        connected = false
        connection = nil
        driver = nil
        if ending == .certificateRejected {
            callbacks.onError(PCLinkCopy.certificateChanged)
        } else if wasPairing, peer == nil {
            callbacks.onError(PCLinkCopy.pairingFailed)
        }
        if running, peer != nil || pairing {
            setState(.lost)
            scheduleRetry(immediate: false)
        }
        updateBrowsing()
    }

    private func apply(_ outputs: [PCLinkDriver.Output]) {
        var shouldClose = false
        var stored = false
        for output in outputs {
            switch output {
            case .send(let message):
                connection?.send(message)
            case .showCode(let code):
                setState(.showingCode)
                callbacks.onCode(code)
            case .store(let token, let fingerprint):
                let saved = PCStoredPeer(
                    token: token,
                    fingerprint: fingerprint,
                    name: peerName,
                    main: peer?.main ?? PCMainChoice(change: 0, computer: .mac)
                )
                do {
                    try store.save(saved)
                    peer = saved
                    pairing = false
                    stored = true
                } catch {
                    callbacks.onError(PCLinkCopy.storeFailed)
                }
            case .session(let action):
                callbacks.onAction(action)
            case .main(let choice):
                if var peer {
                    peer.main = choice
                    try? store.save(peer)
                    self.peer = peer
                }
            case .connected:
                connected = true
                retry.reset()
                setState(.connected)
                updateBrowsing()
            case .error(let problem):
                callbacks.onError(Self.spanish(problem))
            case .close:
                shouldClose = true
            }
        }
        if shouldClose {
            connected = false
            closeConnection()
            if stored {
                lookOrConnect()
            } else if running, peer != nil || pairing {
                setState(.lost)
                scheduleRetry(immediate: false)
            }
            updateBrowsing()
        } else if stored {
            closeConnection()
            lookOrConnect()
        }
    }

    private func closeConnection() {
        connection?.onReady = nil
        connection?.onBytes = nil
        connection?.onEnded = nil
        connection?.close()
        connection = nil
        driver = nil
        connected = false
        connectTimeout?.cancel()
    }

    private func makeDriver(mode: PCLinkDriver.Mode) -> PCLinkDriver {
        var driver = PCLinkDriver(
            mode: mode,
            storedMain: peer?.main ?? PCMainChoice(change: 0, computer: .mac),
            allowsPCControl: allowsPCControl,
            pcEdgeFacingMac: pcEdgeFacingMac
        )
        _ = driver.sessionInput(.desktopWidth(macDesktopWidth), now: now())
        return driver
    }

    private func pairingMode() -> PCLinkDriver.Mode {
        .pairing(macNonce: random32(), token: random32())
    }

    private func updateBrowsing() {
        let wanted = browseEnabled && PCDiscoveryHint.shouldBrowse(
            pairing: pairing,
            paired: peer != nil,
            connected: connected
        )
        if wanted {
            discovery.start()
        } else {
            discovery.stop()
        }
    }

    private func scheduleRetry(immediate: Bool) {
        retryWork?.cancel()
        guard running, !connected, peer != nil || pairing else { return }
        let wait = immediate ? 0 : retry.nextWait()
        let work = DispatchWorkItem { [weak self] in
            self?.lookOrConnect()
        }
        retryWork = work
        queue.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func startTicker() {
        guard tickTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in
            guard let self, self.connected || self.pairing else { return }
            self.apply(self.driver?.tick(now: self.now()) ?? [])
        }
        timer.resume()
        tickTimer = timer
    }

    private func stopTicker() {
        tickTimer?.cancel()
        tickTimer = nil
    }

    private func startPathMonitor() {
        guard !pathStarted else { return }
        pathStarted = true
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                if self.ignoreNextPath {
                    self.ignoreNextPath = false
                    return
                }
                self.retry.reset()
                self.retryWork?.cancel()
                if self.running, !self.connected {
                    self.lookOrConnect()
                }
            }
        }
        pathMonitor.start(queue: queue)
    }

    private func observeWake() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                self.retry.reset()
                self.retryWork?.cancel()
                if self.running, !self.connected {
                    self.lookOrConnect()
                }
            }
        }
    }

    private func setState(_ state: PCLinkState) {
        callbacks.onState(state)
    }

    private static func spanish(_ problem: PCLinkDriver.Problem) -> String {
        switch problem {
        case .pairingMismatch: PCLinkCopy.pairingMismatch
        case .pairingCancelled: PCLinkCopy.pairingCancelled
        case .pairingTimeout: PCLinkCopy.pairingTimeout
        case .pairingFailed: PCLinkCopy.pairingFailed
        case .unexpectedMessage, .badFrame: PCLinkCopy.badFrame
        case .linkLost: PCLinkCopy.lost
        case .authFailed: PCLinkCopy.wrongToken
        }
    }

    private func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func random32() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess)
        return bytes
    }
}
