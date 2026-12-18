import Foundation

/// Messages scrcpy-server 4.0 sends back on its control socket (`DeviceMessageWriter.java`).
public enum DeviceMessage: Equatable, Sendable {
    case clipboard(String)
    case ackClipboard(UInt64)
    case uhidOutput(id: UInt16, data: [UInt8])
}

/// Streaming decoder for device messages; big-endian like the rest of the protocol.
public struct DeviceMessageDecoder: Sendable {
    public enum DecodeError: Error, Equatable {
        case unknownType(UInt8)
        case clipboardTooLong(Int)
    }

    /// scrcpy-server truncates clipboard text to this many bytes (`CLIPBOARD_TEXT_MAX_LENGTH`),
    /// so a longer length means a broken or hostile peer; refusing it keeps the buffer bounded.
    public static let maxClipboardBytes = (1 << 18) - 5

    private var buffer: [UInt8] = []

    public init() {}

    public mutating func feed(_ bytes: [UInt8]) throws -> [DeviceMessage] {
        buffer.append(contentsOf: bytes)
        var messages: [DeviceMessage] = []
        while let (message, size) = try next() {
            messages.append(message)
            buffer.removeFirst(size)
        }
        return messages
    }

    /// The first complete message and its size, or nil while it is still arriving.
    private func next() throws -> (DeviceMessage, Int)? {
        guard let type = buffer.first else { return nil }
        switch type {
        case 0:
            guard buffer.count >= 5 else { return nil }
            let length = Int(readUInt32(at: 1))
            guard length <= Self.maxClipboardBytes else { throw DecodeError.clipboardTooLong(length) }
            guard buffer.count >= 5 + length else { return nil }
            return (.clipboard(String(decoding: buffer[5..<(5 + length)], as: UTF8.self)), 5 + length)
        case 1:
            guard buffer.count >= 9 else { return nil }
            let sequence = (1...8).reduce(UInt64(0)) { $0 << 8 | UInt64(buffer[$1]) }
            return (.ackClipboard(sequence), 9)
        case 2:
            guard buffer.count >= 5 else { return nil }
            let id = UInt16(buffer[1]) << 8 | UInt16(buffer[2])
            let length = Int(UInt16(buffer[3]) << 8 | UInt16(buffer[4]))
            guard buffer.count >= 5 + length else { return nil }
            return (.uhidOutput(id: id, data: Array(buffer[5..<(5 + length)])), 5 + length)
        default:
            throw DecodeError.unknownType(type)
        }
    }

    private func readUInt32(at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(buffer[offset + $1]) }
    }
}

/// Decides what crosses between the Mac pasteboard and the tablet clipboard,
/// so each copy crosses once and never bounces back.
public struct ClipboardSync: Sendable {
    /// A copy made on the tablet right before the pointer returns reaches the Mac a moment later.
    public static let returnGrace: TimeInterval = 2

    /// The Mac pasteboard change already handled (sent to the tablet, or written from it).
    private var syncedChangeCount: Int?
    private var returnedToMacAt: TimeInterval?

    public init() {}

    /// Text to put on the tablet when the cursor crosses, or nil when nothing new should cross.
    public mutating func textToSend(changeCount: Int, text: String?, isConcealed: Bool) -> String? {
        guard changeCount != syncedChangeCount else { return nil }
        syncedChangeCount = changeCount
        guard !isConcealed, let text, !text.isEmpty else { return nil }
        return text
    }

    /// Tablet text is taken only while the person is using the tablet, or just after coming back,
    /// so an app on the tablet cannot write into the Mac pasteboard while the Mac is in use.
    public func shouldApply(tabletText: String, macText: String?, tabletHasControl: Bool, now: TimeInterval) -> Bool {
        guard !tabletText.isEmpty, tabletText != macText else { return false }
        if tabletHasControl { return true }
        guard let returnedToMacAt else { return false }
        return now - returnedToMacAt <= Self.returnGrace
    }

    /// Call when the cursor comes back to the Mac; `time` is a monotonic clock (system uptime).
    public mutating func controlReturnedToMac(at time: TimeInterval) {
        returnedToMacAt = time
    }

    /// Call after writing tablet text into the Mac pasteboard.
    public mutating func didWriteMac(changeCount: Int) {
        syncedChangeCount = changeCount
    }
}
