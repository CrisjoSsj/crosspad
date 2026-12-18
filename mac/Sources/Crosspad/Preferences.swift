import Foundation
import CrosspadCore

/// The two choices from the menu, kept between launches.
@MainActor
struct Preferences {
    private static let speedKey = "pointerSpeed"
    private static let commandRoleKey = "commandRole"
    private static let wirelessAddressKey = "lastWirelessAddress"
    private static let smoothnessKey = "wifiSmoothness"

    private let defaults = UserDefaults.standard

    var pointerSpeed: PointerSpeed {
        get { defaults.string(forKey: Self.speedKey).flatMap(PointerSpeed.init(rawValue:)) ?? .standard }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.speedKey) }
    }

    var wifiSmoothness: WifiSmoothness {
        get { defaults.string(forKey: Self.smoothnessKey).flatMap(WifiSmoothness.init(rawValue:)) ?? .standard }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.smoothnessKey) }
    }

    /// The tablet's last Wi-Fi adb address (host:port), to reconnect without the cable.
    var lastWirelessAddress: String? {
        get { defaults.string(forKey: Self.wirelessAddressKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.wirelessAddressKey) }
    }

    var commandRole: CommandRole {
        get { defaults.string(forKey: Self.commandRoleKey).flatMap(CommandRole.init(rawValue:)) ?? .mac }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.commandRoleKey) }
    }
}
