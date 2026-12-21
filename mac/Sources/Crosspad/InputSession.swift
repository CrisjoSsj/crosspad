import Foundation
import CrosspadCore

enum InputSessionError: Error, CustomStringConvertible {
    case helperMissing
    case handshakeFailed

    var description: String {
        switch self {
        case .helperMissing: "the Crosspad helper app is not installed on the tablet"
        case .handshakeFailed: "the tablet input server did not answer"
        }
    }
}

/// Crosspad's own input server on the tablet (`InputServer.java`, run from the helper APK as the
/// shell user). It owns the virtual mouse and replays timed reports through a jitter buffer,
/// which keeps the pointer smooth over Wi-Fi.
final class InputSession: @unchecked Sendable {
    private static let packageName = "app.crosspad.tablet"
    private static let serverClass = "app.crosspad.tablet.InputServer"
    private static let socketName = "crosspad_input"
    private static let magic = Array("PIN1".utf8)

    /// 50 heartbeats per second keep the tablet's Wi-Fi radio out of power saving (measured: the
    /// first move after a pause went from ~136 ms to ~12 ms median).
    private static let heartbeatInterval: DispatchTimeInterval = .milliseconds(20)

    private let adb: Adb
    private var process: Process?
    private var socket: TCPSocket?
    private var port: UInt16?
    private var heartbeat: DispatchSourceTimer?
    private let awakeLock = NSLock()
    /// Uptime (ns) until which heartbeats are sent; 0 means the radio may sleep.
    private var awakeUntil: UInt64 = 0

    init(adb: Adb) {
        self.adb = adb
    }

    /// Blocking: starts the server from the installed helper APK and connects. Call off the main thread.
    func start(bufferMillis: UInt16, onLost: @escaping @Sendable (String) -> Void) throws {
        let packages = try adb.run(["shell", "pm", "path", Self.packageName])
        guard let apk = packages.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("package:") })?
            .dropFirst("package:".count).trimmingCharacters(in: .whitespaces)
        else { throw InputSessionError.helperMissing }
        process = try adb.spawn(
            ["shell", "CLASSPATH=\(apk)", "app_process", "/", Self.serverClass],
            onOutput: { Log.input.info("server: \($0, privacy: .public)") },
            onExit: { onLost("input server exited with \($0)") })
        let port = try adb.forwardToAbstractSocket(Self.socketName)
        self.port = port
        let socket = try Self.connect(port: port)
        self.socket = socket
        socket.send(InputFrame.config(bufferMillis: bufferMillis))
        startHeartbeat(socket: socket)
        let reader = Thread {
            // The server sends nothing after the handshake; end of stream means it is gone.
            while socket.read(maximum: 256) != nil {}
            onLost("input server connection closed")
        }
        reader.name = "crosspad-input-reader"
        reader.start()
    }

    func sendMouse(dx: Int, dy: Int, wheel: Int = 0, pan: Int = 0, buttons: MouseButtons) {
        guard let socket else { return }
        let sent = Self.now() / 1000
        let reports = HIDMouse.reports(dx: dx, dy: dy, wheel: wheel, pan: pan, buttons: buttons)
        socket.send(reports.flatMap { InputFrame.mouse(sentMicros: sent, report: $0) })
    }

    func setBuffer(millis: UInt16) {
        socket?.send(InputFrame.config(bufferMillis: millis))
    }

    /// Keeps the tablet radio awake for at least `seconds` from now (pointer near the edge).
    func keepAwake(forSeconds seconds: Double) {
        let until = Self.now() + UInt64(seconds * 1_000_000_000)
        awakeLock.withLock { awakeUntil = max(awakeUntil, until) }
    }

    /// While the tablet has the cursor the radio never sleeps.
    func keepAwakeUntilReleased() {
        awakeLock.withLock { awakeUntil = .max }
    }

    /// After returning to the Mac, keep it awake a few seconds in case the cursor comes back.
    func allowSleep(afterSeconds seconds: Double) {
        let until = Self.now() + UInt64(seconds * 1_000_000_000)
        awakeLock.withLock { awakeUntil = until }
    }

    /// Pins the tablet pointer against its return edge (inside the strip), then steps just out of it,
    /// which makes the strip report an exit that arms the way back.
    func parkPointer(at returnEdge: TabletSide) {
        for move in PointerParking.moves(onto: returnEdge) {
            sendMouse(dx: move.dx, dy: move.dy, buttons: [])
        }
    }

    func stop() {
        heartbeat?.cancel()
        heartbeat = nil
        socket?.close()
        socket = nil
        if let port {
            adb.removeForward(port: port)
        }
        port = nil
        process?.terminate()
        process = nil
    }

    private func startHeartbeat(socket: TCPSocket) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "app.crosspad.heartbeat"))
        timer.schedule(deadline: .now(), repeating: Self.heartbeatInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = Self.now()
            if awakeLock.withLock({ now < awakeUntil }) {
                socket.send(InputFrame.heartbeat(sentMicros: now / 1000))
            }
        }
        timer.resume()
        heartbeat = timer
    }

    private static func now() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    private static func connect(port: UInt16) throws -> TCPSocket {
        // adb accepts the local connection before the server listens, then drops it: retry
        // until the server's magic arrives.
        for _ in 0..<50 {
            if let socket = try? TCPSocket(localPort: port) {
                socket.setReadTimeout(1)
                if socket.readExactly(magic.count) == magic {
                    socket.setReadTimeout(nil)
                    return socket
                }
                socket.close()
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw InputSessionError.handshakeFailed
    }
}
