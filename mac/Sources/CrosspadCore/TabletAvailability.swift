/// What the tablet reports about accepting the Mac's cursor.
public enum TabletAvailability: Equatable, Sendable {
    /// Switched off in Quick Settings.
    case switchedOff
    /// The helper is running and the return strip is there.
    case accepting
    /// Switched on, but the accessibility service is not running, so there is no return strip.
    case serviceMissing

    public var acceptsCursor: Bool { self == .accepting }

    /// Menu bar text while the link is up but the tablet cannot take the cursor.
    public var pauseStatus: String {
        switch self {
        case .switchedOff, .accepting:
            "Desactivado en la tablet: actívalo en sus ajustes rápidos"
        case .serviceMissing:
            "Activa Crosspad en Accesibilidad en la tablet"
        }
    }
}
