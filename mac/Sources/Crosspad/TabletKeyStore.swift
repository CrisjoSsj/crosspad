import CrosspadCore
import Foundation
import Security

/// The tablet identity key. Keychain only: never UserDefaults, never logs.
enum TabletKeyStore {
    private static let service = "app.crosspad.mac"
    private static let account = "tablet-auth-key"

    static func load() -> [UInt8]? {
        var query = identity()
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, data.count == TabletAuth.keySize else { return nil }
        return Array(data)
    }

    static func store(_ key: [UInt8]) {
        guard key.count == TabletAuth.keySize else { return }
        let identity = identity()
        var add = identity
        add[kSecValueData] = Data(key)
        switch SecItemAdd(add as CFDictionary, nil) {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            let updated = SecItemUpdate(identity as CFDictionary, [kSecValueData: Data(key)] as CFDictionary)
            if updated != errSecSuccess {
                Log.app.error("Could not replace the tablet identity key in the Keychain")
            }
        default:
            Log.app.error("Could not store the tablet identity key in the Keychain")
        }
    }

    /// The login keychain, which is not synced and lets only this app read the item without asking.
    /// The data-protection keychain needs an Apple developer entitlement, and Crosspad has none.
    private static func identity() -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    static func randomBytes() -> [UInt8] {
        // The system generator cannot fail, so there is no way to end up with a predictable key.
        (0..<TabletAuth.keySize).map { _ in UInt8.random(in: .min ... .max) }
    }
}
