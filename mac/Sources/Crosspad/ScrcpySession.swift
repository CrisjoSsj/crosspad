import Foundation
import CrosspadCore

enum ScrcpySessionError: Error, CustomStringConvertible {
    case serverNotFound([String])
    case versionUnknown
    case handshakeFailed

    var description: String {
        switch self {
        case let .serverNotFound(paths): "scrcpy-server not found in \(paths.joined(separator: ", "))"
        case .versionUnknown: "could not read the scrcpy version (scrcpy --version)"
        case .handshakeFailed: "scrcpy-server did not answer on its control socket"
        }
    }
}

/// A control-only scrcpy-server on the tablet that exposes a virtual HID mouse.
/// Uses the user's installed scrcpy, so the server jar always matches its version.
final class ScrcpySession: @unchecked Sendable {
    private static let keyboardID: UInt16 = 2
    private static let remoteJar = "/data/local/tmp/crosspad-scrcpy.jar"
    private static let serverJarCandidates = [
        "/opt/homebrew/share/scrcpy/scrcpy-server",
        "/usr/local/share/scrcpy/scrcpy-server",
    ]
    private static let scrcpyCandidates = ["/opt/homebrew/bin/scrcpy", "/usr/local/bin/scrcpy"]

    private let adb: Adb
    private let scid = String(format: "%08x", UInt32.random(in: 0...0x7FFF_FFFF))
    private var process: Process?
    private var socket: TCPSocket?
    private var port: UInt16?

    init(adb: Adb) {
        self.adb = adb
    }

    /// Blocking: pushes and starts the server, connects and creates the mouse. Call off the main thread.
    func start(onClipboard: @escaping @Sendable (String) -> Void,
               onLost: @escaping @Sendable (String) -> Void) throws {
        let jar = try Self.serverJar()
        let version = try Self.scrcpyVersion()
        try adb.run(["push", jar, Self.remoteJar])
        process = try adb.spawn(
            ["shell", "CLASSPATH=\(Self.remoteJar)", "app_process", "/", "com.genymobile.scrcpy.Server", version,
             "scid=\(scid)", "tunnel_forward=true", "video=false", "audio=false", "control=true",
             "send_device_meta=false", "cleanup=true", "power_on=false", "log_level=info"],
            onOutput: { Log.scrcpy.info("server: \($0, privacy: .public)") },
            onExit: { onLost("scrcpy-server exited with \($0)") })
        let port = try adb.forwardToAbstractSocket("scrcpy_\(scid)")
        self.port = port
        let socket = try Self.connect(port: port)
        self.socket = socket
        socket.send(ScrcpyControl.uhidCreate(
            id: Self.keyboardID, vendorID: 0x18D1, productID: 0x5001, name: "Crosspad keyboard",
            reportDescriptor: HIDKeyboard.reportDescriptor))
        let reader = Thread {
            // The server reports tablet clipboard changes; end of stream means it is gone.
            var decoder = DeviceMessageDecoder()
            while let bytes = socket.read(maximum: 4096) {
                do {
                    for case let .clipboard(text) in try decoder.feed(bytes) {
                        onClipboard(text)
                    }
                } catch {
                    onLost("scrcpy-server sent invalid data: \(error)")
                    return
                }
            }
            onLost("scrcpy control socket closed")
        }
        reader.name = "crosspad-scrcpy-reader"
        reader.start()
    }

    func sendClipboard(_ text: String) {
        socket?.send(ScrcpyControl.setClipboard(text, paste: false))
    }

    func sendText(_ text: String) {
        socket?.send(ScrcpyControl.injectText(text))
    }

    func sendKeyboard(_ report: [UInt8]) {
        socket?.send(ScrcpyControl.uhidInput(id: Self.keyboardID, report: report))
    }

    func stop() {
        if let socket {
            socket.send(ScrcpyControl.uhidDestroy(id: Self.keyboardID))
            socket.close()
        }
        socket = nil
        if let port {
            adb.removeForward(port: port)
        }
        port = nil
        process?.terminate()
        process = nil
    }

    private static func connect(port: UInt16) throws -> TCPSocket {
        // adb accepts the local connection even before the server listens, then drops it:
        // retry until the server's dummy byte arrives.
        for _ in 0..<50 {
            if let socket = try? TCPSocket(localPort: port) {
                socket.setReadTimeout(1)
                if socket.readExactly(1) == [0] {
                    socket.setReadTimeout(nil)
                    return socket
                }
                socket.close()
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw ScrcpySessionError.handshakeFailed
    }

    private static func serverJar() throws -> String {
        if let override = ProcessInfo.processInfo.environment["CROSSPAD_SCRCPY_SERVER"] {
            return override
        }
        guard let path = serverJarCandidates.first(where: FileManager.default.fileExists(atPath:)) else {
            throw ScrcpySessionError.serverNotFound(serverJarCandidates)
        }
        return path
    }

    private static func scrcpyVersion() throws -> String {
        guard let binary = scrcpyCandidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw ScrcpySessionError.versionUnknown
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        // First line: "scrcpy 4.0 <https://github.com/Genymobile/scrcpy>"
        let words = output.split(separator: "\n").first?.split(separator: " ") ?? []
        guard words.count >= 2, words[0] == "scrcpy" else { throw ScrcpySessionError.versionUnknown }
        return String(words[1])
    }
}
