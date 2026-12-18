/// Parsing of adb command output.
public enum AdbOutput {
    /// `adb forward tcp:0 …` prints the chosen port last; when adb had to start its daemon first,
    /// it prints "* daemon not running; starting now…" lines before it.
    public static func forwardedPort(in output: String) -> UInt16? {
        output
            .split(whereSeparator: \.isNewline)
            .reversed()
            .lazy
            .compactMap { UInt16($0.trimmingCharacters(in: .whitespaces)) }
            .first
    }
}
