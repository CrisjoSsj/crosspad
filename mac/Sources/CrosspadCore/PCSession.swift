import Foundation

public enum PCSessionState: Equatable, Sendable {
    case off
    case offline
    case idle
    case paused
    /// Mac is the main one and its cursor is on the PC.
    case remote(entered: Bool)
    /// PC is the main one and its input is applied on the Mac.
    case active
}

public enum PCSessionInput: Equatable, Sendable {
    case linksUp
    case linkLost
    case turnedOff
    case turnedOn
    case macPointerPushedEdge(height: UInt16)
    case peerEnter(edge: PCEdge, height: UInt16)
    case entered
    case returned(height: UInt16)
    case availability(UInt8)
    case incoming(PCMessage)
    case mainChanged(PCComputer)
    case mainChangePending(Bool)
    case emergencyRelease
    case pointerMoved(dx: Int, buttonHeld: Bool)
    case tick
    case heardFromPC
}

public enum PCSessionAction: Equatable, Sendable {
    case captureMac
    case parkMacPointer(edge: PCEdge, height: UInt16)
    case releaseMac(height: UInt16?)
    case releaseHeldInput
    case send(PCMessage)
    case startLink
    case stopLink
    case endSession
    case applyMove(dx: Int16, dy: Int16)
    case applyButtons(UInt8)
    case applyScroll(vertical: Int16, horizontal: Int16)
    case applyKeys([UInt8])
}

/// Mac session with one PC. Pure: inputs in, actions out. Every remote or active exit
/// gives the cursor back to its own computer and releases held buttons and keys.
public struct PCSession: Sendable {
    public static let enterTimeout = 1.5

    public private(set) var state: PCSessionState
    public private(set) var main: PCComputer
    public var allowsPCControl: Bool
    /// Mac edge that faces the PC; the long push home goes toward this edge.
    public let returnEdge: TabletSide

    private var pendingMainChange = false
    private var crossingHeight: UInt16 = 0
    private var enterSentAt: TimeInterval?
    private var heartbeat: LinkHeartbeat?
    private var escape: ReturnEscape
    private var pcAcceptsCursor = true

    public init(
        enabled: Bool = true,
        main: PCComputer = .mac,
        allowsPCControl: Bool = false,
        returnEdge: TabletSide = .right
    ) {
        state = enabled ? .offline : .off
        self.main = main
        self.allowsPCControl = allowsPCControl
        self.returnEdge = returnEdge
        escape = ReturnEscape(returnEdge: returnEdge)
    }

    public mutating func handle(_ input: PCSessionInput, now: TimeInterval) -> [PCSessionAction] {
        if case .turnedOff = input {
            return turnOff()
        }
        if state == .off {
            guard case .turnedOn = input else { return [] }
            state = .offline
            return [.startLink]
        }
        switch input {
        case .turnedOn:
            return []
        case .turnedOff:
            return []
        case .linksUp:
            return linksUp(now: now)
        case .linkLost:
            return loseLink()
        case .heardFromPC:
            heartbeat?.heard(at: now)
            return []
        case .tick:
            return tick(now: now)
        case .mainChangePending(let pending):
            pendingMainChange = pending
            return []
        case .mainChanged(let computer):
            return changeMain(computer)
        case .availability(let value):
            return receiveAvailability(value)
        case .macPointerPushedEdge(let height):
            return pushOut(height: height, now: now)
        case .entered:
            return receiveEntered()
        case .returned(let height):
            return receiveReturn(height)
        case .peerEnter(let edge, let height):
            return receiveEnter(edge: edge, height: height)
        case .incoming(let message):
            return receiveIncoming(message, now: now)
        case .emergencyRelease:
            return emergency()
        case .pointerMoved(let dx, let buttonHeld):
            return longPush(dx: dx, buttonHeld: buttonHeld)
        }
    }

    private mutating func linksUp(now: TimeInterval) -> [PCSessionAction] {
        guard state == .offline else { return [] }
        heartbeat = LinkHeartbeat(now: now)
        state = pcAcceptsCursor || main == .pc ? .idle : .paused
        return []
    }

    private mutating func tick(now: TimeInterval) -> [PCSessionAction] {
        var actions: [PCSessionAction] = []
        if case .remote(entered: false) = state, let enterSentAt, now - enterSentAt >= Self.enterTimeout {
            actions += leaveRemote(sendLeave: true)
        }
        guard var beat = heartbeat, state != .offline, state != .off else { return actions }
        switch beat.tick(now: now) {
        case .wait:
            heartbeat = beat
        case .sendHello:
            heartbeat = beat
            actions.append(.send(.ping))
        case .lost:
            heartbeat = nil
            actions += loseLink()
        }
        return actions
    }

    private mutating func pushOut(height: UInt16, now: TimeInterval) -> [PCSessionAction] {
        guard state == .idle, main == .mac, !pendingMainChange, pcAcceptsCursor else { return [] }
        crossingHeight = height
        enterSentAt = now
        state = .remote(entered: false)
        return [.captureMac, .send(.enter(edge: peerEdge, height: height))]
    }

    private mutating func receiveEntered() -> [PCSessionAction] {
        guard case .remote(entered: false) = state else { return [] }
        state = .remote(entered: true)
        enterSentAt = nil
        return []
    }

    private mutating func receiveReturn(_ height: UInt16) -> [PCSessionAction] {
        guard case .remote(entered: true) = state else { return [] }
        state = .idle
        enterSentAt = nil
        return [.releaseHeldInput, .releaseMac(height: height)]
    }

    private mutating func receiveEnter(edge: PCEdge, height: UInt16) -> [PCSessionAction] {
        guard state == .idle, main == .pc, allowsPCControl, !pendingMainChange else { return [] }
        crossingHeight = height
        escape.reset()
        state = .active
        return [.parkMacPointer(edge: edge, height: height), .send(.entered)]
    }

    private mutating func receiveIncoming(_ message: PCMessage, now: TimeInterval) -> [PCSessionAction] {
        heartbeat?.heard(at: now)
        switch PCPermission.decide(
            message,
            main: main,
            macAllowsPCControl: allowsPCControl,
            mainChangePending: pendingMainChange
        ) {
        case .endSession:
            var actions: [PCSessionAction] = [.endSession]
            actions += leaveIfAway()
            state = .offline
            heartbeat = nil
            return actions
        case .ignore:
            return []
        case .accept:
            return applyAccepted(message)
        }
    }

    private mutating func applyAccepted(_ message: PCMessage) -> [PCSessionAction] {
        switch message {
        case .leave:
            guard state == .active else { return [] }
            state = .idle
            return [.releaseHeldInput, .releaseMac(height: nil)]
        case .move(let dx, let dy):
            guard state == .active else { return [] }
            return [.applyMove(dx: dx, dy: dy)]
        case .buttons(let buttons):
            guard state == .active else { return [] }
            return [.applyButtons(buttons)]
        case .scroll(let vertical, let horizontal):
            guard state == .active else { return [] }
            return [.applyScroll(vertical: vertical, horizontal: horizontal)]
        case .keys(let report):
            guard state == .active else { return [] }
            return [.applyKeys(report)]
        case .enter(let edge, let height):
            return receiveEnter(edge: edge, height: height)
        case .entered:
            return receiveEntered()
        case .returned(let height):
            return receiveReturn(height)
        case .availability(let value):
            return receiveAvailability(value)
        case .goodbyeFromPC:
            return loseLink()
        default:
            return []
        }
    }

    private mutating func receiveAvailability(_ value: UInt8) -> [PCSessionAction] {
        let accepts = value == 1
        pcAcceptsCursor = accepts
        if accepts {
            if state == .paused { state = .idle }
            return []
        }
        if case .remote = state {
            var actions = leaveRemote(sendLeave: true)
            state = .paused
            return actions
        }
        if state == .idle {
            state = .paused
        }
        return []
    }

    private mutating func changeMain(_ computer: PCComputer) -> [PCSessionAction] {
        let actions = leaveIfAway()
        main = computer
        pendingMainChange = false
        if state != .offline, state != .off, state != .paused {
            state = .idle
        }
        return actions
    }

    private mutating func emergency() -> [PCSessionAction] {
        leaveIfAway()
    }

    private mutating func longPush(dx: Int, buttonHeld: Bool) -> [PCSessionAction] {
        guard state == .active else { return [] }
        guard escape.moved(dx: dx, buttonHeld: buttonHeld) else { return [] }
        return leaveActive(sendReturn: true)
    }

    private mutating func loseLink() -> [PCSessionAction] {
        let actions = leaveIfAway()
        heartbeat = nil
        pcAcceptsCursor = true
        if state != .off {
            state = .offline
        }
        return actions
    }

    private mutating func turnOff() -> [PCSessionAction] {
        guard state != .off else { return [] }
        var actions = leaveIfAway()
        if state != .offline {
            actions.append(.send(.goodbyeFromMac))
        }
        actions.append(.stopLink)
        heartbeat = nil
        state = .off
        return actions
    }

    private mutating func leaveIfAway() -> [PCSessionAction] {
        if case .remote = state {
            return leaveRemote(sendLeave: true)
        }
        if state == .active {
            return leaveActive(sendReturn: true)
        }
        return []
    }

    private mutating func leaveRemote(sendLeave: Bool) -> [PCSessionAction] {
        state = .idle
        enterSentAt = nil
        var actions: [PCSessionAction] = [.releaseHeldInput, .releaseMac(height: nil)]
        if sendLeave {
            actions.append(.send(.leave))
        }
        return actions
    }

    private mutating func leaveActive(sendReturn: Bool) -> [PCSessionAction] {
        state = .idle
        escape.reset()
        var actions: [PCSessionAction] = [.releaseHeldInput, .releaseMac(height: nil)]
        if sendReturn {
            actions.append(.send(.returned(height: crossingHeight)))
        }
        return actions
    }

    /// The PC edge that faces the Mac is the opposite of the Mac edge that faces the PC.
    private var peerEdge: PCEdge {
        switch returnEdge {
        case .left: .right
        case .right: .left
        }
    }
}
