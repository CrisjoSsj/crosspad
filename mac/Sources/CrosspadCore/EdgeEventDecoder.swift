/// Hover events from the tablet's edge strip; `y` is the pointer height as a 0...1 fraction.
public enum TabletEdgeEvent: Equatable, Sendable {
    case enter(y: Double)
    case move(y: Double)
    case exit(y: Double)
}

/// Streaming decoder for the helper's wire format: "PNT1", then 3-byte frames (type, u16 big-endian y).
public struct EdgeEventDecoder: Sendable {
    public enum DecodeError: Error, Equatable {
        case badMagic
        case unknownType(UInt8)
    }

    private static let magic = Array("PNT1".utf8)
    private static let frameSize = 3

    private var buffer: [UInt8] = []
    private var sawMagic = false

    public init() {}

    public mutating func feed(_ bytes: [UInt8]) throws -> [TabletEdgeEvent] {
        buffer.append(contentsOf: bytes)
        if !sawMagic {
            guard buffer.count >= Self.magic.count else {
                guard Self.magic.starts(with: buffer) else { throw DecodeError.badMagic }
                return []
            }
            guard buffer.starts(with: Self.magic) else { throw DecodeError.badMagic }
            buffer.removeFirst(Self.magic.count)
            sawMagic = true
        }
        var events: [TabletEdgeEvent] = []
        while buffer.count >= Self.frameSize {
            let type = buffer[0]
            let y = Double(UInt16(buffer[1]) << 8 | UInt16(buffer[2])) / Double(UInt16.max)
            buffer.removeFirst(Self.frameSize)
            switch type {
            case 1: events.append(.enter(y: y))
            case 2: events.append(.move(y: y))
            case 3: events.append(.exit(y: y))
            default: throw DecodeError.unknownType(type)
            }
        }
        return events
    }
}
