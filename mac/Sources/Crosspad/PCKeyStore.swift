import Foundation
import Security
import CrosspadCore

/// Token and fingerprint in the login keychain; name and main-computer choice in UserDefaults.
/// The data-protection keychain is not used: Crosspad has no Apple developer entitlement.
/// Used only from the link's queue, because macOS may ask the person before giving the secret.
public final class PCKeyStore: PCStoring, @unchecked Sendable {
    private static let keyLength = 32
    private static let nameKey = "pc.name"
    private static let changeKey = "pc.mainChange"
    private static let computerKey = "pc.mainComputer"
    /// One item for both, so there is at most one question.
    private static var identity: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "app.crosspad.pc",
            kSecAttrAccount: "peer",
        ]
    }

    private let defaults: UserDefaults
    /// Token followed by fingerprint, as it is in the keychain.
    private var secret: [UInt8]?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> PCStoredPeer? {
        if secret == nil { secret = read() }
        guard let secret else { return nil }
        return PCStoredPeer(
            token: Array(secret.prefix(Self.keyLength)),
            fingerprint: Array(secret.suffix(Self.keyLength)),
            name: defaults.string(forKey: Self.nameKey) ?? "Laptop",
            main: PCMainChoice.stored(
                change: defaults.integer(forKey: Self.changeKey),
                computer: defaults.integer(forKey: Self.computerKey)
            )
        )
    }

    /// The keychain is written only when the laptop changes, not each time the main computer does.
    public func save(_ peer: PCStoredPeer) throws {
        let new = peer.token + peer.fingerprint
        if new != secret {
            try write(new)
            secret = new
        }
        defaults.set(peer.name, forKey: Self.nameKey)
        defaults.set(Int(peer.main.change), forKey: Self.changeKey)
        defaults.set(Int(peer.main.computer.rawValue), forKey: Self.computerKey)
    }

    public func forget() throws {
        secret = nil
        for key in [Self.nameKey, Self.changeKey, Self.computerKey] {
            defaults.removeObject(forKey: key)
        }
        let status = SecItemDelete(Self.identity as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PCKeyStoreError(status: status)
        }
    }

    private func read() -> [UInt8]? {
        var query = Self.identity
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, data.count == 2 * Self.keyLength
        else { return nil }
        return Array(data)
    }

    private func write(_ bytes: [UInt8]) throws {
        var add = Self.identity
        add[kSecValueData] = Data(bytes)
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(Self.identity as CFDictionary, [kSecValueData: Data(bytes)] as CFDictionary)
        }
        guard status == errSecSuccess else { throw PCKeyStoreError(status: status) }
    }
}

public struct PCKeyStoreError: Error, Equatable {
    public var status: OSStatus
}
