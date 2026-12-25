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
    /// Certificate or token is wrong. The text stays until the person pairs again or forgets.
    case attention(String)
}

/// A PC seen on the local network. The id is the Bonjour hint, not proof of identity.
public struct PCFound: Equatable, Sendable {
    public var name: String
    public var id: String

    public init(name: String, id: String) {
        self.name = name
        self.id = id
    }
}

public struct PCLinkCallbacks: Sendable {
    public var onState: @Sendable (PCLinkState) -> Void
    public var onCode: @Sendable (String) -> Void
    public var onAction: @Sendable (PCSessionAction) -> Void
    public var onError: @Sendable (String) -> Void
    public var onFound: @Sendable ([PCFound]) -> Void
    public var onPermissionNeeded: @Sendable () -> Void
    /// Which computer is the main one, when it is read from the store and each time it changes.
    public var onMain: @Sendable (PCComputer) -> Void
    /// Whether the connected PC types characters sent as text.
    public var onTypesText: @Sendable (Bool) -> Void

    public init(
        onState: @escaping @Sendable (PCLinkState) -> Void = { _ in },
        onCode: @escaping @Sendable (String) -> Void = { _ in },
        onAction: @escaping @Sendable (PCSessionAction) -> Void = { _ in },
        onError: @escaping @Sendable (String) -> Void = { _ in },
        onFound: @escaping @Sendable ([PCFound]) -> Void = { _ in },
        onPermissionNeeded: @escaping @Sendable () -> Void = {},
        onMain: @escaping @Sendable (PCComputer) -> Void = { _ in },
        onTypesText: @escaping @Sendable (Bool) -> Void = { _ in }
    ) {
        self.onState = onState
        self.onCode = onCode
        self.onAction = onAction
        self.onError = onError
        self.onFound = onFound
        self.onPermissionNeeded = onPermissionNeeded
        self.onMain = onMain
        self.onTypesText = onTypesText
    }
}

/// Public face of the Mac–PC link: start, pair, send input, and forget.
public final class PCLink: @unchecked Sendable {
    public static let defaultPort: UInt16 = 47811

    private struct Candidate {
        var found: PCFound
        var host: String?
        var port: UInt16
        var endpoint: NWEndpoint?
    }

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
    private var attemptStarted = false
    private var pairingSawReady = false
    private var pairingFailureText: String?
    private var running = false
    private var connected = false
    private var lastHost: String?
    private var lastPort: UInt16 = defaultPort
    private var lastEndpoint: NWEndpoint?
    private var peerName = "Laptop"
    private var retry = PCRetryPolicy()
    private var retryWork: DispatchWorkItem?
    private var tickTimer: DispatchSourceTimer?
    private var scheduledTick: TimeInterval = 0
    private var pathStarted = false
    private var wakeObserver: NSObjectProtocol?
    private var allowsPCControl = false
    /// Mac edge that faces the PC. The PC placement is the opposite.
    private var macEdgeFacingPC: TabletSide = .right
    private var macDesktopWidth: UInt16 = 0
    private var macLocked = false
    private var ignoreNextPath = true
    private var connectTimeout: DispatchWorkItem?
    private var lookTimeout: DispatchWorkItem?
    private var candidates: [String: Candidate] = [:]
    private var lastReportedError: String?
    private var stuckProblem: String?

    public init(
        store: PCStoring = PCKeyStore(),
        callbacks: PCLinkCallbacks = PCLinkCallbacks(),
        browse: Bool = true
    ) {
        self.store = store
        self.callbacks = callbacks
        browseEnabled = browse
        discovery = PCDiscovery(queue: queue)
        discovery.onHits = { [weak self] hits in
            guard let self else { return }
            self.queue.async { self.hitsChanged(hits) }
        }
    }

    public func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            peer = store.load()
            startPathMonitor()
            observeWake()
            if let peer {
                callbacks.onMain(peer.main.computer)
                setState(.looking)
                lookOrConnect()
            } else {
                // Started only for a paired laptop, so the person said no to the keychain question.
                stick(PCLinkCopy.keyUnreadable)
            }
        }
    }

    public func stop() {
        queue.async { [self] in
            running = false
            stuckProblem = nil
            pairing = false
            attemptStarted = false
            retryWork?.cancel()
            lookTimeout?.cancel()
            discovery.stop()
            closeConnection()
            stopTicker()
            setState(.stopped)
        }
    }

    public func pair(host: String? = nil, port: UInt16 = defaultPort, name: String = "Laptop") {
        queue.async { [self] in
            running = true
            pairing = true
            attemptStarted = host != nil
            pairingSawReady = false
            pairingFailureText = nil
            lastReportedError = nil
            stuckProblem = nil
            peerName = name
            lastHost = host
            lastPort = port
            lastEndpoint = nil
            candidates = [:]
            startPathMonitor()
            observeWake()
            setState(.pairing)
            publishFound()
            refreshTicker()
            if let host {
                open(host: host, port: port, pinned: nil, mode: pairingMode())
            } else {
                updateBrowsing()
                armLookTimeout()
            }
        }
    }

    /// Connects to the PC the person picked from the list. Later browse hits do not replace it.
    public func choosePC(id: String) {
        queue.async { [self] in
            guard pairing, !attemptStarted, let candidate = candidates[id] else { return }
            attemptStarted = true
            lookTimeout?.cancel()
            peerName = candidate.found.name
            lastHost = candidate.host
            lastPort = candidate.port
            lastEndpoint = candidate.endpoint
            if let host = candidate.host {
                open(host: host, port: candidate.port, pinned: nil, mode: pairingMode())
            } else if let endpoint = candidate.endpoint {
                open(endpoint: endpoint, pinned: nil, mode: pairingMode())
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
            if pairing {
                finishFailedPairing(text: pairingFailureText ?? PCLinkCopy.pairingCancelled)
            }
            closeConnection()
            restIfUnpaired()
            updateBrowsing()
            refreshTicker()
        }
    }

    public func forget() {
        queue.async { [self] in
            pairing = false
            attemptStarted = false
            stuckProblem = nil
            lastReportedError = nil
            lookTimeout?.cancel()
            closeConnection()
            try? store.forget()
            peer = nil
            retry.reset()
            restIfUnpaired()
            updateBrowsing()
            refreshTicker()
            setState(.stopped)
        }
    }

    public func chooseMain(_ computer: PCComputer) {
        queue.async { [self] in
            if connected {
                apply(driver?.chooseMain(computer, now: now()) ?? [])
            } else {
                chooseMainAlone(computer)
            }
        }
    }

    /// Nobody to ask: the choice is stored and the next connection settles it with the PC.
    private func chooseMainAlone(_ computer: PCComputer) {
        guard var peer, peer.main.computer != computer, peer.main.change < UInt32.max else { return }
        guard computer == .mac || allowsPCControl else {
            callbacks.onPermissionNeeded()
            return
        }
        peer.main = PCMainChoice(change: peer.main.change + 1, computer: computer)
        do {
            try store.save(peer)
        } catch {
            reportOnce(PCLinkCopy.storeFailed)
            return
        }
        self.peer = peer
        callbacks.onMain(computer)
        // A connection being opened was given the previous choice.
        guard running, !pairing else { return }
        closeConnection()
        lookOrConnect()
    }

    /// A locked Mac refuses the cursor. Kept here because each connection starts a new session.
    public func setMacLocked(_ locked: Bool) {
        queue.async { [self] in
            macLocked = locked
            apply(driver?.sessionInput(.desktopLocked(locked), now: now()) ?? [])
        }
    }

    /// One entry for crossings, emergency, pointer moves, lock and the cursor being pushed out.
    public func handle(_ input: PCSessionInput) {
        queue.async { [self] in
            apply(driver?.sessionInput(input, now: now()) ?? [])
        }
    }

    public func allowPCControl(_ allowed: Bool) {
        queue.async { [self] in
            allowsPCControl = allowed
            apply(driver?.setAllowsPCControl(allowed, now: now()) ?? [])
        }
    }

    /// Mac edge that faces the PC. The PC is told the opposite edge at once if connected.
    public func setMacEdge(_ side: TabletSide) {
        queue.async { [self] in
            macEdgeFacingPC = side
            apply(driver?.setMacEdge(side) ?? [])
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

    /// Loopback tests inject a found PC without asking for local-network permission.
    func noteFound(name: String, id: String, host: String, port: UInt16) {
        queue.async { [self] in
            guard pairing else { return }
            candidates[id] = Candidate(
                found: PCFound(name: name, id: id),
                host: host,
                port: port,
                endpoint: nil
            )
            lookTimeout?.cancel()
            publishFound()
        }
    }

    private func lookOrConnect() {
        guard running else { return }
        if pairing {
            guard attemptStarted else {
                updateBrowsing()
                return
            }
            if let lastHost {
                open(host: lastHost, port: lastPort, pinned: nil, mode: pairingMode())
            } else if let lastEndpoint {
                open(endpoint: lastEndpoint, pinned: nil, mode: pairingMode())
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

    private func hitsChanged(_ hits: [PCDiscovery.Hit]) {
        guard running, !connected else { return }
        if pairing {
            var next: [String: Candidate] = [:]
            for hit in hits {
                next[hit.hint.id] = Candidate(
                    found: PCFound(name: hit.name, id: hit.hint.id),
                    host: nil,
                    port: Self.defaultPort,
                    endpoint: hit.endpoint
                )
            }
            candidates = next
            if candidates.isEmpty {
                armLookTimeout()
            } else {
                lookTimeout?.cancel()
            }
            publishFound()
            return
        }
        guard let peer else { return }
        guard let hit = hits.first(where: { $0.hint.matches(fingerprint: peer.fingerprint) }) else { return }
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
        refreshTicker()
    }

    private func ready(_ fingerprint: [UInt8]) {
        connectTimeout?.cancel()
        if pairing { pairingSawReady = true }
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

    private func armLookTimeout() {
        lookTimeout?.cancel()
        guard pairing, !attemptStarted, candidates.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pairing, !self.attemptStarted, self.candidates.isEmpty else { return }
            self.finishFailedPairing(text: PCLinkCopy.noPC)
            self.updateBrowsing()
            self.refreshTicker()
        }
        lookTimeout = work
        queue.asyncAfter(deadline: .now() + PCLinkLimits.searchSeconds, execute: work)
    }

    private func ended(_ ending: PCConnection.Ending) {
        let wasPairing = pairing
        // A refused pin never reached the driver handshake; do not also call it a wrong token.
        if ending != .certificateRejected {
            apply(driver?.peerClosed() ?? [])
        }
        connected = false
        connection = nil
        driver = nil
        if ending == .certificateRejected {
            stick(PCLinkCopy.certificateChanged)
        } else if wasPairing, pairing {
            finishFailedPairing(text: pairingFailureText ?? (pairingSawReady ? PCLinkCopy.pairingFailed : PCLinkCopy.noPC))
        }
        if running, peer != nil, !pairing {
            if stuckProblem == nil {
                setState(.lost)
            }
            scheduleRetry(immediate: false)
        }
        updateBrowsing()
        refreshTicker()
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
                    attemptStarted = false
                    stored = true
                } catch {
                    reportOnce(PCLinkCopy.storeFailed)
                }
            case .session(let action):
                callbacks.onAction(action)
            case .main(let choice):
                callbacks.onMain(choice.computer)
                if var peer {
                    peer.main = choice
                    do {
                        try store.save(peer)
                    } catch {
                        reportOnce(PCLinkCopy.storeFailed)
                    }
                    self.peer = peer
                }
            case .connected:
                connected = true
                retry.reset()
                // Still queued when something else, such as the PC showing up, connected first.
                retryWork?.cancel()
                stuckProblem = nil
                lastReportedError = nil
                callbacks.onTypesText(driver?.typesText ?? false)
                setState(.connected)
                updateBrowsing()
            case .error(let problem):
                let text = Self.spanish(problem)
                reportOnce(text)
                if pairing {
                    pairingFailureText = text
                }
                if problem == .authFailed {
                    stick(text)
                }
            case .permissionNeeded:
                callbacks.onPermissionNeeded()
            case .close:
                shouldClose = true
            }
        }
        if shouldClose {
            connected = false
            closeConnection()
            if stored {
                lookOrConnect()
            } else if pairing {
                finishFailedPairing(text: pairingFailureText ?? (pairingSawReady ? PCLinkCopy.pairingFailed : PCLinkCopy.noPC))
            } else if running, peer != nil {
                if stuckProblem == nil {
                    setState(.lost)
                }
                scheduleRetry(immediate: false)
            }
            updateBrowsing()
        } else if stored {
            closeConnection()
            lookOrConnect()
        }
        refreshTicker()
    }

    private func finishFailedPairing(text: String) {
        pairing = false
        attemptStarted = false
        retryWork?.cancel()
        lookTimeout?.cancel()
        reportOnce(text)
        setState(.attention(text))
        restIfUnpaired()
    }

    /// After a pairing that did not stick, an unpaired Mac goes back to costing nothing.
    private func restIfUnpaired() {
        guard peer == nil, !pairing else { return }
        running = false
        retryWork?.cancel()
        lookTimeout?.cancel()
        discovery.stop()
        stopTicker()
        if pathStarted {
            pathMonitor.cancel()
            pathStarted = false
            ignoreNextPath = true
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    private func stick(_ text: String) {
        stuckProblem = text
        reportOnce(text)
        setState(.attention(text))
    }

    private func closeConnection() {
        // Closing from this side must still bring the cursor home and lift what is held.
        for case .session(let action) in driver?.peerClosed() ?? [] {
            callbacks.onAction(action)
        }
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
            returnEdge: macEdgeFacingPC
        )
        _ = driver.sessionInput(.desktopWidth(macDesktopWidth), now: now())
        _ = driver.sessionInput(.desktopLocked(macLocked), now: now())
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

    private func publishFound() {
        let list = candidates.values.map(\.found).sorted { $0.name < $1.name }
        callbacks.onFound(list)
    }

    private func scheduleRetry(immediate: Bool) {
        retryWork?.cancel()
        guard running, !connected, peer != nil, !pairing else { return }
        let wait = immediate ? 0 : retry.nextWait()
        let work = DispatchWorkItem { [weak self] in
            self?.lookOrConnect()
        }
        retryWork = work
        queue.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func refreshTicker() {
        let live = running && (pairing || connected)
        guard live else {
            stopTicker()
            scheduledTick = 0
            return
        }
        let away = driver?.session.state.cursorIsAway ?? false
        let interval = PCLinkPace.interval(cursorAway: away)
        let leeway = PCLinkPace.leeway(cursorAway: away)
        if tickTimer != nil, scheduledTick == interval { return }
        stopTicker()
        scheduledTick = interval
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now() + interval,
            repeating: interval,
            leeway: .milliseconds(Int((leeway * 1000).rounded()))
        )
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
        if let stuckProblem {
            switch state {
            case .connected, .stopped, .pairing, .showingCode:
                callbacks.onState(state)
            default:
                callbacks.onState(.attention(stuckProblem))
            }
            return
        }
        callbacks.onState(state)
    }

    private func reportOnce(_ text: String) {
        guard lastReportedError != text else { return }
        lastReportedError = text
        callbacks.onError(text)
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
