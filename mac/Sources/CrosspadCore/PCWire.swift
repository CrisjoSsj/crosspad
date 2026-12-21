import CoreGraphics

/// Conversions between Mac input and version-1 frames. Heights are fractions of the screen.
public enum PCWire {
    public static func height(_ fraction: Double) -> UInt16 {
        let clamped = min(1, max(0, fraction))
        return UInt16((clamped * 65535).rounded())
    }

    public static func fraction(_ height: UInt16) -> Double {
        Double(height) / 65535
    }

    public static func buttons(_ buttons: MouseButtons) -> UInt8 {
        buttons.rawValue
    }

    /// KEYS carries the whole 8-byte report. The second byte is reserved and stays 0.
    public static func keys(_ report: [UInt8]) -> [UInt8] {
        var eight = Array(report.prefix(8))
        if eight.count < 8 {
            eight += Array(repeating: 0, count: 8 - eight.count)
        }
        eight[1] = 0
        return eight
    }
}

/// Trackpad pixels become 1/120 of a wheel notch. The leftover stays for the next event.
public struct PCScroll: Sendable {
    public struct Delta: Equatable, Sendable {
        public var vertical: Int16
        public var horizontal: Int16
    }

    /// Same point size the tablet uses for one notch, so a swipe feels familiar.
    public static let pointsPerNotch = 24.0
    public static let unitsPerNotch = 120.0

    public var remainder = (vertical: 0.0, horizontal: 0.0)

    public init() {}

    /// Windows applies the value as given, so Mac momentum is kept.
    public mutating func add(verticalPixels: Double, horizontalPixels: Double, momentum: Bool) -> Delta {
        _ = momentum
        let scale = Self.unitsPerNotch / Self.pointsPerNotch
        remainder.vertical += verticalPixels * scale
        remainder.horizontal += horizontalPixels * scale
        let vertical = Int(remainder.vertical.rounded(.towardZero))
        let horizontal = Int(remainder.horizontal.rounded(.towardZero))
        remainder.vertical -= Double(vertical)
        remainder.horizontal -= Double(horizontal)
        return Delta(vertical: Int16(clamping: vertical), horizontal: Int16(clamping: horizontal))
    }

    public static func notches(vertical: Int, horizontal: Int) -> (vertical: Int, horizontal: Int) {
        (vertical * Int(unitsPerNotch), horizontal * Int(unitsPerNotch))
    }

    public static func pixels(forWheelLines lines: Int) -> Double {
        Double(lines) * pointsPerNotch
    }

    /// Continuous events already arrive as pixels. Sending the wheel ticks as well would double the PC scroll.
    public static func sendsWheelTicks(continuous: Bool) -> Bool {
        !continuous
    }

    /// macOS already applied natural scrolling. Protocol positive is up and right; CGEvent horizontal is positive to the left.
    public static func fromMac(vertical: Double, horizontal: Double) -> (vertical: Double, horizontal: Double) {
        (vertical, -horizontal)
    }
}

/// Turns Mac keyboard reports into KEYS frames. After the merge, replace `passthrough` with WindowsKeyboard.
public enum PCKeyboard {
    public static func passthrough(_ reports: [[UInt8]]) -> [[UInt8]] {
        reports.map(PCWire.keys)
    }

    public static func frames(from reports: [[UInt8]]) -> [[UInt8]] {
        passthrough(reports)
    }
}

/// The PC sits beside the Mac. The first time, it takes the side the tablet does not use.
public enum PCPlacement {
    public static func firstSide(tabletSide: TabletSide) -> TabletSide {
        tabletSide.returnEdge
    }
}

/// Width of the Mac desktop plus anything drawn beyond it, in MOVE units.
public enum PCDesktop {
    public static func width(displays: [CGRect], devices: [CGRect]) -> Int {
        let all = displays + devices
        guard let first = all.first else { return 0 }
        let union = all.dropFirst().reduce(first) { $0.union($1) }
        return Int(union.width.rounded())
    }
}

/// No paired PC means no row and no link.
public enum PCPresence {
    public static func showsRow(paired: Bool) -> Bool { paired }
    public static func runsLink(paired: Bool, pairing: Bool) -> Bool { paired || pairing }
}

public enum PCLinkLimits {
    /// Long enough to walk to the laptop and open Crosspad there.
    public static let searchSeconds = 120.0
}

public enum PCPermissionCopy {
    public static func question(name: String) -> String {
        "¿Permitir que \(name) controle esta Mac?"
    }

    public static let deny = "No permitir"
    public static let allow = "Permitir"
}

public enum PCPermissionAsk {
    public static func shouldAsk(reason: PCMainRefuseReason, alreadyAllowed: Bool) -> Bool {
        reason == .needsPermission && !alreadyAllowed
    }
}

public enum PCArrangementStatus {
    public static func name(_ remembered: String) -> String {
        let trimmed = remembered.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Laptop" : trimmed
    }

    public static func text(connected: Bool, main: PCComputer) -> String {
        if !connected { return "Sin conexión" }
        if main == .pc { return "Es el equipo principal" }
        return "Conectada"
    }
}
