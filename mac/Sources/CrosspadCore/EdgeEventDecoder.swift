/// Hover events from the tablet's edge strip; `y` is the pointer height as a 0...1 fraction.
public enum TabletEdgeEvent: Equatable, Sendable {
    case enter(y: Double)
    case move(y: Double)
    case exit(y: Double)
}

/// What the helper sends: a hover on the return strip, or whether the tablet still accepts the cursor.
public enum HelperEvent: Equatable, Sendable {
    case edge(TabletEdgeEvent)
    case availability(TabletAvailability)
    case proof([UInt8])
    case noKey
}

/// Streaming decoder for the helper's wire format: "PNT1", then frames.
/// Hover and availability are 3-byte frames; a proof is type 5 plus 32 bytes.
/// The greeting (`PNT1` plus one availability frame) may be repeated at any frame boundary.
public struct EdgeEventDecoder: Sendable {
    public enum DecodeError: Error, Equatable {
        case badMagic
        case unknownType(UInt8)
        case badAvailability(UInt16)
        case badNoKey(UInt16)
    }

    private static let magic = Array("PNT1".utf8)
    private static let frameSize = 3
    /// 'P' is not a frame type, so a repeated greeting is unambiguous at a frame boundary.
    private static let magicStart = magic[0]

    private var buffer: [UInt8] = []
    private var sawMagic = false

    public init() {}

    public mutating func feed(_ bytes: [UInt8]) throws -> [HelperEvent] {
        buffer.append(contentsOf: bytes)
        var events: [HelperEvent] = []
        while true {
            if !sawMagic {
                guard try consumeMagic() else { return events }
            }
            guard !buffer.isEmpty else { return events }
            if buffer[0] == Self.magicStart {
                sawMagic = false
                continue
            }
            let type = buffer[0]
            if type == TabletAuth.proofType {
                // Proof is the type byte plus 32 bytes, not a 3-byte frame.
                guard buffer.count >= 1 + TabletAuth.keySize else { return events }
                events.append(.proof(Array(buffer[1...TabletAuth.keySize])))
                buffer.removeFirst(1 + TabletAuth.keySize)
                continue
            }
            guard buffer.count >= Self.frameSize else { return events }
            let value = UInt16(buffer[1]) << 8 | UInt16(buffer[2])
            buffer.removeFirst(Self.frameSize)
            switch type {
            case 1: events.append(.edge(.enter(y: fraction(value))))
            case 2: events.append(.edge(.move(y: fraction(value))))
            case 3: events.append(.edge(.exit(y: fraction(value))))
            case 4:
                switch value {
                case 0: events.append(.availability(.switchedOff))
                case 1: events.append(.availability(.accepting))
                case 2: events.append(.availability(.serviceMissing))
                default: throw DecodeError.badAvailability(value)
                }
            case TabletAuth.noKeyType:
                guard value == 0 else { throw DecodeError.badNoKey(value) }
                events.append(.noKey)
            default:
                throw DecodeError.unknownType(type)
            }
        }
    }

    /// Consumes `PNT1` when it is complete. Returns false while the prefix is still arriving.
    private mutating func consumeMagic() throws -> Bool {
        if buffer.count < Self.magic.count {
            guard Self.magic.starts(with: buffer) else { throw DecodeError.badMagic }
            return false
        }
        guard buffer.starts(with: Self.magic) else { throw DecodeError.badMagic }
        buffer.removeFirst(Self.magic.count)
        sawMagic = true
        return true
    }

    private func fraction(_ value: UInt16) -> Double {
        Double(value) / Double(UInt16.max)
    }
}
