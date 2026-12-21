import Foundation
import Security
import CrosspadCore

/// Token and fingerprint in the login keychain; name and main-computer choice in UserDefaults.
/// The data-protection keychain is not used: Crosspad has no Apple developer entitlement.
public final class PCKeyStore: PCStoring, @unchecked Sendable {
    private static let service = "app.crosspad.pc"
    private static let tokenAccount = "token"
    private static let fingerprintAccount = "fingerprint"
    private static let nameKey = "pc.name"
    private static let changeKey = "pc.mainChange"
    private static let computerKey = "pc.mainComputer"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> PCStoredPeer? {
        guard let token = read(account: Self.tokenAccount), token.count == 32,
              let fingerprint = read(account: Self.fingerprintAccount), fingerprint.count == 32
        else { return nil }
        let name = defaults.string(forKey: Self.nameKey) ?? "PC"
        let change = UInt32(defaults.integer(forKey: Self.changeKey))
        let computer = PCComputer(rawValue: UInt8(defaults.integer(forKey: Self.computerKey))) ?? .mac
        return PCStoredPeer(
            token: token,
            fingerprint: fingerprint,
            name: name,
            main: PCMainChoice(change: change, computer: computer)
        )
    }

    public func save(_ peer: PCStoredPeer) throws {
        try write(peer.token, account: Self.tokenAccount)
        try write(peer.fingerprint, account: Self.fingerprintAccount)
        defaults.set(peer.name, forKey: Self.nameKey)
        defaults.set(Int(peer.main.change), forKey: Self.changeKey)
        defaults.set(Int(peer.main.computer.rawValue), forKey: Self.computerKey)
    }

    public func forget() throws {
        try delete(account: Self.tokenAccount)
        try delete(account: Self.fingerprintAccount)
        defaults.removeObject(forKey: Self.nameKey)
        defaults.removeObject(forKey: Self.changeKey)
        defaults.removeObject(forKey: Self.computerKey)
    }

    private func read(account: String) -> [UInt8]? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return Array(data)
    }

    private func write(_ bytes: [UInt8], account: String) throws {
        let identity: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: account,
        ]
        var add = identity
        add[kSecValueData] = Data(bytes)
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        switch SecItemAdd(add as CFDictionary, nil) {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            let status = SecItemUpdate(identity as CFDictionary, [kSecValueData: Data(bytes)] as CFDictionary)
            guard status == errSecSuccess else { throw PCKeyStoreError(status: status) }
        case let status:
            throw PCKeyStoreError(status: status)
        }
    }

    private func delete(account: String) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PCKeyStoreError(status: status)
        }
    }
}

public struct PCKeyStoreError: Error, Equatable {
    public var status: OSStatus
}
