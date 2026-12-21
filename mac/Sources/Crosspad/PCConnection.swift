import Foundation
import Network
import Security
import CrosspadCore

/// TLS 1.3 TCP to the PC. The Mac checks the certificate pin itself and never asks the system to trust it.
final class PCConnection: @unchecked Sendable {
    enum Ending: Equatable {
        case closed
        case certificateRejected
        case failed
    }

    private let queue: DispatchQueue
    private let pinState: PinState
    private var connection: NWConnection?
    private var sendQueue = PCSendQueue()
    private var sending = false
    private var started = false
    private var closed = false

    var onReady: (([UInt8]) -> Void)?
    var onBytes: (([UInt8]) -> Void)?
    var onEnded: ((Ending) -> Void)?

    init(host: String, port: UInt16, pinned: [UInt8]?, queue: DispatchQueue) {
        self.queue = queue
        pinState = PinState(pinned: pinned)
        let parameters = Self.parameters(pinState: pinState, queue: queue)
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? 47811,
            using: parameters
        )
    }

    init(endpoint: NWEndpoint, pinned: [UInt8]?, queue: DispatchQueue) {
        self.queue = queue
        pinState = PinState(pinned: pinned)
        connection = NWConnection(to: endpoint, using: Self.parameters(pinState: pinState, queue: queue))
    }

    func start() {
        queue.async { [self] in
            guard !started, let connection else { return }
            started = true
            connection.stateUpdateHandler = { [weak self] state in
                self?.handle(state)
            }
            connection.start(queue: queue)
        }
    }

    /// Ordered and non-blocking: the caller returns while the bytes wait on this queue.
    func send(_ message: PCMessage) {
        queue.async { [self] in
            guard !closed else { return }
            sendQueue.enqueue(message)
            pump()
        }
    }

    func close() {
        queue.async { [self] in
            finish(.closed)
        }
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            guard let fingerprint = pinState.fingerprint else {
                finish(.certificateRejected)
                return
            }
            onReady?(fingerprint)
            receive()
            pump()
        case .waiting:
            // A refused pin leaves the connection waiting instead of failed.
            if pinState.rejected {
                finish(.certificateRejected)
            }
        case .failed:
            finish(pinState.rejected ? .certificateRejected : .failed)
        case .cancelled:
            finish(.closed)
        default:
            break
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let content, !content.isEmpty {
                self.onBytes?(Array(content))
            }
            if isComplete || error != nil {
                self.finish(.closed)
                return
            }
            self.receive()
        }
    }

    private func pump() {
        guard !sending, !closed, let connection, connection.state == .ready else { return }
        guard let message = sendQueue.dequeue() else { return }
        sending = true
        let payload = Data(PCFrame.encode(message))
        connection.send(content: payload, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.sending = false
            if error != nil {
                self.finish(.failed)
                return
            }
            self.pump()
        })
    }

    private func finish(_ ending: Ending) {
        guard !closed else { return }
        closed = true
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        onEnded?(ending)
    }

    private static func parameters(pinState: PinState, queue: DispatchQueue) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv13)
        // Pin the leaf ourselves. A true result here is not the system's trust decision.
        sec_protocol_options_set_verify_block(security, { _, trust, complete in
            guard let der = leafDER(from: trust) else {
                pinState.rejected = true
                complete(false)
                return
            }
            pinState.fingerprint = PCCertificatePin.fingerprint(ofDER: der)
            let accepted = PCCertificatePin.accepts(der: der, pinned: pinState.pinned)
            pinState.rejected = !accepted
            complete(accepted)
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        return NWParameters(tls: tls, tcp: tcp)
    }

    private static func leafDER(from trust: sec_trust_t) -> [UInt8]? {
        let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
              let leaf = chain.first
        else { return nil }
        return Array(SecCertificateCopyData(leaf) as Data)
    }
}

private final class PinState: @unchecked Sendable {
    let pinned: [UInt8]?
    var fingerprint: [UInt8]?
    var rejected = false

    init(pinned: [UInt8]?) {
        self.pinned = pinned
    }
}
