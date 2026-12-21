import Foundation
import CrosspadCore

enum EdgeLinkError: Error, CustomStringConvertible {
    case helperNotRunning

    var description: String {
        "the Crosspad helper on the tablet did not answer (is its accessibility service on?)"
    }
}

/// Receives hover events from the tablet's edge strip through `adb forward`.
final class EdgeLinkClient: @unchecked Sendable {
    private static let socketName = "crosspad_edge"

    private let adb: Adb
    private var socket: TCPSocket?
    private var port: UInt16?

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
        var decoder = EdgeEventDecoder()
        // When the helper is not running, adb closes the connection at once and no magic arrives.
        guard let firstEvents = try? Self.readGreeting(from: socket, decoder: &decoder) else {
            socket.close()
            adb.removeForward(port: port)
            self.port = nil
            throw EdgeLinkError.helperNotRunning
        }
        socket.setReadTimeout(nil)
        self.socket = socket
        // Deliver the greeting before the reader starts, so later availability cannot be overtaken.
        firstEvents.forEach(onEvent)
        let handshakeDecoder = decoder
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
