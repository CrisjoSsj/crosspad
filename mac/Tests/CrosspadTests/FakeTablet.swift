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
    }

    private let queue = DispatchQueue(label: "app.crosspad.tablet.fake")
    private let identity: SecIdentity
    private let fingerprint: [UInt8]
    private let key: [UInt8]
    private let script: Script
    private var listener: NWListener?
    private var connection: NWConnection?
    private var decoder = TabletWifiFrameDecoder()
    private var handshakeBuffer: [UInt8] = []
    private var tabletNonce = (0x20..<0x40).map { UInt8($0) }
    private var proven = false

    private(set) var port: UInt16 = 0
    private(set) var received: [TabletWifiMessage] = []
    private(set) var handshakeBytes = 0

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
            connection?.cancel()
            listener?.cancel()
            connection = nil
            listener = nil
        }
    }

    func dropConnection() {
        queue.sync {
            connection?.cancel()
            connection = nil
        }
    }

    func snapshot() -> [TabletWifiMessage] {
        queue.sync { received }
    }

    func handshakeByteCount() -> Int {
        queue.sync { handshakeBytes }
    }

    private func accept(_ connection: NWConnection) {
        self.connection?.cancel()
        self.connection = connection
        decoder = TabletWifiFrameDecoder()
        handshakeBuffer = []
        proven = false
        connection.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                self?.sendHello()
                self?.receive()
            }
        }
        connection.start(queue: queue)
    }

    private func sendHello() {
        if script == .noKey {
            sendRaw(Array("CPW1".utf8) + [0] + tabletNonce)
            queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.connection?.cancel()
            }
            return
        }
        sendRaw(Array("CPW1".utf8) + [1] + tabletNonce)
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let content, !content.isEmpty {
                self.handle(Array(content))
            }
            if isComplete || error != nil { return }
            self.receive()
        }
    }

    private func handle(_ bytes: [UInt8]) {
        if !proven {
            handshakeBytes += bytes.count
            handshakeBuffer.append(contentsOf: bytes)
            guard handshakeBuffer.count >= 64 else { return }
            let macNonce = Array(handshakeBuffer.prefix(32))
            let macProof = Array(handshakeBuffer[32..<64])
            let rest = Array(handshakeBuffer.dropFirst(64))
            handshakeBuffer = []
            let expected = TabletWifiAuth.macProof(
                key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
            guard macProof == expected else {
                connection?.cancel()
                return
            }
            if script == .wrongProof {
                sendRaw([UInt8](repeating: 0x11, count: 32))
                return
            }
            sendRaw(TabletWifiAuth.tabletProof(
                key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint))
            proven = true
            sendGreeting()
            if !rest.isEmpty {
                handleFrames(rest)
            }
            return
        }
        handleFrames(bytes)
    }

    private func handleFrames(_ bytes: [UInt8]) {
        guard let messages = try? decoder.feed(bytes) else {
            connection?.cancel()
            return
        }
        for message in messages {
            received.append(message)
            act(on: message)
        }
    }

    private func act(on message: TabletWifiMessage) {
        switch message {
        case .command(.hello):
            if script != .silentAfterGreeting {
                sendGreeting()
            }
        case .tabletHasCursor(true):
            if script == .dropWhenCursorArrives {
                connection?.cancel()
            }
        default:
            break
        }
    }

    private func sendGreeting() {
        sendRaw(Array("PNT1".utf8) + [4, 0, 1])
    }

    private func sendRaw(_ bytes: [UInt8]) {
        connection?.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }
}

enum FakeTabletError: Error {
    case identity
    case listen
}
