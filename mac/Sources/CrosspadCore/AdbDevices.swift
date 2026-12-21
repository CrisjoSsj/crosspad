/// Reading `adb devices` output to choose which connection to the tablet to use.
public enum AdbDevices {
    /// Every attached entry, including unauthorized and offline ones.
    public static func list(from output: String) -> [AdbDevice] {
        output
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> AdbDevice? in
                let fields = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
                guard fields.count >= 2, fields[0] != "List" else { return nil }
                return AdbDevice(serial: String(fields[0]), state: String(fields[1]))
            }
    }

    /// Wireless serials are `host:port` or an mDNS TLS service name; cable serials are bare ids.
    public static func isWireless(_ serial: String) -> Bool {
        serial.contains(":") || serial.contains("._adb-tls-connect.")
    }
}
