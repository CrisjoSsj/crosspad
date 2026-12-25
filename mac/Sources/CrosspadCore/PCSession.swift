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

    /// True while a crossing is waiting for ENTERED or the cursor is on the other computer.
    public var cursorIsAway: Bool {
        switch self {
        case .remote, .active: true
        case .off, .offline, .idle, .paused: false
        }
    }
}

public enum PCSessionInput: Equatable, Sendable {
    case linksUp
    case linkLost
    case turnedOff
    case turnedOn
    case macPointerPushedEdge(height: UInt16)
    case peerEnter(edge: PCEdge, height: UInt16)
    case entered(width: UInt16)
    /// Width of the Mac desktop in MOVE units, including a device beyond the Mac.
    case desktopWidth(UInt16)
    case returned(height: UInt16)
    case availability(UInt8)
    case incoming(PCMessage)
    case mainChanged(PCComputer)
    case mainChangePending(Bool)
    case settling(Bool)
    case desktopLocked(Bool)
    case emergencyRelease
    case pointerMoved(dx: Int, buttonHeld: Bool)
    /// MOVE, BUTTONS, SCROLL, KEYS or TEXT from the Mac, sent only while the cursor is on the PC.
    case macInput(PCMessage)
    /// Mac cursor is at the edge facing the PC and a move pushed further out.
    case macCursorPushedOut(height: UInt16, buttonHeld: Bool)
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
    /// Mac edge that faces the PC.
    public private(set) var returnEdge: TabletSide

    private var pendingMainChange = false
    private var unsettled = false
    private var lastHeight: UInt16 = 0
    private var enterSentAt: TimeInterval?
    private var heartbeat: LinkHeartbeat?
    private var escape: ReturnEscape
    private var pcAcceptsCursor = true
    private var macLocked = false
    private var macDesktopWidth: UInt16 = 0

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
        escape = ReturnEscape(returnEdge: returnEdge.returnEdge)
    }

    /// One fact: the Mac edge that faces the PC. The long-push escape follows it.
    public mutating func setMacEdge(_ side: TabletSide) {
        returnEdge = side
        escape = ReturnEscape(returnEdge: side.returnEdge, distance: escape.distance)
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
        case .settling(let settling):
            unsettled = settling
            return []
        case .desktopLocked(let locked):
            return setLocked(locked)
        case .mainChanged(let computer):
            return changeMain(computer)
        case .availability(let value):
            return receiveAvailability(value)
        case .macPointerPushedEdge(let height):
            return pushOut(height: height, now: now)
        case .entered(let width):
            return receiveEntered(width: width)
        case .desktopWidth(let width):
            macDesktopWidth = width
            return []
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
        case .macInput(let message):
            guard case .remote(entered: true) = state else { return [] }
            return [.send(message)]
        case .macCursorPushedOut(let height, let buttonHeld):
            return edgeReturn(height: height, buttonHeld: buttonHeld)
        }
    }

    private mutating func linksUp(now: TimeInterval) -> [PCSessionAction] {
        guard state == .offline else { return [] }
        heartbeat = LinkHeartbeat(now: now)
        state = restState()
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
        guard state == .idle, main == .mac, !pendingMainChange, !unsettled, pcAcceptsCursor else { return [] }
        lastHeight = height
        enterSentAt = now
        escape = ReturnEscape(returnEdge: returnEdge.returnEdge)
        state = .remote(entered: false)
        return [.captureMac, .send(.enter(edge: peerEdge, height: height))]
    }

    private mutating func receiveEntered(width: UInt16) -> [PCSessionAction] {
        guard case .remote(entered: false) = state else { return [] }
        state = .remote(entered: true)
        enterSentAt = nil
        escape = ReturnEscape(
            returnEdge: returnEdge.returnEdge,
            distance: ReturnEscape.distance(forDesktopWidth: width)
        )
        return []
    }

    private mutating func receiveReturn(_ height: UInt16) -> [PCSessionAction] {
        guard case .remote(entered: true) = state else { return [] }
        lastHeight = height
        state = .idle
        enterSentAt = nil
        escape.reset()
        return [.releaseHeldInput, .releaseMac(height: height)]
    }

    private mutating func receiveEnter(edge: PCEdge, height: UInt16) -> [PCSessionAction] {
        guard state == .idle, main == .pc, allowsPCControl, !pendingMainChange, !unsettled, !macLocked else { return [] }
        lastHeight = height
        state = .active
        return [.parkMacPointer(edge: edge, height: height), .send(.entered(width: macDesktopWidth))]
    }

    private mutating func receiveIncoming(_ message: PCMessage, now: TimeInterval) -> [PCSessionAction] {
        heartbeat?.heard(at: now)
        switch PCPermission.decide(
            message,
            main: main,
            macAllowsPCControl: allowsPCControl,
            mainChangePending: pendingMainChange,
            unsettled: unsettled
        ) {
        case .endSession:
            var actions: [PCSessionAction] = [.endSession]
            actions += leaveIfAway(sendMessages: false)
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
            state = restState()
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
        case .entered(let width):
            return receiveEntered(width: width)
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
        pcAcceptsCursor = value == 1
        if pcAcceptsCursor {
            if state == .paused { state = .idle }
            return []
        }
        if case .remote = state {
            let actions = leaveRemote(sendLeave: true)
            state = .paused
            return actions
        }
        if state == .idle, main == .mac {
            state = .paused
        }
        return []
    }

    private mutating func setLocked(_ locked: Bool) -> [PCSessionAction] {
        macLocked = locked
        guard main == .pc, state != .offline, state != .off else { return [] }
        if locked {
            var actions = leaveIfAway(sendMessages: true)
            actions.append(.send(.availability(0)))
            return actions
        }
        return [.send(.availability(1))]
    }

    private mutating func changeMain(_ computer: PCComputer) -> [PCSessionAction] {
        let actions = leaveIfAway(sendMessages: true)
        main = computer
        pendingMainChange = false
        unsettled = false
        if state != .offline, state != .off {
            state = restState()
        }
        return actions
    }

    private mutating func emergency() -> [PCSessionAction] {
        leaveIfAway(sendMessages: true)
    }

    /// Long push home is the main computer's way back when RETURN never arrives.
    private mutating func longPush(dx: Int, buttonHeld: Bool) -> [PCSessionAction] {
        guard case .remote = state else { return [] }
        guard escape.moved(dx: dx, buttonHeld: buttonHeld) else { return [] }
        return leaveRemote(sendLeave: true)
    }

    private mutating func edgeReturn(height: UInt16, buttonHeld: Bool) -> [PCSessionAction] {
        guard state == .active, !buttonHeld else { return [] }
        lastHeight = height
        return leaveActive(sendReturn: true, height: height)
    }

    private mutating func loseLink() -> [PCSessionAction] {
        let actions = leaveIfAway(sendMessages: false)
        heartbeat = nil
        pcAcceptsCursor = true
        unsettled = false
        if state != .off {
            state = .offline
        }
        return actions
    }

    private mutating func turnOff() -> [PCSessionAction] {
        guard state != .off else { return [] }
        var actions = leaveIfAway(sendMessages: state != .offline)
        if state != .offline {
            actions.append(.send(.goodbyeFromMac))
        }
        actions.append(.stopLink)
        heartbeat = nil
        state = .off
        return actions
    }

    private mutating func leaveIfAway(sendMessages: Bool) -> [PCSessionAction] {
        if case .remote = state {
            return leaveRemote(sendLeave: sendMessages)
        }
        if state == .active {
            return leaveActive(sendReturn: sendMessages, height: lastHeight)
        }
        return []
    }

    private mutating func leaveRemote(sendLeave: Bool) -> [PCSessionAction] {
        state = restState()
        enterSentAt = nil
        escape.reset()
        var actions: [PCSessionAction] = [.releaseHeldInput, .releaseMac(height: nil)]
        if sendLeave {
            actions.append(.send(.leave))
        }
        return actions
    }

    private mutating func leaveActive(sendReturn: Bool, height: UInt16) -> [PCSessionAction] {
        state = restState()
        var actions: [PCSessionAction] = [.releaseHeldInput, .releaseMac(height: sendReturn ? height : nil)]
        if sendReturn {
            actions.append(.send(.returned(height: height)))
        }
        return actions
    }

    /// After a change, pause only matters while the Mac is the main one and the PC is unavailable.
    private func restState() -> PCSessionState {
        if main == .mac, !pcAcceptsCursor {
            return .paused
        }
        return .idle
    }

    /// The PC edge that faces the Mac is the opposite of the Mac edge that faces the PC.
    private var peerEdge: PCEdge {
        switch returnEdge {
        case .left: .right
        case .right: .left
        }
    }
}
