/// Which computer owns the shared keyboard and mouse.
public enum PCComputer: UInt8, Equatable, Sendable {
    case mac = 0
    case pc = 1
}

/// Receiver edge that faces the other computer.
public enum PCEdge: UInt8, Equatable, Sendable {
    case left = 1
    case right = 2

    /// The PC edge that faces the Mac is the opposite of the Mac edge that faces the PC.
    public static func facingMac(whenMacFaces side: TabletSide) -> PCEdge {
        switch side {
        case .right: .left
        case .left: .right
        }
    }
}

public enum PCHelloMode: Equatable, Sendable {
    case pair
    case authenticate(token: [UInt8])
}

public enum PCMainRefuseReason: UInt8, Equatable, Sendable {
    case needsPermission = 1
    case desktopLocked = 2
    case olderChange = 3
}

/// Every message on the Mac–PC link, in both directions.
public enum PCMessage: Equatable, Sendable {
    case hello(version: UInt16, mode: PCHelloMode)
    case pairNonce([UInt8])
    case pairConfirmFromMac
    case pairToken([UInt8])
    case ping
    case goodbyeFromMac
    case placement(PCEdge)
    case pairCommit([UInt8])
    case pairReveal([UInt8])
    case pairConfirmFromPC
    case paired
    case welcome(version: UInt16, availability: UInt8)
    case pong
    case goodbyeFromPC
    case enter(edge: PCEdge, height: UInt16)
    case leave
    case move(dx: Int16, dy: Int16)
    case buttons(UInt8)
    case scroll(vertical: Int16, horizontal: Int16)
    case keys([UInt8])
    /// Mac to PC only, for a PC that answered WELCOME with version 2.
    case text(String)
    case entered(width: UInt16)
    case returned(height: UInt16)
    case availability(UInt8)
    case main(change: UInt32, computer: PCComputer)
    case mainOK(change: UInt32)
    case mainRefused(change: UInt32, reason: PCMainRefuseReason)
}

/// Encoder for `type (u8)`, `length (u16)`, `payload`, integers big-endian.
public enum PCFrame {
    public static let maxPayload = 4096

    public static func encode(_ message: PCMessage) -> [UInt8] {
        let payload = payload(of: message)
        var bytes: [UInt8] = [type(of: message)]
        appendUInt16(UInt16(payload.count), to: &bytes)
        bytes.append(contentsOf: payload)
        return bytes
    }

    static func type(of message: PCMessage) -> UInt8 {
        switch message {
        case .hello: 0x01
        case .pairNonce: 0x02
        case .pairConfirmFromMac: 0x03
        case .pairToken: 0x04
        case .ping: 0x20
        case .goodbyeFromMac: 0x21
        case .placement: 0x33
        case .pairCommit: 0x71
        case .pairReveal: 0x72
        case .pairConfirmFromPC: 0x73
        case .paired: 0x74
        case .welcome: 0x80
        case .pong: 0x84
        case .goodbyeFromPC: 0x85
        case .enter: 0x10
        case .leave: 0x11
        case .move: 0x12
        case .buttons: 0x13
        case .scroll: 0x14
        case .keys: 0x15
        case .text: 0x16
        case .entered: 0x81
        case .returned: 0x82
        case .availability: 0x83
        case .main: 0x30
        case .mainOK: 0x31
        case .mainRefused: 0x32
        }
    }

    private static func payload(of message: PCMessage) -> [UInt8] {
        switch message {
        case .hello(let version, let mode):
            var bytes: [UInt8] = []
            appendUInt16(version, to: &bytes)
            switch mode {
            case .pair:
                bytes.append(0)
            case .authenticate(let token):
                bytes.append(1)
                bytes.append(contentsOf: token)
            }
            return bytes
        case .pairNonce(let nonce), .pairToken(let nonce), .pairCommit(let nonce), .pairReveal(let nonce):
            return nonce
        case .pairConfirmFromMac, .ping, .goodbyeFromMac, .pairConfirmFromPC, .paired,
             .pong, .goodbyeFromPC, .leave:
            return []
        case .entered(let width):
            var bytes: [UInt8] = []
            appendUInt16(width, to: &bytes)
            return bytes
        case .placement(let edge):
            return [edge.rawValue]
        case .welcome(let version, let availability):
            var bytes: [UInt8] = []
            appendUInt16(version, to: &bytes)
            bytes.append(availability)
            return bytes
        case .enter(let edge, let height):
            var bytes: [UInt8] = [edge.rawValue]
            appendUInt16(height, to: &bytes)
            return bytes
        case .move(let dx, let dy):
            var bytes: [UInt8] = []
            appendInt16(dx, to: &bytes)
            appendInt16(dy, to: &bytes)
            return bytes
        case .buttons(let buttons), .availability(let buttons):
            return [buttons]
        case .scroll(let vertical, let horizontal):
            var bytes: [UInt8] = []
            appendInt16(vertical, to: &bytes)
            appendInt16(horizontal, to: &bytes)
            return bytes
        case .keys(let report):
            return report
        case .text(let text):
            return Array(text.utf8)
        case .returned(let height):
            var bytes: [UInt8] = []
            appendUInt16(height, to: &bytes)
            return bytes
        case .main(let change, let computer):
            var bytes: [UInt8] = []
            appendUInt32(change, to: &bytes)
            bytes.append(computer.rawValue)
            return bytes
        case .mainOK(let change):
            var bytes: [UInt8] = []
            appendUInt32(change, to: &bytes)
            return bytes
        case .mainRefused(let change, let reason):
            var bytes: [UInt8] = []
            appendUInt32(change, to: &bytes)
            bytes.append(reason.rawValue)
            return bytes
        }
    }

    static func appendUInt16(_ value: UInt16, to bytes: inout [UInt8]) {
        bytes.append(UInt8(value >> 8))
        bytes.append(UInt8(value & 0xFF))
    }

    static func appendUInt32(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(value >> 24))
        bytes.append(UInt8((value >> 16) & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8(value & 0xFF))
    }

    static func appendInt16(_ value: Int16, to bytes: inout [UInt8]) {
        appendUInt16(UInt16(bitPattern: value), to: &bytes)
    }
}

/// Streaming decoder. Incomplete bytes wait; a bad frame throws and never traps.
public struct PCFrameDecoder: Sendable {
    public enum DecodeError: Error, Equatable {
        case payloadTooLarge(UInt16)
        case unknownType(UInt8)
        case wrongLength(type: UInt8, length: UInt16)
        case invalidPayload(type: UInt8)
    }

    private var buffer: [UInt8] = []

    public init() {}

    public mutating func feed(_ bytes: [UInt8]) throws -> [PCMessage] {
        buffer.append(contentsOf: bytes)
        var messages: [PCMessage] = []
        while buffer.count >= 3 {
            let type = buffer[0]
            let length = UInt16(buffer[1]) << 8 | UInt16(buffer[2])
            if length > UInt16(PCFrame.maxPayload) {
                throw DecodeError.payloadTooLarge(length)
            }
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
        switch type {
        case 0x01, 0x02, 0x03, 0x04, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15,
             0x20, 0x21, 0x30, 0x31, 0x32, 0x33,
             0x71, 0x72, 0x73, 0x74, 0x80, 0x81, 0x82, 0x83, 0x84, 0x85:
            true
        default:
            false
        }
    }

    private static func parse(type: UInt8, payload: [UInt8], length: UInt16) throws -> PCMessage {
        switch type {
        case 0x01:
            return try parseHello(payload: payload, length: length)
        case 0x02:
            try expect(length, 32, type: type)
            return .pairNonce(payload)
        case 0x03:
            try expect(length, 0, type: type)
            return .pairConfirmFromMac
        case 0x04:
            try expect(length, 32, type: type)
            return .pairToken(payload)
        case 0x10:
            try expect(length, 3, type: type)
            guard let edge = PCEdge(rawValue: payload[0]) else {
                throw DecodeError.invalidPayload(type: type)
            }
            return .enter(edge: edge, height: uint16(payload, at: 1))
        case 0x11:
            try expect(length, 0, type: type)
            return .leave
        case 0x12:
            try expect(length, 4, type: type)
            return .move(dx: int16(payload, at: 0), dy: int16(payload, at: 2))
        case 0x13:
            try expect(length, 1, type: type)
            return .buttons(payload[0])
        case 0x14:
            try expect(length, 4, type: type)
            return .scroll(vertical: int16(payload, at: 0), horizontal: int16(payload, at: 2))
        case 0x15:
            try expect(length, 8, type: type)
            return .keys(payload)
        case 0x20:
            try expect(length, 0, type: type)
            return .ping
        case 0x21:
            try expect(length, 0, type: type)
            return .goodbyeFromMac
        case 0x30:
            try expect(length, 5, type: type)
            guard let computer = PCComputer(rawValue: payload[4]) else {
                throw DecodeError.invalidPayload(type: type)
            }
            return .main(change: uint32(payload, at: 0), computer: computer)
        case 0x31:
            try expect(length, 4, type: type)
            return .mainOK(change: uint32(payload, at: 0))
        case 0x32:
            try expect(length, 5, type: type)
            guard let reason = PCMainRefuseReason(rawValue: payload[4]) else {
                throw DecodeError.invalidPayload(type: type)
            }
            return .mainRefused(change: uint32(payload, at: 0), reason: reason)
        case 0x33:
            try expect(length, 1, type: type)
            guard let edge = PCEdge(rawValue: payload[0]) else {
                throw DecodeError.invalidPayload(type: type)
            }
            return .placement(edge)
        case 0x71:
            try expect(length, 32, type: type)
            return .pairCommit(payload)
        case 0x72:
            try expect(length, 32, type: type)
            return .pairReveal(payload)
        case 0x73:
            try expect(length, 0, type: type)
            return .pairConfirmFromPC
        case 0x74:
            try expect(length, 0, type: type)
            return .paired
        case 0x80:
            try expect(length, 3, type: type)
            guard payload[2] == 0 || payload[2] == 1 else {
                throw DecodeError.invalidPayload(type: type)
            }
            return .welcome(version: uint16(payload, at: 0), availability: payload[2])
        case 0x81:
            try expect(length, 2, type: type)
            return .entered(width: uint16(payload, at: 0))
        case 0x82:
            try expect(length, 2, type: type)
            return .returned(height: uint16(payload, at: 0))
        case 0x83:
            try expect(length, 1, type: type)
            guard payload[0] == 0 || payload[0] == 1 else {
                throw DecodeError.invalidPayload(type: type)
            }
            return .availability(payload[0])
        case 0x84:
            try expect(length, 0, type: type)
            return .pong
        case 0x85:
            try expect(length, 0, type: type)
            return .goodbyeFromPC
        default:
            throw DecodeError.unknownType(type)
        }
    }

    /// Reject a wrong length as soon as the header is in, without waiting for the payload.
    private static func expectPossibleLength(type: UInt8, length: UInt16) throws {
        let allowed: Bool
        switch type {
        case 0x01:
            allowed = length == 3 || length == 35
        case 0x02, 0x04, 0x71, 0x72:
            allowed = length == 32
        case 0x10, 0x80:
            allowed = length == 3
        case 0x12, 0x14, 0x31:
            allowed = length == 4
        case 0x13, 0x33, 0x83:
            allowed = length == 1
        case 0x15:
            allowed = length == 8
        case 0x30, 0x32:
            allowed = length == 5
        case 0x81, 0x82:
            allowed = length == 2
        default:
            allowed = length == 0
        }
        guard allowed else {
            throw DecodeError.wrongLength(type: type, length: length)
        }
    }

    private static func parseHello(payload: [UInt8], length: UInt16) throws -> PCMessage {
        guard payload.count >= 3 else {
            throw DecodeError.wrongLength(type: 0x01, length: length)
        }
        let version = uint16(payload, at: 0)
        switch payload[2] {
        case 0:
            try expect(length, 3, type: 0x01)
            return .hello(version: version, mode: .pair)
        case 1:
            try expect(length, 35, type: 0x01)
            return .hello(version: version, mode: .authenticate(token: Array(payload[3...])))
        default:
            throw DecodeError.invalidPayload(type: 0x01)
        }
    }

    private static func expect(_ length: UInt16, _ expected: UInt16, type: UInt8) throws {
        guard length == expected else {
            throw DecodeError.wrongLength(type: type, length: length)
        }
    }

    private static func uint16(_ payload: [UInt8], at index: Int) -> UInt16 {
        UInt16(payload[index]) << 8 | UInt16(payload[index + 1])
    }

    private static func uint32(_ payload: [UInt8], at index: Int) -> UInt32 {
        UInt32(payload[index]) << 24
            | UInt32(payload[index + 1]) << 16
            | UInt32(payload[index + 2]) << 8
            | UInt32(payload[index + 3])
    }

    private static func int16(_ payload: [UInt8], at index: Int) -> Int16 {
        Int16(bitPattern: uint16(payload, at: index))
    }
}
