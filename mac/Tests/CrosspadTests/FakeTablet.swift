import Foundation
import Network
import Security
@testable import CrosspadCore

/// Loopback stand-in for the tablet helper. Speaks the app Wi-Fi handshake, then the helper greeting.
final class FakeTablet: @unchecked Sendable {
    enum Script {
        case serve
        case wrongProof
        case noKey
        case silentAfterGreeting
        case dropWhenCursorArrives
        /// TLS comes up, then the helper never speaks.
        case silentHandshake
        /// Holds the tablet proof so a cancel can land in the middle of the handshake.
        case holdProof
        /// Greeting, then switched off, so a stale accepting must not arrive afterwards.
        case switchedOffAfterGreeting
    }

    private let queue = DispatchQueue(label: "app.crosspad.tablet.fake")
    private let identity: SecIdentity
    private let fingerprint: [UInt8]
    private let key: [UInt8]
    private let script: Script
    private var listener: NWListener?
    private var sessions: [Session] = []
    private var proven: Session?
    private var tabletNonce = (0x20..<0x40).map { UInt8($0) }
    private var proofHold = DispatchSemaphore(value: 0)

    private(set) var port: UInt16 = 0
    private(set) var received: [TabletWifiMessage] = []

    init(identity: SecIdentity, fingerprint: [UInt8], key: [UInt8], script: Script) {
        self.identity = identity
        self.fingerprint = fingerprint
        self.key = key
        self.script = script
    }

    func start() throws {
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv13)
        guard let local = sec_identity_create(identity) else {
            throw FakeTabletError.identity
        }
        sec_protocol_options_set_local_identity(security, local)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                self?.port = listener.port?.rawValue ?? 0
                ready.signal()
            }
            if case .failed = state {
                ready.signal()
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
        self.listener = listener
        guard ready.wait(timeout: .now() + 3) == .success, port != 0 else {
            throw FakeTabletError.listen
        }
    }

    func stop() {
        queue.sync {
            sessions.forEach { $0.connection.cancel() }
            listener?.cancel()
            sessions = []
            proven = nil
            listener = nil
        }
    }

    func dropConnection() {
        queue.sync {
            proven?.connection.cancel()
            proven = nil
        }
    }

    /// Lets a held tablet proof go out, so a late handshake can still finish if the Mac did not cancel.
    func releaseProof() {
        proofHold.signal()
    }

    func snapshot() -> [TabletWifiMessage] {
        queue.sync { received }
    }

    func handshakeByteCount() -> Int {
        queue.sync { sessions.reduce(0) { $0 + $1.handshakeBytes } }
    }

    func provenCount() -> Int {
        queue.sync { proven == nil ? 0 : 1 }
    }

    private func accept(_ connection: NWConnection) {
        let session = Session(connection: connection)
        sessions.append(session)
        connection.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                self?.sendHello(session)
                self?.receive(session)
            }
        }
        connection.start(queue: queue)
    }

    private func sendHello(_ session: Session) {
        if script == .silentHandshake { return }
        if script == .noKey {
            sendRaw(session, Array("CPW1".utf8) + [0] + tabletNonce)
            queue.asyncAfter(deadline: .now() + 0.05) {
                session.connection.cancel()
            }
            return
        }
        sendRaw(session, Array("CPW1".utf8) + [1] + tabletNonce)
    }

    private func receive(_ session: Session) {
        session.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let content, !content.isEmpty {
                self.handle(session, Array(content))
            }
            if isComplete || error != nil {
                session.closed = true
                return
            }
            self.receive(session)
        }
    }

    private func handle(_ session: Session, _ bytes: [UInt8]) {
        if !session.proven {
            session.handshakeBytes += bytes.count
            session.handshakeBuffer.append(contentsOf: bytes)
            guard session.handshakeBuffer.count >= 64 else { return }
            let macNonce = Array(session.handshakeBuffer.prefix(32))
            let macProof = Array(session.handshakeBuffer[32..<64])
            let rest = Array(session.handshakeBuffer.dropFirst(64))
            session.handshakeBuffer = []
            let expected = TabletWifiAuth.macProof(
                key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
            guard macProof == expected else {
                session.connection.cancel()
                return
            }
            if script == .wrongProof {
                sendRaw(session, [UInt8](repeating: 0x11, count: 32))
                return
            }
            if script == .holdProof, session === sessions.first {
                session.pendingProof = (macNonce, rest)
                DispatchQueue.global().async { [weak self] in
                    guard let self else { return }
                    self.proofHold.wait()
                    self.queue.async { [weak self] in
                        self?.finishProof(session)
                    }
                }
                return
            }
            finishProof(session, macNonce: macNonce, rest: rest)
            return
        }
        handleFrames(session, bytes)
    }

    private func finishProof(_ session: Session) {
        guard let pending = session.pendingProof else { return }
        session.pendingProof = nil
        finishProof(session, macNonce: pending.macNonce, rest: pending.rest)
    }

    private func finishProof(_ session: Session, macNonce: [UInt8], rest: [UInt8]) {
        guard !session.closed else { return }
        sendRaw(session, TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint))
        session.proven = true
        proven?.connection.cancel()
        proven = session
        sendGreeting(session)
        if !rest.isEmpty {
            handleFrames(session, rest)
        }
    }

    private func handleFrames(_ session: Session, _ bytes: [UInt8]) {
        guard let messages = try? session.decoder.feed(bytes) else {
            session.connection.cancel()
            return
        }
        for message in messages {
            received.append(message)
            act(session, on: message)
        }
    }

    private func act(_ session: Session, on message: TabletWifiMessage) {
        switch message {
        case .command(.hello):
            if script != .silentAfterGreeting {
                sendGreeting(session)
            }
        case .tabletHasCursor(true):
            if script == .dropWhenCursorArrives {
                session.connection.cancel()
            }
        default:
            break
        }
    }

    private func sendGreeting(_ session: Session) {
        sendRaw(session, Array("PNT1".utf8) + [4, 0, 1])
        if script == .switchedOffAfterGreeting {
            sendRaw(session, [4, 0, 0])
        }
    }

    private func sendRaw(_ session: Session, _ bytes: [UInt8]) {
        session.connection.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }
}

private final class Session: @unchecked Sendable {
    let connection: NWConnection
    var decoder = TabletWifiFrameDecoder()
    var handshakeBuffer: [UInt8] = []
    var handshakeBytes = 0
    var proven = false
    var closed = false
    var pendingProof: (macNonce: [UInt8], rest: [UInt8])?

    init(connection: NWConnection) {
        self.connection = connection
    }
}

enum FakeTabletError: Error {
    case identity
    case listen
}
