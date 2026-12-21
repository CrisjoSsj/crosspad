import AppIntents
import AppKit
import SwiftUI
import WidgetKit
import notify

@main
struct CrosspadControls: WidgetBundle {
    var body: some Widget { SharingControl() }
}

struct SharingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: SharingSignal.controlKind, provider: SharingValue()) { isOn in
            ControlWidgetToggle("Crosspad", isOn: isOn, action: SetSharingIntent()) { on in
                Label(on ? "Activado" : "Desactivado", image: "crosspad")
            }
        }
        .displayName("Crosspad")
        .description("Comparte el mouse y el teclado de la Mac con tus otros equipos.")
    }
}

struct SharingValue: ControlValueProvider {
    let previewValue = false

    func currentValue() async throws -> Bool {
        SharingBridge.isOn
    }
}

struct SetSharingIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Compartir mouse y teclado"
    static let isDiscoverable = false
    @Parameter(title: "Activado") var value: Bool

    func perform() async throws -> some IntentResult {
        try await SharingBridge.setSharing(value)
        return .result()
    }
}

/// Reads and writes sharing through Darwin notifications, and opens the Mac app when it is not running.
enum SharingBridge {
    private static let appIdentifier = "app.crosspad.mac"
    private static let poll: Duration = .milliseconds(50)

    static var isOn: Bool {
        appIsRunning && SharingSignal.isOn(state: publishedState)
    }

    static func setSharing(_ enabled: Bool) async throws {
        if !enabled && !appIsRunning { return }
        if isOn == enabled { return }

        let opened = enabled && !appIsRunning
        if opened {
            try await openApp()
        }
        let timeout: Duration = opened ? .seconds(5) : .seconds(2)
        let deadline = ContinuousClock.now + timeout
        notify_post(enabled ? SharingSignal.turnOnName : SharingSignal.turnOffName)

        while ContinuousClock.now < deadline {
            if matches(enabled) { return }
            // Darwin posts are not queued: keep asking until the app is listening.
            notify_post(enabled ? SharingSignal.turnOnName : SharingSignal.turnOffName)
            try await Task.sleep(for: poll)
        }
        if matches(enabled) { return }
        throw SharingControlError.notConfirmed
    }

    private static func matches(_ enabled: Bool) -> Bool {
        if !enabled && !appIsRunning { return true }
        return appIsRunning && SharingSignal.isOn(state: publishedState) == enabled
    }

    private static var appIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: appIdentifier).isEmpty
    }

    private static var publishedState: UInt64 {
        var token: Int32 = 0
        guard notify_register_check(SharingSignal.stateName, &token) == NOTIFY_STATUS_OK else { return 0 }
        defer { notify_cancel(token) }
        var state: UInt64 = 0
        notify_get_state(token, &state)
        return state
    }

    private static func openApp() async throws {
        let app = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

enum SharingControlError: Error {
    case notConfirmed
}
