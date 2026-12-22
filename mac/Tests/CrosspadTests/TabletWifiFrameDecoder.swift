import Foundation
@testable import CrosspadCore

/// Test-only reader for Mac → tablet frames. Production only encodes this link.
struct TabletWifiFrameDecoder: Sendable {
    enum DecodeError: Error, Equatable {
        case unknownType(UInt8)
        case wrongLength(type: UInt8, length: UInt16)
        case invalidPayload(type: UInt8)
        case truncatedText
    }

    private var buffer: [UInt8] = []

    mutating func feed(_ bytes: [UInt8]) throws -> [TabletWifiMessage] {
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
            guard let command = helperCommand(payload[0]) else {
                throw DecodeError.invalidPayload(type: type)
            }
            return .command(command)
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

    private static let helperCommands: [HelperCommand] = [
        .hello, .goodbye, .switchApp(.next), .switchApp(.previous),
        .toggleRecents, .home, .returnStripOnLeft, .returnStripOnRight,
    ]

    private static func helperCommand(_ byte: UInt8) -> HelperCommand? {
        helperCommands.first { $0.byte == byte }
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
