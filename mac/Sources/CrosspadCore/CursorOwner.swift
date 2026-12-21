/// What happened when a device asked for the cursor, or when the Mac took it back.
public enum CursorMove: Equatable, Sendable {
    case taken
    case refused
    case cameHome
    case ignored
}

/// At most one shared device holds the Mac cursor. The Mac has it when `holder` is nil.
public struct CursorOwner: Equatable, Sendable {
    public private(set) var holder: String?

    public init() {}

    /// True when this device may take the cursor, including when it already holds it.
    public func canTake(_ id: String) -> Bool {
        holder == nil || holder == id
    }

    /// A crossing while another device has the cursor is refused.
    public mutating func take(_ id: String) -> CursorMove {
        guard canTake(id) else { return .refused }
        holder = id
        return .taken
    }

    /// A late give-back from a device that no longer has the cursor does nothing.
    public mutating func giveBack(_ id: String) -> CursorMove {
        releaseIfHolder(id)
    }

    /// The holder was lost: the cursor comes home.
    public mutating func lost(_ id: String) -> CursorMove {
        releaseIfHolder(id)
    }

    /// Sharing switched off on the holder: the cursor comes home.
    public mutating func switchedOff(_ id: String) -> CursorMove {
        releaseIfHolder(id)
    }

    /// The holder was removed: the cursor comes home.
    public mutating func removed(_ id: String) -> CursorMove {
        releaseIfHolder(id)
    }

    private mutating func releaseIfHolder(_ id: String) -> CursorMove {
        guard holder == id else { return .ignored }
        holder = nil
        return .cameHome
    }
}
