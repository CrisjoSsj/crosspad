/// How much the tablet buffers motion over Wi-Fi: more buffer, fewer jumps, more delay.
public enum WifiSmoothness: String, CaseIterable, Sendable {
    case responsive, balanced, smooth

    public static let standard: WifiSmoothness = .balanced

    /// Measured on a home 5 GHz Wi-Fi network: median ~10 ms round trip, occasional stalls near 100 ms.
    public var bufferMillis: UInt16 {
        switch self {
        case .responsive: 10
        case .balanced: 40
        case .smooth: 80
        }
    }
}

/// Frames for Crosspad's own input server on the tablet (`InputFrames.java`), big-endian.
/// Mouse reports carry their send time so the tablet can replay them at an even pace over Wi-Fi.
public enum InputFrame {
    private static let typeMouse: UInt8 = 1
    private static let typeConfig: UInt8 = 2
    private static let typeHeartbeat: UInt8 = 3

    public static func mouse(sentMicros: UInt64, report: [UInt8]) -> [UInt8] {
        precondition(report.count == 5, "HID mouse reports are 5 bytes")
        return [typeMouse] + bigEndian(sentMicros) + report
    }

    /// Keeps the tablet's Wi-Fi radio awake so the first move after a pause is not delayed.
    public static func heartbeat(sentMicros: UInt64) -> [UInt8] {
        [typeHeartbeat] + bigEndian(sentMicros)
    }

    public static func config(bufferMillis: UInt16) -> [UInt8] {
        [typeConfig, UInt8(bufferMillis >> 8), UInt8(bufferMillis & 0xFF)]
    }

    /// Over a cable delays are tiny and steady; over Wi-Fi the chosen smoothness sets the buffer.
    public static func bufferMillis(forSerial serial: String, smoothness: WifiSmoothness) -> UInt16 {
        AdbDevices.isWireless(serial) ? smoothness.bufferMillis : 2
    }

    private static func bigEndian(_ value: UInt64) -> [UInt8] {
        (0..<8).reversed().map { UInt8((value >> (8 * UInt64($0))) & 0xFF) }
    }
}
