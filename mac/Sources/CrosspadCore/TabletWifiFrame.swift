import Foundation

/// One Mac → tablet message on Crosspad's own Wi-Fi link.
public enum TabletWifiMessage: Equatable, Sendable {
    case command(HelperCommand)
    case rawCommand(UInt8)
    case mouse(sentMicros: UInt64, report: [UInt8])
    case keyboard([UInt8])
    case touchpad([UInt8])
    case text(String)
    case clipboard(String)
    case radioHeartbeat(sentMicros: UInt64)
    case tabletHasCursor(Bool)
    case smoothness(UInt16)
}

/// Encoder and decoder for type, big-endian length and payload. Unknown types and wrong lengths fail.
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
        case .command, .rawCommand: 1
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
        case .rawCommand(let byte):
            // 0x40 and 0x41 belong to the cable identity exchange, not this link.
            guard byte != TabletAuth.keyCommand, byte != TabletAuth.challengeCommand else { return nil }
            return [byte]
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

public struct TabletWifiFrameDecoder: Sendable {
    public enum DecodeError: Error, Equatable {
        case unknownType(UInt8)
        case wrongLength(type: UInt8, length: UInt16)
        case invalidPayload(type: UInt8)
        case truncatedText
    }

    private var buffer: [UInt8] = []

    public init() {}

    public mutating func feed(_ bytes: [UInt8]) throws -> [TabletWifiMessage] {
        buffer.append(contentsOf: bytes)
        var messages: [TabletWifiMessage] = []
        while buffer.count >= 3 {
            let type = buffer[0]
            let length = UInt16(buffer[1]) << 8 | UInt16(buffer[2])
            guard Self.isKnown(type) else {
                throw DecodeError.unknownType(type)
            }
            try Self.expectPossibleLength(type: type, length: length)
            let total = 3 + Int(length)
            guard buffer.count >= total else { return messages }
            let payload = Array(buffer[3..<total])
            buffer.removeFirst(total)
            messages.append(try Self.parse(type: type, payload: payload, length: length))
        }
        return messages
    }

    private static func isKnown(_ type: UInt8) -> Bool {
        (1...9).contains(type)
    }

    private static func expectPossibleLength(type: UInt8, length: UInt16) throws {
        let allowed: Bool
        switch type {
        case 1, 8:
            allowed = length == 1
        case 2:
            allowed = length == 13
        case 3, 7:
            allowed = length == 8
        case 4:
            allowed = length == 17
        case 5, 6:
            allowed = true
        case 9:
            allowed = length == 2
        default:
            allowed = false
        }
        guard allowed else {
            throw DecodeError.wrongLength(type: type, length: length)
        }
    }

    private static func parse(type: UInt8, payload: [UInt8], length: UInt16) throws -> TabletWifiMessage {
        switch type {
        case 1:
            guard payload.count == 1 else { throw DecodeError.wrongLength(type: type, length: length) }
            if payload[0] == TabletAuth.keyCommand || payload[0] == TabletAuth.challengeCommand {
                throw DecodeError.invalidPayload(type: type)
            }
            if let command = HelperCommand(byte: payload[0]) {
                return .command(command)
            }
            return .rawCommand(payload[0])
        case 2:
            guard payload.count == 13 else { throw DecodeError.wrongLength(type: type, length: length) }
            return .mouse(sentMicros: uint64(payload, at: 0), report: Array(payload[8...]))
        case 3:
            guard payload.count == 8 else { throw DecodeError.wrongLength(type: type, length: length) }
            return .keyboard(payload)
        case 4:
            guard payload.count == 17 else { throw DecodeError.wrongLength(type: type, length: length) }
            return .touchpad(payload)
        case 5:
            return .text(try utf8(payload, type: type))
        case 6:
            return .clipboard(try utf8(payload, type: type))
        case 7:
            guard payload.count == 8 else { throw DecodeError.wrongLength(type: type, length: length) }
            return .radioHeartbeat(sentMicros: uint64(payload, at: 0))
        case 8:
            guard payload.count == 1, payload[0] == 0 || payload[0] == 1 else {
                throw DecodeError.invalidPayload(type: type)
            }
            return .tabletHasCursor(payload[0] == 1)
        case 9:
            guard payload.count == 2 else { throw DecodeError.wrongLength(type: type, length: length) }
            return .smoothness(UInt16(payload[0]) << 8 | UInt16(payload[1]))
        default:
            throw DecodeError.unknownType(type)
        }
    }

    private static func utf8(_ payload: [UInt8], type: UInt8) throws -> String {
        guard let text = String(bytes: payload, encoding: .utf8) else {
            throw DecodeError.truncatedText
        }
        return text
    }

    private static func uint64(_ payload: [UInt8], at index: Int) -> UInt64 {
        var value: UInt64 = 0
        for offset in 0..<8 {
            value = (value << 8) | UInt64(payload[index + offset])
        }
        return value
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

/// Outbound frames waiting for the network. Consecutive pointer motion becomes one delta;
/// clicks, releases, keys, text and scrolls keep their place.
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

    /// Motion joins only when buttons, wheel and pan stay the same and neither report is a click.
    private static func canJoin(_ last: [UInt8], _ next: [UInt8]) -> Bool {
        guard last.count == 5, next.count == 5 else { return false }
        // A click or a release has no delta; joining it would hide the button change.
        let lastMoves = last[1] != 0 || last[2] != 0
        let nextMoves = next[1] != 0 || next[2] != 0
        return lastMoves && nextMoves && last[0] == next[0]
            && last[3] == 0 && last[4] == 0 && next[3] == 0 && next[4] == 0
    }

    private static func joined(_ last: [UInt8], _ next: [UInt8]) -> [UInt8] {
        [
            last[0],
            axis(Int(Int8(bitPattern: last[1])) + Int(Int8(bitPattern: next[1]))),
            axis(Int(Int8(bitPattern: last[2])) + Int(Int8(bitPattern: next[2]))),
            0,
            0,
        ]
    }

    private static func axis(_ value: Int) -> UInt8 {
        UInt8(bitPattern: Int8(min(max(value, -127), 127)))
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
