import Foundation

/// One Mac → tablet message on Crosspad's own Wi-Fi link.
public enum TabletWifiMessage: Equatable, Sendable {
    case command(HelperCommand)
    case mouse(sentMicros: UInt64, report: [UInt8])
    case keyboard([UInt8])
    case touchpad([UInt8])
    case text(String)
    case clipboard(String)
    case radioHeartbeat(sentMicros: UInt64)
    case tabletHasCursor(Bool)
    case smoothness(UInt16)
}

/// Encoder for type, big-endian length and payload. The Mac only writes this link; the tablet reads it.
public enum TabletWifiFrame {
    public static let maxPayload = 65_535

    public static func encode(_ message: TabletWifiMessage) -> [UInt8]? {
        guard let payload = payload(of: message) else { return nil }
        guard payload.count <= maxPayload else { return nil }
        var bytes: [UInt8] = [type(of: message)]
        appendUInt16(UInt16(payload.count), to: &bytes)
        bytes.append(contentsOf: payload)
        return bytes
    }

    static func type(of message: TabletWifiMessage) -> UInt8 {
        switch message {
        case .command: 1
        case .mouse: 2
        case .keyboard: 3
        case .touchpad: 4
        case .text: 5
        case .clipboard: 6
        case .radioHeartbeat: 7
        case .tabletHasCursor: 8
        case .smoothness: 9
        }
    }

    private static func payload(of message: TabletWifiMessage) -> [UInt8]? {
        switch message {
        case .command(let command):
            return [command.byte]
        case .mouse(let sentMicros, let report):
            guard report.count == 5 else { return nil }
            return bigEndian(sentMicros) + report
        case .keyboard(let report):
            guard report.count == 8 else { return nil }
            return report
        case .touchpad(let report):
            guard report.count == 17 else { return nil }
            return report
        case .text(let text), .clipboard(let text):
            let utf8 = Array(text.utf8)
            guard utf8.count <= maxPayload else { return nil }
            return utf8
        case .radioHeartbeat(let sentMicros):
            return bigEndian(sentMicros)
        case .tabletHasCursor(let hasCursor):
            return [hasCursor ? 1 : 0]
        case .smoothness(let millis):
            var bytes: [UInt8] = []
            appendUInt16(millis, to: &bytes)
            return bytes
        }
    }

    static func appendUInt16(_ value: UInt16, to bytes: inout [UInt8]) {
        bytes.append(UInt8(value >> 8))
        bytes.append(UInt8(value & 0xFF))
    }

    static func bigEndian(_ value: UInt64) -> [UInt8] {
        (0..<8).reversed().map { UInt8((value >> (8 * UInt64($0))) & 0xFF) }
    }
}

/// Splits typed text at the frame limit, and refuses clipboard text that would not fit.
public enum TabletWifiText {
    public static let maxBytes = TabletWifiFrame.maxPayload

    public static func typedChunks(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var chunks: [String] = []
        var current = ""
        var currentBytes = 0
        for character in text {
            let size = String(character).utf8.count
            if currentBytes + size > maxBytes, !current.isEmpty {
                chunks.append(current)
                current = ""
                currentBytes = 0
            }
            current.append(character)
            currentBytes += size
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    public static func clipboard(_ text: String) -> String? {
        text.utf8.count <= maxBytes ? text : nil
    }
}

/// Outbound frames waiting for the network. Consecutive pointer motion joins only when both
/// sums still fit in one HID report and neither axis reverses; otherwise the later report stays
/// behind. Clicks, releases, keys, text and scrolls keep their place.
public struct TabletWifiSendQueue: Sendable {
    private var pending: [TabletWifiMessage] = []

    public init() {}

    public var isEmpty: Bool { pending.isEmpty }

    public mutating func enqueue(_ message: TabletWifiMessage) {
        if case .mouse(let sent, let report) = message,
           case .mouse(_, let last) = pending.last,
           Self.canJoin(last, report)
        {
            pending[pending.count - 1] = .mouse(sentMicros: sent, report: Self.joined(last, report))
            return
        }
        pending.append(message)
    }

    public mutating func dequeue() -> TabletWifiMessage? {
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }

    /// Motion joins only when buttons, wheel and pan stay the same, neither report is a click,
    /// both axes keep their direction, and both sums still fit in a signed HID byte.
    /// A reverse step is how parking leaves the return strip; joining it would hide that step.
    private static func canJoin(_ last: [UInt8], _ next: [UInt8]) -> Bool {
        guard last.count == 5, next.count == 5 else { return false }
        // A click or a release has no delta; joining it would hide the button change.
        let lastMoves = last[1] != 0 || last[2] != 0
        let nextMoves = next[1] != 0 || next[2] != 0
        guard lastMoves && nextMoves && last[0] == next[0]
            && last[3] == 0 && last[4] == 0 && next[3] == 0 && next[4] == 0
        else { return false }
        guard continues(last[1], next[1]), continues(last[2], next[2]) else { return false }
        let dx = Int(Int8(bitPattern: last[1])) + Int(Int8(bitPattern: next[1]))
        let dy = Int(Int8(bitPattern: last[2])) + Int(Int8(bitPattern: next[2]))
        return (-127...127).contains(dx) && (-127...127).contains(dy)
    }

    private static func continues(_ last: UInt8, _ next: UInt8) -> Bool {
        let previous = Int(Int8(bitPattern: last))
        let following = Int(Int8(bitPattern: next))
        return previous == 0 || following == 0 || (previous > 0) == (following > 0)
    }

    private static func joined(_ last: [UInt8], _ next: [UInt8]) -> [UInt8] {
        let dx = Int(Int8(bitPattern: last[1])) + Int(Int8(bitPattern: next[1]))
        let dy = Int(Int8(bitPattern: last[2])) + Int(Int8(bitPattern: next[2]))
        return [
            last[0],
            UInt8(bitPattern: Int8(dx)),
            UInt8(bitPattern: Int8(dy)),
            0,
            0,
        ]
    }
}

/// Keeps the tablet Wi-Fi radio awake only while the pointer is near the edge or on the tablet.
public struct RadioAwake: Sendable {
    private var awakeUntil: UInt64 = 0

    public init() {}

    public mutating func keepAwake(forSeconds seconds: Double, now: UInt64) {
        let until = now + UInt64(seconds * 1_000_000_000)
        awakeUntil = max(awakeUntil, until)
    }

    public mutating func keepAwakeUntilReleased() {
        awakeUntil = .max
    }

    public mutating func allowSleep(afterSeconds seconds: Double, now: UInt64) {
        awakeUntil = now + UInt64(seconds * 1_000_000_000)
    }

    public func isAwake(now: UInt64) -> Bool {
        now < awakeUntil
    }
}

/// A 20 ms radio heartbeat must not land between stalled pointer reports: that would stop
/// them joining and grow the queue. Skip it while a send is in flight or waiting.
public enum RadioHeartbeatGate {
    public static func shouldSend(awake: Bool, sending: Bool, queueEmpty: Bool) -> Bool {
        awake && !sending && queueEmpty
    }
}
