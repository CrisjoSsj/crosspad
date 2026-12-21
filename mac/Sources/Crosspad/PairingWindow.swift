import AppKit
import CrosspadArrange
import CrosspadCore
import SwiftUI

/// Live step of the pairing window. The window reads it; the controller writes it.
@MainActor
@Observable
final class PairingSession {
    var step: PairingStep = .searching([])
    var onPick: ((PairingCandidate) -> Void)?
    var onConfirm: (() -> Void)?
    var onRetry: (() -> Void)?
    var onClose: (() -> Void)?
}

private struct PairingRoot: View {
    @Bindable var session: PairingSession

    var body: some View {
        PairingView(
            step: session.step,
            onPick: { session.onPick?($0) },
            onConfirm: { session.onConfirm?() },
            onRetry: { session.onRetry?() },
            onClose: { session.onClose?() })
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// One reusable pairing window. Closing it at any step cancels the attempt.
@MainActor
final class PairingWindowController: NSObject, NSWindowDelegate {
    let session: PairingSession
    private let link: PCLink
    private var flow = PairingFlow()
    private var window: NSWindow?
    private var closingOnPurpose = false
    var onArrange: (() -> Void)?
    var onPaired: ((String) -> Void)?

    init(link: PCLink) {
        session = PairingSession()
        self.link = link
        super.init()
        session.onPick = { [weak self] candidate in self?.pick(candidate) }
        session.onConfirm = { [weak self] in self?.confirm() }
        session.onRetry = { [weak self] in self?.retry() }
        session.onClose = { [weak self] in self?.personClosed() }
    }

    var isShowing: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            let host = NSHostingView(rootView: PairingRoot(session: session))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(
                contentRect: host.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Emparejar una laptop"
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.delegate = self
            window.center()
            self.window = window
        }
        begin()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func noteFound(_ found: [PCFound]) {
        session.step = flow.found(found.map { PairingCandidate(id: $0.id, name: $0.name) })
    }

    func noteCode(_ code: String) {
        session.step = flow.showCode(code)
    }

    func notePaired() {
        if case .done = session.step { return }
        session.step = flow.paired()
        onPaired?(flow.chosenName.isEmpty ? "Laptop" : flow.chosenName)
    }

    /// Link problems after pairing belong to the menu, not to this window.
    func noteFailed(_ reason: String) {
        guard isShowing else { return }
        if case .done = session.step { return }
        session.step = flow.fail(reason)
    }

    func windowWillClose(_ notification: Notification) {
        guard !closingOnPurpose else { return }
        if case .done = session.step { return }
        cancelAttempt()
    }

    private func begin() {
        session.step = flow.open()
        link.pair()
    }

    private func pick(_ candidate: PairingCandidate) {
        session.step = flow.pick(id: candidate.id)
        link.choosePC(id: candidate.id)
    }

    private func confirm() {
        session.step = flow.confirm()
        link.confirmCode()
    }

    private func retry() {
        session.step = flow.retry()
        link.pair()
    }

    private func personClosed() {
        if case .done = session.step {
            closeWindow()
            onArrange?()
            return
        }
        cancelAttempt()
        closeWindow()
    }

    private func cancelAttempt() {
        _ = flow.close()
        link.cancelPairing()
    }

    private func closeWindow() {
        closingOnPurpose = true
        window?.close()
        closingOnPurpose = false
    }
}
