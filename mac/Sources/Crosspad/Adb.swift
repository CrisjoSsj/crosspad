import Foundation
import CrosspadCore

enum AdbError: Error, CustomStringConvertible {
    case notFound
    case failed(command: String, status: Int32, output: String)

    var description: String {
        switch self {
        case .notFound:
            "adb was not found (looked in ANDROID_HOME, ~/Library/Android/sdk and Homebrew)"
        case let .failed(command, status, output):
            "adb \(command) exited with \(status): \(output.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }
}

/// Runs the user's adb by absolute path: an app opened from Finder has no shell PATH.
struct Adb: Sendable {
    let executable: URL
    /// The device commands go to; nil for server-wide commands such as `devices` and `connect`.
    var serial: String?

    func device(_ serial: String) -> Adb {
        Adb(executable: executable, serial: serial)
    }

    static func locate() throws -> Adb {
        let environment = ProcessInfo.processInfo.environment
        var candidates: [String] = []
        if let home = environment["ANDROID_HOME"] {
            candidates.append("\(home)/platform-tools/adb")
        }
        candidates += [
            NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
        ]
        guard let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw AdbError.notFound
        }
        return Adb(executable: URL(fileURLWithPath: path), serial: nil)
    }

    @discardableResult
    func run(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = targeted(arguments)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw AdbError.failed(
                command: arguments.prefix(2).joined(separator: " "), status: process.terminationStatus, output: output)
        }
        return output
    }

    /// Starts a long-running adb command; `onExit` runs when it ends for any reason.
    func spawn(_ arguments: [String], onOutput: @escaping @Sendable (String) -> Void,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = targeted(arguments)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                onOutput(String(decoding: data, as: UTF8.self))
            }
        }
        process.terminationHandler = { onExit($0.terminationStatus) }
        try process.run()
        return process
    }

    private func targeted(_ arguments: [String]) -> [String] {
        (serial.map { ["-s", $0] } ?? []) + arguments
    }

    /// Forwards a free local TCP port to an abstract socket on the tablet and returns the port.
    func forwardToAbstractSocket(_ name: String) throws -> UInt16 {
        let output = try run(["forward", "tcp:0", "localabstract:\(name)"])
        guard let port = AdbOutput.forwardedPort(in: output) else {
            throw AdbError.failed(command: "forward", status: 0, output: "unexpected output: \(output)")
        }
        return port
    }

    func removeForward(port: UInt16) {
        _ = try? run(["forward", "--remove", "tcp:\(port)"])
    }
}
