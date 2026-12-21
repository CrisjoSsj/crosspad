import CryptoKit
import Foundation
import Network
import Security
@testable import CrosspadCore

/// Loopback stand-in for the Windows listener. Speaks version 1 over TLS 1.3.
final class FakePC: @unchecked Sendable {
    enum Script {
        case pairThenServe
        case wrongCommitment
        case rejectToken
        case silentAfterWelcome
        case closeMidFrame
        case oversizedFrame
        case recordOnly
    }

    private let queue = DispatchQueue(label: "app.crosspad.pc.fake")
    private let identity: SecIdentity
    private let fingerprint: [UInt8]
    private let script: Script
    private var listener: NWListener?
    private var connection: NWConnection?
    private var decoder = PCFrameDecoder()
    private var pcNonce = [UInt8](repeating: 0x33, count: 32)
    private var macNonce: [UInt8] = []
    private var tokenHash: [UInt8]?
    private var macConfirmed = false
    private var pcConfirmed = false
    private var storedMain = PCMainChoice(change: 0, computer: .mac)

    private(set) var port: UInt16 = 0
    private(set) var received: [PCMessage] = []
    private(set) var receivedAppBytes = 0
    var expectedToken: [UInt8]?

    init(identity: SecIdentity, fingerprint: [UInt8], script: Script) {
        self.identity = identity
        self.fingerprint = fingerprint
        self.script = script
    }

    func start() throws {
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv13)
        guard let local = sec_identity_create(identity) else {
            throw FakePCError.identity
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
            throw FakePCError.listen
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

    /// Cuts the connection and keeps listening, like a short network failure.
    func dropConnection() {
        queue.sync {
            connection?.cancel()
            connection = nil
        }
    }

    func confirmCode() {
        queue.async { [self] in
            pcConfirmed = true
            send(.pairConfirmFromPC)
            sendTokenIfReady()
        }
    }

    private func accept(_ connection: NWConnection) {
        self.connection?.cancel()
        self.connection = connection
        decoder = PCFrameDecoder()
        connection.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                self?.receive()
            }
        }
        connection.start(queue: queue)
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let content, !content.isEmpty {
                self.receivedAppBytes += content.count
                if self.script == .recordOnly {
                    return
                }
                self.handle(Array(content))
            }
            if isComplete || error != nil { return }
            self.receive()
        }
    }

    private func handle(_ bytes: [UInt8]) {
        guard let messages = try? decoder.feed(bytes) else {
            connection?.cancel()
            return
        }
        for message in messages {
            received.append(message)
            act(on: message)
        }
    }

    private func act(on message: PCMessage) {
        switch message {
        case .hello(_, .pair):
            if script == .wrongCommitment {
                send(.pairCommit([UInt8](repeating: 0x00, count: 32)))
            } else {
                send(.pairCommit(PCPairing.commitment(pcNonce: pcNonce)))
            }
        case .pairNonce(let nonce):
            macNonce = nonce
            send(.pairReveal(pcNonce))
        case .pairConfirmFromMac:
            macConfirmed = true
            sendTokenIfReady()
        case .pairToken(let token):
            tokenHash = sha256(token)
            expectedToken = token
            send(.paired)
        case .hello(_, .authenticate(let token)):
            if script == .rejectToken || tokenHash.map({ $0 != sha256(token) }) ?? true {
                queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.connection?.cancel()
                }
                return
            }
            if script == .closeMidFrame {
                // Finish WELCOME first so the close is a live link cut, not a refused token.
                connection?.send(
                    content: Data(PCFrame.encode(.welcome(version: 1, availability: 1))),
                    completion: .contentProcessed { [weak self] _ in
                        self?.sendRaw([0x84])
                        self?.connection?.cancel()
                    }
                )
                return
            }
            send(.welcome(version: 1, availability: 1))
            if script == .oversizedFrame {
                sendRaw([0x84, 0x10, 0x01])
                return
            }
        case .main(let change, let computer):
            storedMain = PCMainControl.winner(
                local: storedMain,
                peer: PCMainChoice(change: change, computer: computer)
            )
            send(.main(change: storedMain.change, computer: storedMain.computer))
            send(.mainOK(change: storedMain.change))
        case .ping:
            if script != .silentAfterWelcome {
                send(.pong)
            }
        default:
            break
        }
    }

    private func sendTokenIfReady() {
        guard macConfirmed, pcConfirmed else { return }
    }

    private func send(_ message: PCMessage) {
        sendRaw(PCFrame.encode(message))
    }

    private func sendRaw(_ bytes: [UInt8]) {
        connection?.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    private func sha256(_ bytes: [UInt8]) -> [UInt8] {
        Array(SHA256.hash(data: Data(bytes)))
    }
}

enum FakePCError: Error {
    case identity
    case listen
}
