/// Outbound frames waiting for the network. Consecutive mouse moves become one
/// delta so a slow link does not replay stale motion; every other message keeps
/// its place and is never dropped.
public struct PCSendQueue: Sendable {
    private var pending: [PCMessage] = []

    public init() {}

    public var isEmpty: Bool { pending.isEmpty }

    public mutating func enqueue(_ message: PCMessage) {
        if case .move(let dx, let dy) = message, case .move(let lastDX, let lastDY) = pending.last {
            pending[pending.count - 1] = .move(
                dx: Self.clamp(Int32(lastDX) + Int32(dx)),
                dy: Self.clamp(Int32(lastDY) + Int32(dy))
            )
            return
        }
        pending.append(message)
    }

    public mutating func dequeue() -> PCMessage? {
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }

    private static func clamp(_ value: Int32) -> Int16 {
        Int16(max(Int32(Int16.min), min(Int32(Int16.max), value)))
    }
}
