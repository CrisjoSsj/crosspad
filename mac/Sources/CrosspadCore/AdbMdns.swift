/// One row of `adb mdns services`.
public struct AdbMdnsService: Equatable, Sendable {
    public let name: String
    public let type: String
    public let address: String

    public init(name: String, type: String, address: String) {
        self.name = name
        self.type = type
        self.address = address
    }
}

/// Wireless debugging advertisements. Only TLS connect services of a tablet already used are trusted.
public enum AdbMdns {
    public static let tlsConnect = "_adb-tls-connect._tcp"
    /// Legacy `adb tcpip` listens here; that link is not encrypted.
    public static let legacyTcpipPort = "5555"

    public static func services(from output: String) -> [AdbMdnsService] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard fields.count >= 3, fields[1].hasPrefix("_adb") else { return nil }
            return AdbMdnsService(name: fields[0], type: fields[1], address: fields[2])
        }
    }

    /// Address to `adb connect`, or nil when nothing remembered matches a TLS advertisement.
    public static func reconnectAddress(
        services: [AdbMdnsService], rememberedSerial: String?, rememberedAddress: String?
    ) -> String? {
        let trusted = services.filter { service in
            service.type == tlsConnect && !service.address.hasSuffix(":\(legacyTcpipPort)")
        }
        let matches = trusted.filter { matchesRemembered($0, serial: rememberedSerial, address: rememberedAddress) }
        return matches.map(\.address).sorted().first
    }

    private static func matchesRemembered(
        _ service: AdbMdnsService, serial: String?, address: String?
    ) -> Bool {
        if let serial, serialMatches(service, serial) { return true }
        if let address, addressMatches(service, address) { return true }
        return false
    }

    private static func serialMatches(_ service: AdbMdnsService, _ serial: String) -> Bool {
        if serial == service.name || serial == "\(service.name).\(service.type)" { return true }
        if let hardware = hardwareSerial(in: service.name), serial == hardware { return true }
        if let hardware = hardwareSerial(in: serial), hardware == hardwareSerial(in: service.name) {
            return true
        }
        return false
    }

    /// The port changes whenever wireless debugging is toggled; the host of a remembered tablet may stay.
    private static func addressMatches(_ service: AdbMdnsService, _ address: String) -> Bool {
        if address == service.address { return true }
        guard let rememberedHost = address.split(separator: ":").first,
              let serviceHost = service.address.split(separator: ":").first
        else { return false }
        return rememberedHost == serviceHost
    }

    /// `adb-<serial>-<nonce>` is the wireless-debugging instance name.
    private static func hardwareSerial(in name: String) -> String? {
        let trimmed = name.split(separator: ".").first.map(String.init) ?? name
        guard trimmed.hasPrefix("adb-") else { return nil }
        let rest = trimmed.dropFirst(4)
        guard let dash = rest.lastIndex(of: "-") else { return String(rest) }
        return String(rest[..<dash])
    }
}
