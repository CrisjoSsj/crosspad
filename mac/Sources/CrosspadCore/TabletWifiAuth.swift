import CryptoKit
import Foundation

/// Shared-key proofs for Crosspad's own Wi-Fi link. Both cover the tablet certificate.
public enum TabletWifiAuth {
    public static let port: UInt16 = 47812
    public static let handshakeTimeout = 5.0
    public static let browseSeconds = 3.0
    /// After the first helper appears, wait this long so others on the same network can join.
    public static let browseGatherSeconds = 0.3
    public static let magic = Array("CPW1".utf8)
    public static let helloSize = 4 + 1 + TabletAuth.keySize
    public static let macContext = Array("crosspad-wifi-mac-v1".utf8)
    public static let tabletContext = Array("crosspad-wifi-tablet-v1".utf8)

    public static let missingWifiStatus =
        "Abre Crosspad en la tablet y conéctala a la misma red Wi‑Fi"
    public static let missingAutomaticStatus =
        "Conecta la tablet con el cable USB, o abre Crosspad en la tablet y conéctala a la misma red Wi‑Fi"
    public static let localNetworkDeniedStatus =
        "macOS no deja a Crosspad usar la red local. Permítelo en Ajustes del Sistema, Privacidad y seguridad, Red local"

    public static func macProof(
        key: [UInt8], tabletNonce: [UInt8], macNonce: [UInt8], fingerprint: [UInt8]
    ) -> [UInt8] {
        proof(context: macContext, key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
    }

    public static func tabletProof(
        key: [UInt8], tabletNonce: [UInt8], macNonce: [UInt8], fingerprint: [UInt8]
    ) -> [UInt8] {
        proof(
            context: tabletContext, key: key, tabletNonce: tabletNonce, macNonce: macNonce,
            fingerprint: fingerprint)
    }

    public static func tabletProofIsValid(
        _ proof: [UInt8], key: [UInt8], tabletNonce: [UInt8], macNonce: [UInt8], fingerprint: [UInt8]
    ) -> Bool {
        guard proof.count == TabletAuth.keySize, key.count == TabletAuth.keySize,
              tabletNonce.count == TabletAuth.keySize, macNonce.count == TabletAuth.keySize,
              fingerprint.count == TabletAuth.keySize
        else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(
            Data(proof),
            authenticating: Data(tabletContext + tabletNonce + macNonce + fingerprint),
            using: SymmetricKey(data: Data(key)))
    }

    private static func proof(
        context: [UInt8], key: [UInt8], tabletNonce: [UInt8], macNonce: [UInt8], fingerprint: [UInt8]
    ) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(
            for: Data(context + tabletNonce + macNonce + fingerprint),
            using: SymmetricKey(data: Data(key))))
    }
}

public enum TabletWifiHandshakeReject: Equatable, Sendable {
    case noKeyOnTablet
    case notYourTablet
    case brokenAnswer
    case timeout
}

public enum TabletWifiHandshakeAction: Equatable, Sendable {
    /// Mac nonce followed by the Mac proof.
    case sendProof([UInt8])
    case trusted
    case rejected(TabletWifiHandshakeReject)
}

/// Client side of the TLS handshake: hello in, proof out, then the tablet proof.
public struct TabletWifiHandshake: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case waitingHello
        case waitingTabletProof
        case trusted
        case rejected
    }

    public struct Feed: Equatable, Sendable {
        public var actions: [TabletWifiHandshakeAction]
        public var leftover: [UInt8]
    }

    public private(set) var state: State = .idle
    private var key: [UInt8] = []
    private var macNonce: [UInt8] = []
    private var fingerprint: [UInt8] = []
    private var tabletNonce: [UInt8] = []
    private var buffer: [UInt8] = []
    private var startedAt: TimeInterval = 0
    private var now: TimeInterval = 0

    public init() {}

    public mutating func start(
        key: [UInt8], macNonce: [UInt8], fingerprint: [UInt8], now: TimeInterval
    ) {
        self.key = key
        self.macNonce = macNonce
        self.fingerprint = fingerprint
        startedAt = now
        self.now = now
        buffer = []
        tabletNonce = []
        state = .waitingHello
    }

    public mutating func advance(seconds: TimeInterval) {
        now += seconds
    }

    public mutating func feed(_ bytes: [UInt8]) -> Feed {
        if state == .trusted {
            return Feed(actions: [], leftover: bytes)
        }
        guard state == .waitingHello || state == .waitingTabletProof else {
            return Feed(actions: [], leftover: [])
        }
        buffer.append(contentsOf: bytes)
        if state == .waitingHello {
            return consumeHello()
        }
        return consumeTabletProof()
    }

    public mutating func timeout() -> [TabletWifiHandshakeAction] {
        guard state == .waitingHello || state == .waitingTabletProof else { return [] }
        guard now - startedAt >= TabletWifiAuth.handshakeTimeout else { return [] }
        state = .rejected
        return [.rejected(.timeout)]
    }

    public mutating func linkClosed() -> [TabletWifiHandshakeAction] {
        switch state {
        case .waitingHello:
            state = .rejected
            return [.rejected(.brokenAnswer)]
        case .waitingTabletProof:
            // The tablet closes without a word when the Mac proof is wrong.
            state = .rejected
            return [.rejected(.notYourTablet)]
        default:
            return []
        }
    }

    private mutating func consumeHello() -> Feed {
        guard buffer.count >= TabletWifiAuth.helloSize else {
            if !TabletWifiAuth.magic.starts(with: buffer.prefix(TabletWifiAuth.magic.count)),
               !buffer.isEmpty, buffer.count < TabletWifiAuth.magic.count,
               !TabletWifiAuth.magic.starts(with: buffer) {
                return reject(.brokenAnswer)
            }
            if buffer.count >= TabletWifiAuth.magic.count,
               Array(buffer.prefix(TabletWifiAuth.magic.count)) != TabletWifiAuth.magic {
                return reject(.brokenAnswer)
            }
            return Feed(actions: [], leftover: [])
        }
        let magic = Array(buffer.prefix(4))
        let flag = buffer[4]
        let nonce = Array(buffer[5..<TabletWifiAuth.helloSize])
        buffer.removeFirst(TabletWifiAuth.helloSize)
        guard magic == TabletWifiAuth.magic, nonce.count == TabletAuth.keySize else {
            return reject(.brokenAnswer)
        }
        if flag == 0 {
            return reject(.noKeyOnTablet)
        }
        guard flag == 1 else {
            return reject(.brokenAnswer)
        }
        tabletNonce = nonce
        state = .waitingTabletProof
        let macProof = TabletWifiAuth.macProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        var feed = consumeTabletProof()
        feed.actions.insert(.sendProof(macNonce + macProof), at: 0)
        return feed
    }

    private mutating func consumeTabletProof() -> Feed {
        guard state == .waitingTabletProof else {
            return Feed(actions: [], leftover: [])
        }
        guard buffer.count >= TabletAuth.keySize else {
            return Feed(actions: [], leftover: [])
        }
        let proof = Array(buffer.prefix(TabletAuth.keySize))
        let leftover = Array(buffer.dropFirst(TabletAuth.keySize))
        buffer = []
        if TabletWifiAuth.tabletProofIsValid(
            proof, key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        {
            state = .trusted
            return Feed(actions: [.trusted], leftover: leftover)
        }
        state = .rejected
        return Feed(actions: [.rejected(.notYourTablet)], leftover: [])
    }

    private mutating func reject(_ reason: TabletWifiHandshakeReject) -> Feed {
        state = .rejected
        buffer = []
        return Feed(actions: [.rejected(reason)], leftover: [])
    }
}
