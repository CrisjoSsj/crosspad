/// Where the shared mouse and keyboard currently act.
///
/// End states: `.local` (Mac has the cursor), `.offline` (a link is down; Mac has the cursor),
/// `.paused` (linked, but the tablet switched sharing off) and `.off` (the person switched
/// sharing off on the Mac). `.remote` always has a way out: the strip on the tablet, the arm
/// timeout, the emergency shortcut, a lost link, turning sharing off, the tablet pausing, or a
/// long push toward the return edge when the strip is silent.
public enum BridgeState: Equatable, Sendable {
    case off
    case offline
    case local
    /// Linked, but the tablet is not accepting the cursor.
    case paused
    /// `armed` becomes true once the parked tablet pointer has left the edge strip,
    /// so the pointer passing through the strip while parking does not bounce it back.
    case remote(armed: Bool)
}

public enum BridgeInput: Equatable, Sendable {
    case linksUp
    case linkLost
    case macPointerPushedEdge(y: Double)
    case tabletEdge(TabletEdgeEvent)
    case tabletAvailability(TabletAvailability)
    case turnedOff
    case turnedOn
    case armTimeout
    case emergencyRelease
    /// The person pushed toward the return edge past the parking distance and the strip said nothing.
    case returnEscape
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
    /// Open the USB or adb link to the tablet.
    case startLink
    /// Drop the link and do not reconnect until sharing is turned on again.
    case stopLink
}

public struct Bridge: Sendable {
    public private(set) var state: BridgeState
    /// Last availability the tablet reported. The greeting arrives before `linksUp`, so this
    /// is remembered while offline and applied when the link comes up.
    public private(set) var tabletAvailability: TabletAvailability = .accepting
    /// Height of the last crossing, so a silent-strip escape can return to the same place.
    private var crossingY = 0.5

    public init(enabled: Bool = true) {
        state = enabled ? .offline : .off
    }

    public mutating func handle(_ input: BridgeInput) -> [BridgeAction] {
        if case .turnedOff = input {
            return turnOff()
        }
        if state == .off {
            guard case .turnedOn = input else { return [] }
            state = .offline
            return [.startLink]
        }
        switch (state, input) {
        case (.offline, .tabletAvailability(let availability)):
            tabletAvailability = availability
            return []
        case (.offline, .linksUp):
            state = tabletAvailability.acceptsCursor ? .local : .paused
            return []
        case (.remote, .linkLost):
            tabletAvailability = .accepting
            state = .offline
            return [.releaseMacInPlace]
        case (_, .linkLost):
            tabletAvailability = .accepting
            state = .offline
            return []
        case (.local, .macPointerPushedEdge(let y)):
            crossingY = y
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
        case (.remote, .returnEscape):
            state = .local
            return [.releaseMac(y: crossingY)]
        case (.local, .tabletAvailability(let availability)) where !availability.acceptsCursor:
            tabletAvailability = availability
            state = .paused
            return []
        case (.remote, .tabletAvailability(let availability)) where !availability.acceptsCursor:
            tabletAvailability = availability
            state = .paused
            return [.releaseMacInPlace]
        case (.paused, .tabletAvailability(.accepting)):
            tabletAvailability = .accepting
            state = .local
            return []
        case (.paused, .tabletAvailability(let availability)):
            tabletAvailability = availability
            return []
        case (.local, .tabletAvailability(.accepting)):
            tabletAvailability = .accepting
            return []
        default:
            return []
        }
    }

    /// Sharing off on the Mac: give the cursor back if the tablet had it, then drop the link.
    private mutating func turnOff() -> [BridgeAction] {
        guard state != .off else { return [] }
        var actions: [BridgeAction] = []
        if case .remote = state {
            actions.append(.releaseMacInPlace)
        }
        actions.append(.stopLink)
        tabletAvailability = .accepting
        state = .off
        return actions
    }
}
