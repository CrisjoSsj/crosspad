import Foundation

public struct PCMainChoice: Equatable, Sendable {
    public var change: UInt32
    public var computer: PCComputer

    public init(change: UInt32, computer: PCComputer) {
        self.change = change
        self.computer = computer
    }
}

public enum PCMainAction: Equatable, Sendable {
    case send(PCMessage)
    case stopSendingInput
    case applied(PCMainChoice)
    case refused(PCMainRefuseReason)
    case linkLost
    case sendAvailability
}

/// MAIN / MAIN_OK / MAIN_REFUSED for one computer. The same machine runs on both sides.
public struct PCMainControl: Equatable, Sendable {
    public static let answerLimit = 3.0

    public let identity: PCComputer
    public private(set) var stored: PCMainChoice
    public private(set) var pending: PCMainChoice?
    public var allowsControlByPeer: Bool
    public var desktopLocked: Bool
    public private(set) var isSettling = false

    public var main: PCComputer { stored.computer }

    private var pendingSince: TimeInterval?
    private var sentSettlement = false
    private var receivedSettlement = false

    public init(
        identity: PCComputer,
        stored: PCMainChoice = PCMainChoice(change: 0, computer: .mac),
        allowsControlByPeer: Bool,
        desktopLocked: Bool = false
    ) {
        self.identity = identity
        self.stored = stored
        self.allowsControlByPeer = allowsControlByPeer
        self.desktopLocked = desktopLocked
    }

    public mutating func choose(_ computer: PCComputer, now: TimeInterval) -> [PCMainAction] {
        guard pending == nil, !isSettling else { return [] }
        guard computer != stored.computer else { return [] }
        // The computer that would be controlled must already have allowed it.
        if computer != identity, let reason = refuseReason() {
            return [.refused(reason)]
        }
        let next = stored.change &+ 1
        pending = PCMainChoice(change: next, computer: computer)
        pendingSince = now
        return [.send(.main(change: next, computer: computer)), .stopSendingInput]
    }

    public mutating func afterWelcome(now: TimeInterval) -> [PCMainAction] {
        _ = now
        pending = nil
        pendingSince = nil
        isSettling = true
        sentSettlement = true
        receivedSettlement = false
        return [.send(.main(change: stored.change, computer: stored.computer))]
    }

    public mutating func receive(_ message: PCMessage, now: TimeInterval) -> [PCMainAction] {
        _ = now
        switch message {
        case .main(let change, let computer):
            return receiveMain(PCMainChoice(change: change, computer: computer))
        case .mainOK(let change):
            return receiveOK(change)
        case .mainRefused(let change, let reason):
            return receiveRefused(change: change, reason: reason)
        default:
            return []
        }
    }

    public mutating func tick(now: TimeInterval) -> [PCMainAction] {
        guard let pendingSince, pending != nil else { return [] }
        guard now - pendingSince >= Self.answerLimit else { return [] }
        pending = nil
        self.pendingSince = nil
        return [.linkLost]
    }

    public mutating func linkLost() -> [PCMainAction] {
        pending = nil
        pendingSince = nil
        isSettling = false
        sentSettlement = false
        receivedSettlement = false
        return []
    }

    private mutating func receiveMain(_ incoming: PCMainChoice) -> [PCMainAction] {
        if isSettling {
            return settle(with: incoming)
        }
        if let pending {
            return receiveMainWhilePending(incoming, pending: pending)
        }
        return receiveLiveMain(incoming)
    }

    private mutating func receiveLiveMain(_ incoming: PCMainChoice) -> [PCMainAction] {
        if incoming.change < stored.change {
            return [.send(.mainRefused(change: incoming.change, reason: .olderChange))]
        }
        if incoming.change == stored.change {
            if incoming.computer == stored.computer {
                return [.send(.mainOK(change: incoming.change))]
            }
            return applyTie(incoming)
        }
        return acceptOrRefuse(incoming)
    }

    private mutating func receiveMainWhilePending(_ incoming: PCMainChoice, pending: PCMainChoice) -> [PCMainAction] {
        if incoming.change > pending.change {
            self.pending = nil
            pendingSince = nil
            return acceptOrRefuse(incoming)
        }
        if incoming.change < pending.change {
            return [.send(.mainRefused(change: incoming.change, reason: .olderChange))]
        }
        if incoming.computer == pending.computer {
            return apply(incoming, replyOK: true)
        }
        if incoming.computer == .mac {
            return apply(incoming, replyOK: true)
        }
        return [.send(.mainRefused(change: incoming.change, reason: .olderChange))]
    }

    /// Equal numbers and different answers: the Mac is the main one.
    private mutating func applyTie(_ incoming: PCMainChoice) -> [PCMainAction] {
        if incoming.computer == .mac {
            return apply(incoming, replyOK: true)
        }
        if stored.computer == .mac {
            return [.send(.mainRefused(change: incoming.change, reason: .olderChange))]
        }
        return apply(PCMainChoice(change: incoming.change, computer: .mac), replyOK: true)
    }

    private mutating func acceptOrRefuse(_ incoming: PCMainChoice) -> [PCMainAction] {
        if wouldBeControlled(by: incoming.computer) {
            if let reason = refuseReason() {
                return [.send(.mainRefused(change: incoming.change, reason: reason))]
            }
        }
        return apply(incoming, replyOK: true)
    }

    private mutating func settle(with incoming: PCMainChoice) -> [PCMainAction] {
        receivedSettlement = true
        let winner = Self.winner(local: stored, peer: incoming)
        var actions: [PCMainAction] = []
        if wouldBeControlled(by: winner.computer), let reason = refuseReason() {
            let fallback = PCMainChoice(change: winner.change, computer: .mac)
            actions.append(.send(.mainRefused(change: incoming.change, reason: reason)))
            if stored != fallback {
                let wasMain = stored.computer == identity
                stored = fallback
                actions.append(.applied(fallback))
                if wasMain { actions.append(.sendAvailability) }
            }
        } else if stored != winner {
            let wasMain = stored.computer == identity
            stored = winner
            actions.append(.applied(winner))
            if wasMain, winner.computer != identity {
                actions.append(.sendAvailability)
            }
        }
        finishSettlementIfReady()
        return actions
    }

    private mutating func receiveOK(_ change: UInt32) -> [PCMainAction] {
        guard let pending, pending.change == change else { return [] }
        let wasMain = stored.computer == identity
        stored = pending
        self.pending = nil
        pendingSince = nil
        var actions: [PCMainAction] = [.applied(stored)]
        if wasMain, stored.computer != identity {
            actions.append(.sendAvailability)
        }
        return actions
    }

    private mutating func receiveRefused(change: UInt32, reason: PCMainRefuseReason) -> [PCMainAction] {
        if isSettling {
            let fallback = PCMainChoice(change: max(stored.change, change), computer: .mac)
            var actions: [PCMainAction] = []
            if stored != fallback {
                stored = fallback
                actions.append(.applied(fallback))
            }
            finishSettlementIfReady()
            return actions
        }
        if let pending, pending.change == change {
            self.pending = nil
            pendingSince = nil
            return [.refused(reason)]
        }
        // Settlement has no MAIN_OK: a refuse after the reports means the Mac stays main.
        if reason != .olderChange, stored.computer != .mac {
            let fallback = PCMainChoice(change: max(stored.change, change), computer: .mac)
            stored = fallback
            return [.applied(fallback)]
        }
        return []
    }

    private mutating func apply(_ choice: PCMainChoice, replyOK: Bool) -> [PCMainAction] {
        let wasMain = stored.computer == identity
        stored = choice
        pending = nil
        pendingSince = nil
        var actions: [PCMainAction] = []
        if replyOK {
            actions.append(.send(.mainOK(change: choice.change)))
        }
        actions.append(.applied(choice))
        if wasMain, choice.computer != identity {
            actions.append(.sendAvailability)
        }
        return actions
    }

    private func wouldBeControlled(by computer: PCComputer) -> Bool {
        computer != identity
    }

    private func refuseReason() -> PCMainRefuseReason? {
        if desktopLocked { return .desktopLocked }
        if !allowsControlByPeer { return .needsPermission }
        return nil
    }

    private mutating func finishSettlementIfReady() {
        if sentSettlement, receivedSettlement {
            isSettling = false
        }
    }

    static func winner(local: PCMainChoice, peer: PCMainChoice) -> PCMainChoice {
        if peer.change > local.change { return peer }
        if local.change > peer.change { return local }
        if local.computer == peer.computer { return local }
        return PCMainChoice(change: local.change, computer: .mac)
    }
}
