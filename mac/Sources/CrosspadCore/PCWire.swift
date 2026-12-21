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
}

/// Mac scrolling becomes 1/120 of a wheel notch. The leftover stays for the next event.
/// Mac momentum is kept, because Windows applies the value as given and adds none of its own.
public struct PCScroll: Sendable {
    public struct Delta: Equatable, Sendable {
        public var vertical: Int16
        public var horizontal: Int16
    }

    /// Same point size the tablet uses for one notch, so a swipe feels familiar.
    private static let pointsPerNotch = 24.0
    private static let unitsPerNotch = 120.0

    private var remainder = (vertical: 0.0, horizontal: 0.0)

    public init() {}

    /// Takes the signs of a CGEvent: natural scrolling is already applied, and leftward is positive.
    /// The protocol is positive up and to the right.
    public mutating func add(macVertical: Double, macHorizontal: Double) -> Delta {
        let scale = Self.unitsPerNotch / Self.pointsPerNotch
        remainder.vertical += macVertical * scale
        remainder.horizontal -= macHorizontal * scale
        let vertical = remainder.vertical.rounded(.towardZero)
        let horizontal = remainder.horizontal.rounded(.towardZero)
        remainder.vertical -= vertical
        remainder.horizontal -= horizontal
        return Delta(vertical: Int16(clamping: Int(vertical)), horizontal: Int16(clamping: Int(horizontal)))
    }

    public static func pixels(forWheelLines lines: Int) -> Double {
        Double(lines) * pointsPerNotch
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

public enum PCLinkLimits {
    /// Long enough to walk to the laptop and open Crosspad there.
    public static let searchSeconds = 120.0
}

public enum PCPermissionCopy {
    public static func question(name: String) -> String {
        "¿Permitir que \(name) controle esta Mac?"
    }

    public static let detail =
        "Podrá mover el cursor, hacer clic y escribir aquí. Puedes quitarle el permiso desde el menú de Crosspad."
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

    public static func text(sharingOn: Bool, connected: Bool, main: PCComputer) -> String {
        if !sharingOn { return "Crosspad está desactivado" }
        if !connected { return "Sin conexión" }
        if main == .pc { return "Es el equipo principal" }
        return "Conectada"
    }
}
