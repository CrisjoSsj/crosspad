import Foundation
import CrosspadCore

enum EdgeLinkError: Error, Equatable, CustomStringConvertible {
    case helperNotRunning
    case noKey
    case proofFailed

    var description: String {
        switch self {
        case .helperNotRunning:
            "the Crosspad helper on the tablet did not answer (is its accessibility service on?)"
        case .noKey:
            TabletAuth.noKeyStatus
        case .proofFailed:
            TabletAuth.proofFailedStatus
        }
    }
}

/// Receives hover events from the tablet's edge strip through `adb forward`.
final class EdgeLinkClient: @unchecked Sendable {
    private static let socketName = "crosspad_edge"

    private let adb: Adb
    private var socket: TCPSocket?
    private var port: UInt16?
    private var decoder = EdgeEventDecoder()
    /// Hover or availability that arrived while waiting for the proof.
    private var pendingEvents: [HelperEvent] = []

    init(adb: Adb) {
        self.adb = adb
    }

    /// Blocking: connects and checks the helper's magic. Call off the main thread.
    func start(onEvent: @escaping @Sendable (HelperEvent) -> Void,
               onLost: @escaping @Sendable (String) -> Void) throws {
        let port = try adb.forwardToAbstractSocket(Self.socketName)
        self.port = port
        let socket = try TCPSocket(localPort: port)
        socket.setReadTimeout(2)
        decoder = EdgeEventDecoder()
        pendingEvents = []
        // When the helper is not running, adb closes the connection at once and no magic arrives.
        guard let firstEvents = try? Self.readGreeting(from: socket, decoder: &decoder) else {
            socket.close()
            adb.removeForward(port: port)
            self.port = nil
            throw EdgeLinkError.helperNotRunning
        }
        self.socket = socket
        // Deliver the greeting before the reader starts, so later availability cannot be overtaken.
        firstEvents.forEach(onEvent)
    }

    /// Wireless only: prove the tablet before scrcpy, input, clipboard or linksUp.
    func proveIdentity(key: [UInt8]) throws {
        guard let socket else { throw EdgeLinkError.helperNotRunning }
        var flow = WifiAuthFlow()
        let nonce = TabletKeyStore.randomBytes()
        guard flow.start(hasKey: true, nonce: nonce) == [.sendChallenge(nonce)] else {
            throw EdgeLinkError.proofFailed
        }
        socket.sendNow(TabletAuth.challengeMessage(nonce))
        socket.setReadTimeout(TabletAuth.wifiTimeout)
        let deadline = Date().addingTimeInterval(TabletAuth.wifiTimeout)
        var answer: TabletAuthAnswer = .timeout
        while Date() < deadline {
            guard let bytes = socket.read(maximum: 64) else {
                answer = Date() >= deadline ? .timeout : .linkLost
                break
            }
            let events = try decoder.feed(bytes)
            var sawAnswer = false
            for event in events {
                switch event {
                case .proof(let proof):
                    answer = .proof(proof)
                    sawAnswer = true
                case .noKey:
                    answer = .noKey
                    sawAnswer = true
                case .edge, .availability:
                    pendingEvents.append(event)
                }
            }
            if sawAnswer { break }
        }
        switch flow.handle(answer, key: key) {
        case [.trusted]:
            return
        case [.rejected(.noKey)]:
            throw EdgeLinkError.noKey
        default:
            throw EdgeLinkError.proofFailed
        }
    }

    /// Starts the hover reader after identity, or at once on a cable adb link.
    func startReader(onEvent: @escaping @Sendable (HelperEvent) -> Void,
                     onLost: @escaping @Sendable (String) -> Void) {
        guard let socket else { return }
        socket.setReadTimeout(nil)
        let handshakeDecoder = decoder
        let earlyEvents = pendingEvents
        pendingEvents = []
        earlyEvents.forEach(onEvent)
        let reader = Thread {
            var decoder = handshakeDecoder
            while let bytes = socket.read(maximum: 256) {
                do {
                    for event in try decoder.feed(bytes) {
                        onEvent(event)
                    }
                } catch {
                    onLost("helper sent invalid data: \(error)")
                    return
                }
            }
            onLost("helper connection closed")
        }
        reader.name = "crosspad-edge-reader"
        reader.start()
    }

    /// The greeting is `PNT1` plus one availability frame, and a read may return only part of it.
    private static func readGreeting(from socket: TCPSocket, decoder: inout EdgeEventDecoder) throws -> [HelperEvent] {
        var events: [HelperEvent] = []
        while !events.contains(where: { if case .availability = $0 { true } else { false } }) {
            guard let bytes = socket.read(maximum: 64) else { throw EdgeLinkError.helperNotRunning }
            events += try decoder.feed(bytes)
        }
        return events
    }

    func send(_ command: HelperCommand) {
        socket?.send([command.byte])
    }

    func stop() {
        socket?.close()
        socket = nil
        if let port {
            adb.removeForward(port: port)
        }
        port = nil
    }
}
