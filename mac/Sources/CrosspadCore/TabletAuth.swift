import CryptoKit
import Foundation

/// Shared-key identity for the tablet. The cable is trusted; Wi-Fi is not until a proof matches.
public enum TabletAuth {
    public static let keySize = 32
    public static let keyCommand: UInt8 = 0x40
    public static let challengeCommand: UInt8 = 0x41
    public static let proofType: UInt8 = 5
    public static let noKeyType: UInt8 = 6
    public static let context = Array("crosspad-tablet-auth-v1".utf8)
    public static let wifiTimeout = 2.0

    public static let noKeyStatus =
        "Conecta la tablet por cable una vez para poder usar el Wi‑Fi"
    public static let proofFailedStatus =
        "Esta tablet no es la tuya, o cambió. Conéctala por cable una vez"
    public static let noKeyArrangement = "Falta conectar por cable una vez"
    public static let proofFailedArrangement = "Esta tablet no es la tuya"

    public static func proof(key: [UInt8], nonce: [UInt8]) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(
            for: Data(context + nonce), using: SymmetricKey(data: Data(key))))
    }

    /// Constant-time check: a near-miss must not leak how many bytes matched.
    public static func proofIsValid(_ proof: [UInt8], key: [UInt8], nonce: [UInt8]) -> Bool {
        guard proof.count == keySize, key.count == keySize, nonce.count == keySize else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(
            Data(proof), authenticating: Data(context + nonce), using: SymmetricKey(data: Data(key)))
    }

    public static func keyMessage(_ key: [UInt8]) -> [UInt8] {
        [keyCommand] + key
    }

    public static func challengeMessage(_ nonce: [UInt8]) -> [UInt8] {
        [challengeCommand] + nonce
    }
}

public enum TabletAuthAnswer: Equatable, Sendable {
    case proof([UInt8])
    case noKey
    case timeout
    case linkLost
}

public enum CableAuthAction: Equatable, Sendable {
    case sendKey([UInt8])
    case sendChallenge([UInt8])
    case storeKey([UInt8])
    case finished
    case logFailure
}

/// USB identity: the cable stays usable even when the proof fails.
public struct CableAuthFlow: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case waitingFirstProof
        case waitingProofAfterKey
        case done
        case failed
    }

    public private(set) var state: State = .idle
    private var activeKey: [UInt8]?
    private var nonce: [UInt8] = []

    public init() {}

    public mutating func start(existingKey: [UInt8]?, nonce: [UInt8], newKey: [UInt8]) -> [CableAuthAction] {
        self.nonce = nonce
        if let existingKey {
            activeKey = existingKey
            state = .waitingFirstProof
            return [.sendChallenge(nonce)]
        }
        activeKey = newKey
        state = .waitingProofAfterKey
        return [.sendKey(newKey), .sendChallenge(nonce)]
    }

    public mutating func handle(
        _ answer: TabletAuthAnswer, nonce: [UInt8], newKey: [UInt8]
    ) -> [CableAuthAction] {
        switch (state, answer) {
        case (.waitingFirstProof, .proof(let proof)):
            if let activeKey, TabletAuth.proofIsValid(proof, key: activeKey, nonce: self.nonce) {
                state = .done
                return [.finished]
            }
            return retry(nonce: nonce, newKey: newKey)
        case (.waitingFirstProof, .noKey):
            return retry(nonce: nonce, newKey: newKey)
        case (.waitingProofAfterKey, .proof(let proof)):
            if let activeKey, TabletAuth.proofIsValid(proof, key: activeKey, nonce: self.nonce) {
                state = .done
                return [.storeKey(activeKey), .finished]
            }
            state = .failed
            return [.logFailure]
        case (.waitingFirstProof, .timeout), (.waitingFirstProof, .linkLost),
             (.waitingProofAfterKey, .timeout), (.waitingProofAfterKey, .linkLost),
             (.waitingProofAfterKey, .noKey):
            state = .failed
            return [.logFailure]
        default:
            return []
        }
    }

    private mutating func retry(nonce: [UInt8], newKey: [UInt8]) -> [CableAuthAction] {
        self.nonce = nonce
        activeKey = newKey
        state = .waitingProofAfterKey
        return [.sendKey(newKey), .sendChallenge(nonce)]
    }
}

public enum WifiAuthReject: Equatable, Sendable {
    case noKey
    case proofFailed
}

public enum WifiAuthAction: Equatable, Sendable {
    case sendChallenge([UInt8])
    case trusted
    case rejected(WifiAuthReject)
}

/// Wireless identity: anything but the right proof drops the tablet.
public struct WifiAuthFlow: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case waitingProof
        case trusted
        case rejected
    }

    public private(set) var state: State = .idle
    private var nonce: [UInt8] = []

    public init() {}

    public mutating func start(hasKey: Bool, nonce: [UInt8]) -> [WifiAuthAction] {
        guard hasKey else {
            state = .rejected
            return [.rejected(.noKey)]
        }
        self.nonce = nonce
        state = .waitingProof
        return [.sendChallenge(nonce)]
    }

    public mutating func handle(_ answer: TabletAuthAnswer, key: [UInt8]) -> [WifiAuthAction] {
        guard state == .waitingProof else { return [] }
        switch answer {
        case .proof(let proof):
            if TabletAuth.proofIsValid(proof, key: key, nonce: nonce) {
                state = .trusted
                return [.trusted]
            }
            state = .rejected
            return [.rejected(.proofFailed)]
        case .noKey:
            state = .rejected
            return [.rejected(.noKey)]
        case .timeout, .linkLost:
            state = .rejected
            return [.rejected(.proofFailed)]
        }
    }
}
