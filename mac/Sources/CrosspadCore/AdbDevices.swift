/// Reading `adb devices` output to choose which connection to the tablet to use.
public enum AdbDevices {
    /// The usable device to talk to: a cable connection when present (lowest latency), else Wi-Fi.
    public static func pick(from output: String) -> String? {
        let ready = output
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> String? in
                let fields = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
                guard fields.count >= 2, fields[1] == "device" else { return nil }
                return String(fields[0])
            }
        return ready.first { !isWireless($0) } ?? ready.first
    }

    /// Wireless serials are `host:port` or an mDNS TLS service name; cable serials are bare ids.
    public static func isWireless(_ serial: String) -> Bool {
        serial.contains(":") || serial.contains("._adb-tls-connect.")
    }
}
