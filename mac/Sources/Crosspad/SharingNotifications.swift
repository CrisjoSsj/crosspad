import CrosspadCore
import Foundation
import WidgetKit
import notify

/// Talks to the Control Center extension with Darwin notifications. The extension is sandboxed
/// and has no app group, so the app publishes sharing as 1 or 0 and listens for on and off.
@MainActor
final class SharingNotifications {
    var onSharingRequest: ((Bool) -> Void)?

    private var stateToken: Int32 = -1
    private var turnOnToken: Int32 = -1
    private var turnOffToken: Int32 = -1
    private var published: Bool?

    func start() {
        guard stateToken < 0 else { return }
        notify_register_check(SharingSignal.stateName, &stateToken)
        notify_register_dispatch(SharingSignal.turnOnName, &turnOnToken, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onSharingRequest?(true) }
        }
        notify_register_dispatch(SharingSignal.turnOffName, &turnOffToken, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onSharingRequest?(false) }
        }
    }

    /// Writes the current on/off value. Reloads Control Center only when that value changes.
    func publish(isOn: Bool) {
        guard stateToken >= 0 else { return }
        notify_set_state(stateToken, SharingSignal.encode(isOn: isOn))
        notify_post(SharingSignal.stateName)
        guard published != isOn else { return }
        published = isOn
        reloadControls()
    }

    /// Sharing is off whenever the app is not running, including a clean quit.
    func publishOff() {
        publish(isOn: false)
    }

    private func reloadControls() {
        if #available(macOS 26, *) {
            ControlCenter.shared.reloadControls(ofKind: SharingSignal.controlKind)
        }
    }
}
