import os

/// Read with: log stream --level info --predicate 'subsystem == "app.crosspad.mac"'
enum Log {
    static let app = Logger(subsystem: "app.crosspad.mac", category: "app")
    static let bridge = Logger(subsystem: "app.crosspad.mac", category: "bridge")
    static let scrcpy = Logger(subsystem: "app.crosspad.mac", category: "scrcpy")
    static let input = Logger(subsystem: "app.crosspad.mac", category: "input")
}
