import CryptoKit
import Foundation

/// Mac side of pairing: commitment, six-digit code, both confirmations, then the token.
public struct PCPairing: Sendable {
    public static let answerTimeout = 60.0
    public static let attemptLimit = 120.0

    public enum Failure: Equatable, Sendable {
        case mismatch
        case cancelled
        case timeout
        case outOfOrder
        case duplicate
    }

    public enum State: Equatable, Sendable {
        case idle
        case waitingForCommit
        case waitingForReveal
        case showingCode
        case waitingForPeerConfirm
        case waitingForPaired
        case paired
        case failed(Failure)
    }

    public enum Action: Equatable, Sendable {
        case send(PCMessage)
        case showCode(String)
        case store(token: [UInt8], fingerprint: [UInt8])
        case failed(Failure)
        case close
    }

    public private(set) var state: State = .idle
    public private(set) var code: String?
    public private(set) var tokenToStore: [UInt8]?

    private let fingerprint: [UInt8]
    private let macNonce: [UInt8]
    private let token: [UInt8]
    private var commitment: [UInt8] = []
    private var pcNonce: [UInt8] = []
    private var sentConfirm = false
    private var receivedConfirm = false
    private var waitStarted: TimeInterval = 0
    private var waitingForPeer = false
    private var attemptStarted: TimeInterval = 0

    public init(fingerprint: [UInt8], macNonce: [UInt8], token: [UInt8]) {
        self.fingerprint = fingerprint
        self.macNonce = macNonce
        self.token = token
    }

    public static func commitment(pcNonce: [UInt8]) -> [UInt8] {
        sha256(Array("crosspad-commit-v1".utf8) + pcNonce)
    }

    public static func digest(fingerprint: [UInt8], macNonce: [UInt8], pcNonce: [UInt8]) -> [UInt8] {
        sha256(Array("crosspad-pair-v1".utf8) + fingerprint + macNonce + pcNonce)
    }

    public static func code(fingerprint: [UInt8], macNonce: [UInt8], pcNonce: [UInt8]) -> String {
        let digest = digest(fingerprint: fingerprint, macNonce: macNonce, pcNonce: pcNonce)
        var value: UInt64 = 0
        for index in 0..<8 {
            value = (value << 8) | UInt64(digest[index])
        }
        return String(format: "%06d", value % 1_000_000)
    }

    public mutating func start(now: TimeInterval) -> [Action] {
        guard state == .idle else { return [] }
        state = .waitingForCommit
        attemptStarted = now
        beginWait(now: now)
        return [.send(.hello(version: 1, mode: .pair))]
    }

    public mutating func receive(_ message: PCMessage, now: TimeInterval) -> [Action] {
        if case .failed = state { return [] }
        if state == .paired { return [] }
        switch (state, message) {
        case (.waitingForCommit, .pairCommit(let commit)):
            commitment = commit
            state = .waitingForReveal
            beginWait(now: now)
            return [.send(.pairNonce(macNonce))]
        case (.waitingForCommit, .pairReveal), (.waitingForCommit, .pairConfirmFromPC), (.waitingForCommit, .paired):
            return fail(.outOfOrder)
        case (.waitingForReveal, .pairCommit):
            return fail(.duplicate)
        case (.waitingForReveal, .pairReveal(let reveal)):
            return acceptReveal(reveal, now: now)
        case (.waitingForReveal, .pairConfirmFromPC), (.waitingForReveal, .paired):
            return fail(.outOfOrder)
        case (.showingCode, .pairConfirmFromPC):
            receivedConfirm = true
            return []
        case (.showingCode, .pairCommit), (.showingCode, .pairReveal):
            return fail(.duplicate)
        case (.showingCode, .paired):
            return fail(.outOfOrder)
        case (.waitingForPeerConfirm, .pairConfirmFromPC):
            receivedConfirm = true
            return sendTokenIfReady(now: now)
        case (.waitingForPeerConfirm, .pairCommit), (.waitingForPeerConfirm, .pairReveal):
            return fail(.duplicate)
        case (.waitingForPeerConfirm, .paired):
            return fail(.outOfOrder)
        case (.waitingForPaired, .paired):
            tokenToStore = token
            state = .paired
            waitingForPeer = false
            return [.store(token: token, fingerprint: fingerprint)]
        case (.waitingForPaired, .pairConfirmFromPC):
            return fail(.duplicate)
        case (.waitingForPaired, .pairCommit), (.waitingForPaired, .pairReveal):
            return fail(.duplicate)
        default:
            return fail(.outOfOrder)
        }
    }

    public mutating func personConfirmed(now: TimeInterval) -> [Action] {
        guard state == .showingCode else { return [] }
        sentConfirm = true
        var actions: [Action] = [.send(.pairConfirmFromMac)]
        if receivedConfirm {
            actions += sendTokenIfReady(now: now)
        } else {
            state = .waitingForPeerConfirm
            beginWait(now: now)
        }
        return actions
    }

    public mutating func personCancelled(now: TimeInterval) -> [Action] {
        _ = now
        guard state != .idle, state != .paired else { return [] }
        if case .failed = state { return [] }
        return fail(.cancelled)
    }

    public mutating func tick(now: TimeInterval) -> [Action] {
        guard state != .idle, state != .paired else { return [] }
        if case .failed = state { return [] }
        if now - attemptStarted >= Self.attemptLimit {
            return fail(.timeout)
        }
        guard waitingForPeer else { return [] }
        guard now - waitStarted >= Self.answerTimeout else { return [] }
        return fail(.timeout)
    }

    private mutating func acceptReveal(_ reveal: [UInt8], now: TimeInterval) -> [Action] {
        let expected = Self.commitment(pcNonce: reveal)
        guard constantTimeEqual(expected, commitment) else {
            return fail(.mismatch)
        }
        pcNonce = reveal
        let shown = Self.code(fingerprint: fingerprint, macNonce: macNonce, pcNonce: pcNonce)
        code = shown
        state = .showingCode
        waitingForPeer = false
        _ = now
        return [.showCode(shown)]
    }

    private mutating func sendTokenIfReady(now: TimeInterval) -> [Action] {
        guard sentConfirm, receivedConfirm else { return [] }
        state = .waitingForPaired
        beginWait(now: now)
        return [.send(.pairToken(token))]
    }

    private mutating func beginWait(now: TimeInterval) {
        waitStarted = now
        waitingForPeer = true
    }

    private mutating func fail(_ failure: Failure) -> [Action] {
        state = .failed(failure)
        waitingForPeer = false
        tokenToStore = nil
        return [.failed(failure), .close]
    }

    private static func sha256(_ bytes: [UInt8]) -> [UInt8] {
        Array(SHA256.hash(data: Data(bytes)))
    }

    /// Compare every byte so a mismatch does not return early.
    private func constantTimeEqual(_ left: [UInt8], _ right: [UInt8]) -> Bool {
        guard left.count == right.count else { return false }
        var diff: UInt8 = 0
        for index in left.indices {
            diff |= left[index] ^ right[index]
        }
        return diff == 0
    }
}
