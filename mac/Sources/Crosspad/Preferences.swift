import CoreGraphics
import Foundation
import CrosspadCore

/// The choices from the menu, kept between launches.
@MainActor
struct Preferences {
    private static let speedKey = "pointerSpeed"
    private static let commandRoleKey = "commandRole"
    private static let wirelessAddressKey = "lastWirelessAddress"
    private static let smoothnessKey = "wifiSmoothness"
    private static let enabledKey = "isEnabled"
    private static let tabletPlacementKey = "tabletPlacement"
    private static let tabletNameKey = "tabletName"
    private static let linkModeKey = "tabletLinkMode"
    private static let wirelessSerialKey = "lastWirelessSerial"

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

    /// Last wireless adb serial, including an mDNS TLS name whose port later changes.
    var lastWirelessSerial: String? {
        get { defaults.string(forKey: Self.wirelessSerialKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.wirelessSerialKey) }
    }

    /// Cable, Wi-Fi, or automatic. Missing key means the person has never chosen.
    var linkMode: TabletLinkMode {
        get { defaults.string(forKey: Self.linkModeKey).flatMap(TabletLinkMode.init(rawValue:)) ?? .automatic }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.linkModeKey) }
    }

    var commandRole: CommandRole {
        get { defaults.string(forKey: Self.commandRoleKey).flatMap(CommandRole.init(rawValue:)) ?? .mac }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.commandRoleKey) }
    }

    /// Sharing starts on; a missing key means the person has never turned it off.
    var isEnabled: Bool {
        get {
            if defaults.object(forKey: Self.enabledKey) == nil { return true }
            return defaults.bool(forKey: Self.enabledKey)
        }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    /// Side and height of the tablet. Missing key means the person has never arranged it.
    var tabletPlacement: DevicePlacement {
        get {
            if let data = defaults.data(forKey: Self.tabletPlacementKey),
               let placement = try? JSONDecoder().decode(DevicePlacement.self, from: data) {
                return placement
            }
            return DevicePlacement.standard(on: CGDisplayBounds(CGMainDisplayID()))
        }
        nonmutating set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.tabletPlacementKey)
        }
    }

    /// Last name read from the tablet, kept so the window still has it when the link is down.
    var tabletName: String? {
        get { defaults.string(forKey: Self.tabletNameKey) }
        nonmutating set {
            if let newValue, !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                defaults.set(newValue, forKey: Self.tabletNameKey)
            }
        }
    }
}
