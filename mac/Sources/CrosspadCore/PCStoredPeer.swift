/// What the Mac remembers about the one paired PC. The token and fingerprint stay out of UserDefaults.
public struct PCStoredPeer: Equatable, Sendable {
    public var token: [UInt8]
    public var fingerprint: [UInt8]
    public var name: String
    public var main: PCMainChoice

    public init(
        token: [UInt8],
        fingerprint: [UInt8],
        name: String,
        main: PCMainChoice = PCMainChoice(change: 0, computer: .mac)
    ) {
        self.token = token
        self.fingerprint = fingerprint
        self.name = name
        self.main = main
    }
}

/// Injected so tests never touch the real keychain.
public protocol PCStoring: AnyObject {
    func load() -> PCStoredPeer?
    func save(_ peer: PCStoredPeer) throws
    func forget() throws
}

/// In-memory store for tests and for a process that has not opened the keychain yet.
public final class PCMemoryStore: PCStoring, @unchecked Sendable {
    private var peer: PCStoredPeer?

    public init(peer: PCStoredPeer? = nil) {
        self.peer = peer
    }

    public func load() -> PCStoredPeer? { peer }

    public func save(_ peer: PCStoredPeer) throws {
        self.peer = peer
    }

    public func forget() throws {
        peer = nil
    }
}
