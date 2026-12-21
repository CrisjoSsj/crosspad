/// A Windows computer the person can pick while pairing.
public struct PairingCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum PairingStep: Equatable, Sendable {
    case searching([PairingCandidate])
    case connecting(name: String)
    case code(String, name: String)
    /// The person confirmed here; the other computer has not yet.
    case waitingForPeer(String, name: String)
    case done(name: String)
    case failed(String)
}

/// From PC link callbacks and the person's choices to the pairing window.
public struct PairingFlow: Sendable {
    public private(set) var cancelled = false
    private var step: PairingStep?
    private var name = ""
    private var code = ""

    public init() {}

    public mutating func open() -> PairingStep {
        cancelled = false
        name = ""
        code = ""
        step = .searching([])
        return .searching([])
    }

    public mutating func found(_ list: [PairingCandidate]) -> PairingStep {
        guard case .searching = step else { return current }
        step = .searching(list)
        return .searching(list)
    }

    public mutating func pick(id: String) -> PairingStep {
        guard case .searching(let list) = step, let candidate = list.first(where: { $0.id == id }) else {
            return current
        }
        name = candidate.name
        step = .connecting(name: name)
        return .connecting(name: name)
    }

    public mutating func showCode(_ code: String) -> PairingStep {
        self.code = code
        step = .code(code, name: name)
        return .code(code, name: name)
    }

    public mutating func confirm() -> PairingStep {
        step = .waitingForPeer(code, name: name)
        return .waitingForPeer(code, name: name)
    }

    public mutating func paired() -> PairingStep {
        step = .done(name: name)
        return .done(name: name)
    }

    public mutating func fail(_ reason: String) -> PairingStep {
        step = .failed(reason)
        return .failed(reason)
    }

    public mutating func retry() -> PairingStep {
        open()
    }

    /// Closing the window ends the attempt. There is no step left on screen.
    public mutating func close() -> PairingStep? {
        cancelled = true
        step = nil
        return nil
    }

    private var current: PairingStep { step ?? .searching([]) }
}
