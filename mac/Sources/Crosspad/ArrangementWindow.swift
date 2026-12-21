import AppKit
import CrosspadArrange
import CrosspadCore
import SwiftUI

/// Live data for Ordenar equipos. The window reads it; AppController writes it.
@MainActor
@Observable
final class ArrangementSession {
    var displays: [ArrangementDisplay] = []
    var devices: [ArrangementDevice] = []
    var arrangement: DeviceArrangement
    var onPlacementChange: ((String, DevicePlacement) -> Void)?
    var onDone: (() -> Void)?

    init(arrangement: DeviceArrangement) {
        self.arrangement = arrangement
    }

    func apply(_ moved: DeviceArrangement) {
        arrangement = moved
        if let stored = moved.devices.first(where: { $0.id == MacCrossing.tabletID }) {
            onPlacementChange?(stored.id, stored.placement)
        }
    }

    func finish() {
        onDone?()
    }
}

private struct ArrangementRoot: View {
    @Bindable var session: ArrangementSession

    var body: some View {
        ArrangementView(
            displays: session.displays, devices: session.devices, arrangement: session.arrangement,
            onChange: { session.apply($0) }, onDone: { session.finish() })
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// One reusable window. Opening it again brings the same window forward.
@MainActor
final class ArrangementWindowController: NSObject, NSWindowDelegate {
    let session: ArrangementSession
    private var window: NSWindow?

    init(session: ArrangementSession) {
        self.session = session
        super.init()
        session.onDone = { [weak self] in self?.window?.close() }
    }

    func show() {
        if window == nil {
            let host = NSHostingView(rootView: ArrangementRoot(session: session))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(
                contentRect: host.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Ordenar equipos"
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

/// The Mac's displays as the arrangement window draws them.
@MainActor
enum MacDisplaySnapshot {
    static let tabletSize = CGSize(width: 1000, height: 625)
    private static var cache: [ArrangementDisplay]?

    static func invalidate() {
        cache = nil
    }

    static func displays() -> [ArrangementDisplay] {
        if let cache { return cache }
        let loaded = load()
        cache = loaded
        return loaded
    }

    private static func load() -> [ArrangementDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = displayID(of: screen) else { return nil }
            return ArrangementDisplay(
                id: Int(id), name: screen.localizedName, frame: CGDisplayBounds(id),
                isMain: id == CGMainDisplayID(), wallpaper: wallpaper(for: screen))
        }
    }

    static func frames() -> [CGRect] {
        let frames = displays().map(\.frame)
        return frames.isEmpty ? [CGDisplayBounds(CGMainDisplayID())] : frames
    }

    static func mainDisplay() -> CGRect {
        CGDisplayBounds(CGMainDisplayID())
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// A scaled-down copy, so the canvas does not keep a full desktop picture in memory.
    private static func wallpaper(for screen: NSScreen) -> NSImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        let image = NSImage(contentsOf: url) ?? (try? Data(contentsOf: url)).flatMap(NSImage.init(data:))
        guard let image else { return nil }
        return thumbnail(image)
    }

    private static func thumbnail(_ image: NSImage, maxSide: CGFloat = 480) -> NSImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxSide, longest > 0 else { return image }
        let scale = maxSide / longest
        let target = NSSize(width: size.width * scale, height: size.height * scale)
        let scaled = NSImage(size: target)
        scaled.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: target), from: .zero, operation: .copy, fraction: 1)
        scaled.unlockFocus()
        return scaled
    }
}
