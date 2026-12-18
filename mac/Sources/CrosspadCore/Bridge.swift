/// Where the shared mouse and keyboard currently act.
///
/// End states: `.local` (Mac has the cursor) and `.offline` (a link is down; Mac has the cursor).
/// `.remote` always has a way out: the strip on the tablet, the arm timeout, the emergency
/// shortcut or a lost link all return the cursor to the Mac.
public enum BridgeState: Equatable, Sendable {
    case offline
    case local
    /// `armed` becomes true once the parked tablet pointer has left the edge strip,
    /// so the pointer passing through the strip while parking does not bounce it back.
    case remote(armed: Bool)
}

public enum BridgeInput: Equatable, Sendable {
    case linksUp
    case linkLost
    case macPointerPushedEdge(y: Double)
    case tabletEdge(TabletEdgeEvent)
    case armTimeout
    case emergencyRelease
}

public enum BridgeAction: Equatable, Sendable {
    /// Hide and freeze the Mac cursor and start forwarding input to the tablet.
    case captureMac
    /// Move the tablet pointer onto its edge at this height, then just inside it.
    case parkTabletPointer(y: Double)
    /// Stop forwarding and show the Mac cursor at the edge, at this height.
    case releaseMac(y: Double)
    /// Stop forwarding and show the Mac cursor where it was captured.
    case releaseMacInPlace
}

public struct Bridge: Sendable {
    public private(set) var state: BridgeState = .offline

    public init() {}

    public mutating func handle(_ input: BridgeInput) -> [BridgeAction] {
        switch (state, input) {
        case (.offline, .linksUp):
            state = .local
            return []
        case (.remote, .linkLost):
            state = .offline
            return [.releaseMacInPlace]
        case (_, .linkLost):
            state = .offline
            return []
        case (.local, .macPointerPushedEdge(let y)):
            state = .remote(armed: false)
            return [.captureMac, .parkTabletPointer(y: y)]
        case (.remote(armed: false), .tabletEdge(.exit)):
            state = .remote(armed: true)
            return []
        case (.remote(armed: true), .tabletEdge(.enter(let y))):
            state = .local
            return [.releaseMac(y: y)]
        case (.remote(armed: false), .armTimeout):
            state = .local
            return [.releaseMacInPlace]
        case (.remote, .emergencyRelease):
            state = .local
            return [.releaseMacInPlace]
        default:
            return []
        }
    }
}
