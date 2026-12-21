/// Bonjour is only a hint for the address. Trust still comes from the pin and the token.
public struct PCDiscoveryHint: Equatable, Sendable {
    public var version: Int
    public var id: String

    public init(version: Int, id: String) {
        self.version = version
        self.id = id
    }

    public static func parse(txt: [String: String]) -> PCDiscoveryHint? {
        guard txt["v"] == "1", let id = txt["id"], id.count == 16 else { return nil }
        return PCDiscoveryHint(version: 1, id: id.lowercased())
    }

    public static func id(from fingerprint: [UInt8]) -> String {
        fingerprint.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public func matches(fingerprint: [UInt8]) -> Bool {
        id == Self.id(from: fingerprint)
    }

    public static func shouldBrowse(pairing: Bool, paired: Bool, connected: Bool) -> Bool {
        if connected { return false }
        return pairing || paired
    }
}
