import Foundation

/// Pure Mac-side driver for one TLS connection to the PC.
/// Glue feeds bytes and ticks; this type decides every frame and every close.
public struct PCLinkDriver: Sendable {
    public enum Mode: Equatable, Sendable {
        case pairing(macNonce: [UInt8], token: [UInt8])
        case authenticate(token: [UInt8])
    }

    public enum Problem: Equatable, Sendable {
        case pairingMismatch
        case pairingCancelled
        case pairingTimeout
        case pairingFailed
        case unexpectedMessage
        case badFrame
        case linkLost
        case authFailed
    }

    public enum Output: Equatable, Sendable {
        case send(PCMessage)
        case showCode(String)
        case store(token: [UInt8], fingerprint: [UInt8])
        case session(PCSessionAction)
        case main(PCMainChoice)
        case connected
        case error(Problem)
        case permissionNeeded
        case close
    }

    public static let welcomeLimit = 2.0

    public let mode: Mode
    public private(set) var fingerprint: [UInt8] = []
    public private(set) var isSettled = false
    public private(set) var isClosed = false
    /// The PC types characters sent as text. An earlier app only understands keys.
    public private(set) var typesText = false

    public var session: PCSession
    public var main: PCMainControl

    private var decoder = PCFrameDecoder()
    private var pairing: PCPairing?
    private var welcomed = false
    private var handshakeStarted: TimeInterval = 0
    /// Mac edge that faces the PC. The PC edge in PLACEMENT is the opposite.
    public private(set) var returnEdge: TabletSide

    private var pcEdgeFacingMac: PCEdge {
        PCEdge.facingMac(whenMacFaces: returnEdge)
    }

    public init(
        mode: Mode,
        storedMain: PCMainChoice,
        allowsPCControl: Bool,
        returnEdge: TabletSide = .right
    ) {
        self.mode = mode
        self.returnEdge = returnEdge
        session = PCSession(
            main: storedMain.computer,
            allowsPCControl: allowsPCControl,
            returnEdge: returnEdge
        )
        main = PCMainControl(
            identity: .mac,
            stored: storedMain,
            allowsControlByPeer: allowsPCControl
        )
    }

    public mutating func tlsReady(fingerprint: [UInt8], now: TimeInterval) -> [Output] {
        guard !isClosed else { return [] }
        self.fingerprint = fingerprint
        handshakeStarted = now
        switch mode {
        case .pairing(let macNonce, let token):
            var pairing = PCPairing(fingerprint: fingerprint, macNonce: macNonce, token: token)
            let outputs = applyPairing(pairing.start(now: now))
            self.pairing = pairing
            return outputs
        case .authenticate(let token):
            return [.send(.hello(version: 1, mode: .authenticate(token: token)))]
        }
    }

    public mutating func receive(_ bytes: [UInt8], now: TimeInterval) -> [Output] {
        guard !isClosed else { return [] }
        let messages: [PCMessage]
        do {
            messages = try decoder.feed(bytes)
        } catch {
            return end(with: .badFrame)
        }
        var outputs: [Output] = []
        for message in messages {
            outputs += handle(message, now: now)
            if isClosed { break }
        }
        return outputs
    }

    public mutating func confirmCode(now: TimeInterval) -> [Output] {
        guard var pairing, !isClosed else { return [] }
        let outputs = applyPairing(pairing.personConfirmed(now: now))
        self.pairing = pairing
        return outputs
    }

    public mutating func cancelPairing(now: TimeInterval) -> [Output] {
        guard var pairing, !isClosed else { return [] }
        let outputs = applyPairing(pairing.personCancelled(now: now))
        self.pairing = pairing
        return outputs
    }

    public mutating func chooseMain(_ computer: PCComputer, now: TimeInterval) -> [Output] {
        guard welcomed, isSettled, !isClosed else { return [] }
        return applyMain(main.choose(computer, now: now))
    }

    /// Applies on this connection. Taking permission away while the PC is main makes the Mac main.
    public mutating func setAllowsPCControl(_ allowed: Bool, now: TimeInterval) -> [Output] {
        session.allowsPCControl = allowed
        main.allowsControlByPeer = allowed
        guard !allowed, welcomed, isSettled, !isClosed, main.main == .pc else { return [] }
        return chooseMain(.mac, now: now)
    }

    /// A placement change while connected resends PLACEMENT with the PC edge that faces the Mac.
    public mutating func setMacEdge(_ side: TabletSide) -> [Output] {
        guard !isClosed else { return [] }
        returnEdge = side
        session.setMacEdge(side)
        guard welcomed else { return [] }
        return [.send(.placement(pcEdgeFacingMac))]
    }

    public mutating func sessionInput(_ input: PCSessionInput, now: TimeInterval) -> [Output] {
        guard !isClosed else { return [] }
        if case .desktopLocked(let locked) = input {
            main.desktopLocked = locked
        }
        return applySession(session.handle(input, now: now))
    }

    public mutating func tick(now: TimeInterval) -> [Output] {
        guard !isClosed else { return [] }
        var outputs: [Output] = []
        if var pairing {
            outputs += applyPairing(pairing.tick(now: now))
            self.pairing = pairing
            if isClosed { return outputs }
        }
        if case .authenticate = mode, !welcomed, now - handshakeStarted >= Self.welcomeLimit {
            return outputs + end(with: .authFailed)
        }
        if welcomed {
            outputs += applyMain(main.tick(now: now))
            if isClosed { return outputs }
            outputs += applySession(session.handle(.tick, now: now))
            if session.state == .offline {
                outputs += loseLink()
            }
        }
        return outputs
    }

    public mutating func peerClosed() -> [Output] {
        guard !isClosed else { return [] }
        if case .pairing = mode, pairing?.state != .paired {
            return end(with: .pairingFailed)
        }
        if !welcomed {
            return end(with: .authFailed)
        }
        return loseLink()
    }

    private mutating func handle(_ message: PCMessage, now: TimeInterval) -> [Output] {
        if case .pairing = mode {
            return handlePairing(message, now: now)
        }
        if !welcomed {
            return handleHandshake(message, now: now)
        }
        return handleLive(message, now: now)
    }

    private mutating func handlePairing(_ message: PCMessage, now: TimeInterval) -> [Output] {
        switch message {
        case .pairCommit, .pairReveal, .pairConfirmFromPC, .paired:
            guard var pairing else { return end(with: .pairingFailed) }
            let outputs = applyPairing(pairing.receive(message, now: now))
            self.pairing = pairing
            return outputs
        default:
            return end(with: .unexpectedMessage)
        }
    }

    private mutating func handleHandshake(_ message: PCMessage, now: TimeInterval) -> [Output] {
        guard case .welcome(let version, let availability) = message, (1...2).contains(version) else {
            return end(with: .unexpectedMessage)
        }
        welcomed = true
        typesText = version >= 2
        var outputs: [Output] = [.connected]
        outputs += applySession(session.handle(.linksUp, now: now))
        outputs += applySession(session.handle(.availability(availability), now: now))
        outputs += applySession(session.handle(.settling(true), now: now))
        outputs.append(.send(.placement(pcEdgeFacingMac)))
        outputs += applyMain(main.afterWelcome(now: now))
        return outputs
    }

    private mutating func handleLive(_ message: PCMessage, now: TimeInterval) -> [Output] {
        switch message {
        case .main, .mainOK, .mainRefused:
            var outputs = applySession(session.handle(.heardFromPC, now: now))
            outputs += applyMain(main.receive(message, now: now))
            return outputs
        case .pong:
            return applySession(session.handle(.heardFromPC, now: now))
        default:
            return applySession(session.handle(.incoming(message), now: now))
        }
    }

    private mutating func applyMain(_ actions: [PCMainAction]) -> [Output] {
        var outputs: [Output] = []
        for action in actions {
            switch action {
            case .send(let message):
                outputs.append(.send(message))
            case .stopSendingInput:
                outputs += applySession(session.handle(.mainChangePending(true), now: 0))
            case .applied(let choice):
                outputs.append(.main(choice))
                outputs += applySession(session.handle(.mainChanged(choice.computer), now: 0))
            case .refused(let reason):
                outputs += applySession(session.handle(.mainChangePending(false), now: 0))
                if reason == .needsPermission {
                    outputs.append(.permissionNeeded)
                }
            case .linkLost:
                outputs += loseLink()
            case .sendAvailability:
                let value: UInt8 = main.desktopLocked ? 0 : 1
                outputs.append(.send(.availability(value)))
            }
        }
        if welcomed, !main.isSettling, main.pending == nil, !isSettled, !isClosed {
            isSettled = true
            outputs.append(.main(main.stored))
            outputs += applySession(session.handle(.settling(false), now: 0))
            outputs += applySession(session.handle(.mainChangePending(false), now: 0))
        }
        return outputs
    }

    private mutating func applySession(_ actions: [PCSessionAction]) -> [Output] {
        var outputs: [Output] = []
        for action in actions {
            switch action {
            case .send(let message):
                outputs.append(.send(message))
            case .endSession, .stopLink:
                outputs.append(.session(action))
                outputs += loseLink()
            default:
                outputs.append(.session(action))
            }
        }
        return outputs
    }

    private mutating func applyPairing(_ actions: [PCPairing.Action]) -> [Output] {
        var outputs: [Output] = []
        for action in actions {
            switch action {
            case .send(let message):
                outputs.append(.send(message))
            case .showCode(let code):
                outputs.append(.showCode(code))
            case .store(let token, let fingerprint):
                outputs.append(.store(token: token, fingerprint: fingerprint))
            case .failed(let failure):
                outputs.append(.error(problem(from: failure)))
            case .close:
                isClosed = true
                outputs.append(.close)
            }
        }
        return outputs
    }

    private func problem(from failure: PCPairing.Failure) -> Problem {
        switch failure {
        case .mismatch: .pairingMismatch
        case .cancelled: .pairingCancelled
        case .timeout: .pairingTimeout
        case .outOfOrder, .duplicate: .pairingFailed
        }
    }

    private mutating func loseLink() -> [Output] {
        guard !isClosed else { return [] }
        return end(with: .linkLost)
    }

    /// The only way a connection ends: whatever the reason, the cursor comes home and nothing stays pressed.
    private mutating func end(with problem: Problem) -> [Output] {
        isClosed = true
        isSettled = false
        _ = main.linkLost()
        return applySession(session.handle(.linkLost, now: 0)) + [.error(problem), .close]
    }
}
