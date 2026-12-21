import CrosspadCore
import Foundation
import Security
import Synchronization

/// The tablet identity key. Keychain only: never UserDefaults, never logs.
enum TabletKeyStore {
    private static let service = "app.crosspad.mac"
    private static let account = "tablet-auth-key"

    private enum Reading {
        case notTried
        case key([UInt8])
        case refused
    }

    /// macOS may ask the person before giving the key to a new build of the app. One question per
    /// launch is enough, whatever the answer; the retries every few seconds must not repeat it.
    private static let reading = Mutex(Reading.notTried)

    /// Whether there is a key, without reading it: this never asks the person, so it does not wait.
    static var hasKey: Bool {
        SecItemCopyMatching(identity() as CFDictionary, nil) == errSecSuccess
    }

    /// May wait for the person to answer macOS. Never call it on the main thread: the mouse and
    /// the keyboard go through it, and they would stop meanwhile.
    static func load() -> [UInt8]? {
        dispatchPrecondition(condition: .notOnQueue(.main))
        return reading.withLock { reading in
            switch reading {
            case .key(let key): return key
            case .refused: return nil
            case .notTried: break
            }
            var item: CFTypeRef?
            let status = SecItemCopyMatching(dataQuery() as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = item as? Data, data.count == TabletAuth.keySize else {
                Log.app.error("Could not read the tablet identity key: \(status)")
                reading = .refused
                return nil
            }
            reading = .key(Array(data))
            return Array(data)
        }
    }

    private static func dataQuery() -> [CFString: Any] {
        var query = identity()
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        return query
    }

    static func store(_ key: [UInt8]) {
        guard key.count == TabletAuth.keySize else { return }
        reading.withLock { $0 = .key(key) }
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
