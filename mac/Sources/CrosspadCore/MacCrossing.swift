import CoreGraphics

/// Whether a free edge push should take the pointer to a device, and which one.
public enum MacCrossing {
    public static let tabletID = "tablet"
    public static let pcID = "pc"

    /// Nil when a mouse button is held, or when no device sits on that side.
    public static func deviceID(
        arrangement: DeviceArrangement, crossing: MacEdgeCrossing, buttonHeld: Bool
    ) -> String? {
        guard !buttonHeld else { return nil }
        let height = crossing.display.minY + crossing.y * crossing.display.height
        return arrangement.device(on: crossing.side, of: crossing.display, atHeight: height)
    }
}

/// Texts and the fallback name shown for the tablet in Ordenar equipos.
public enum TabletArrangementStatus {
    public static func text(
        sharingOn: Bool, pause: TabletAvailability?, connected: Bool, wireless: Bool,
        missing: String = "Sin conexión"
    ) -> String {
        if !sharingOn { return "Crosspad está desactivado" }
        if pause == .serviceMissing { return "Falta activar Accesibilidad en la tablet" }
        if pause == .switchedOff { return "Desactivada en la tablet" }
        if !connected { return missing }
        return wireless ? "Conectada por Wi‑Fi" : "Conectada por cable"
    }

    public static func name(_ remembered: String?) -> String {
        let trimmed = remembered?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Tablet" : trimmed
    }
}
