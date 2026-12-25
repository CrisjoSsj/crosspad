import AppKit
import CrosspadArrange
import CrosspadCore

/// Everything about the laptop that is not sharing input: its link, pairing window, menu lines
/// and the question before it may control this Mac.
@MainActor
final class PCController {
    let device: PCDevice
    let menu = PCMenu()
    /// The laptop was paired or forgotten, so its row appears or goes away.
    var onPresenceChange: (() -> Void)?
    var onArrange: (() -> Void)? {
        get { pairing.onArrange }
        set { pairing.onArrange = newValue }
    }

    private let preferences: Preferences
    private let pairing: PairingWindowController
    private let link: PCLink
    private var isAsking = false

    init(preferences: Preferences, input: any MacInputApplying) {
        self.preferences = preferences
        let bridge = LinkBridge()
        link = PCLink(callbacks: bridge.callbacks)
        device = PCDevice(preferences: preferences, link: link, input: input)
        pairing = PairingWindowController(link: link)
        bridge.controller = self
        pairing.onPaired = { [weak self] name in self?.paired(name: name) }
        menu.onPair = { [weak self] in self?.pairing.show() }
        menu.onAllow = { [weak self] allowed in
            self?.device.allowControl(allowed)
            self?.refreshMenu()
        }
        menu.onForget = { [weak self] in self?.forget() }
        menu.onChooseMain = { [weak self] computer in self?.link.chooseMain(computer) }
        refreshMenu()
    }

    func refreshMenu() {
        menu.refresh(
            paired: device.isPaired, name: device.name, status: device.menuDetail,
            allowsControl: preferences.pcAllowsControl, main: device.mainComputer,
            connected: device.isConnected)
    }

    private func paired(name: String) {
        device.notePaired(name: name)
        if !preferences.isEnabled {
            device.setSharingEnabled(false)
        }
        refreshMenu()
        onPresenceChange?()
    }

    private func forget() {
        device.forget()
        refreshMenu()
        onPresenceChange?()
    }

    private func linkChanged(_ state: PCLinkState) {
        if state == .connected {
            pairing.notePaired()
        } else if case .attention(let text) = state {
            pairing.noteFailed(text)
        }
        device.noteLink(state)
        refreshMenu()
    }

    private func mainChanged(_ computer: PCComputer) {
        device.noteMain(computer)
        refreshMenu()
    }

    /// Asked from the run loop and not from a main-queue block: a modal alert inside a block stops
    /// that queue, and with it the heartbeats that bring the cursor back.
    private func askPermission() {
        guard !isAsking, !preferences.pcAllowsControl else { return }
        isAsking = true
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated { self?.showQuestion() }
        }
    }

    private func showQuestion() {
        let alert = NSAlert()
        alert.messageText = PCPermissionCopy.question(name: device.name)
        alert.informativeText = PCPermissionCopy.detail
        alert.addButton(withTitle: PCPermissionCopy.deny)
        alert.addButton(withTitle: PCPermissionCopy.allow)
        NSApp.activate()
        let allowed = alert.runModal() == .alertSecondButtonReturn
        isAsking = false
        guard allowed else { return }
        device.allowControl(true)
        link.chooseMain(.pc)
        refreshMenu()
    }

    /// Brings the link's callbacks to the main actor, in order.
    private final class LinkBridge: @unchecked Sendable {
        weak var controller: PCController?

        var callbacks: PCLinkCallbacks {
            PCLinkCallbacks(
                onState: { [self] state in onMain { $0.linkChanged(state) } },
                onCode: { [self] code in onMain { $0.pairing.noteCode(code) } },
                onAction: { [self] action in onMain { $0.device.handle(action: action) } },
                onError: { [self] text in onMain { $0.pairing.noteFailed(text) } },
                onFound: { [self] found in onMain { $0.pairing.noteFound(found) } },
                onPermissionNeeded: { [self] in onMain { $0.askPermission() } },
                onMain: { [self] computer in onMain { $0.mainChanged(computer) } },
                onTypesText: { [self] typesText in onMain { $0.device.noteTypesText(typesText) } })
        }

        private func onMain(_ body: @escaping @MainActor @Sendable (PCController) -> Void) {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let controller = self?.controller else { return }
                    body(controller)
                }
            }
        }
    }
}
