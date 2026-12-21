import AppKit
import SwiftUI
import Testing
@testable import CrosspadArrange
@testable import CrosspadCore

@Suite("Pairing window renders")
@MainActor
struct PairingRenderTests {
    @Test("The real pairing view draws every step in light and dark")
    func rendersEveryStep() throws {
        let folder = URL(fileURLWithPath: "/tmp/crosspad-pairing-renders")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for appearance in ["light", "dark"] {
            let image = render(appearance: appearance)
            let url = folder.appendingPathComponent("pairing-\(appearance).png")
            try image.write(to: url)
            #expect(FileManager.default.fileExists(atPath: url.path))
            #expect((try Data(contentsOf: url)).count > 1000)
        }
    }
}

@MainActor
private func render(appearance: String) -> Data {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let grid = Grid(horizontalSpacing: 1, verticalSpacing: 1) {
        GridRow {
            view(.searching([]))
            view(.searching([
                .init(id: "aaaaaaaaaaaaaaaa", name: "Laptop de la sala"),
                .init(id: "bbbbbbbbbbbbbbbb", name: "PC del estudio"),
            ]))
        }
        GridRow {
            view(.code("944352", name: "Laptop de la sala"))
            view(.waitingForPeer("944352", name: "Laptop de la sala"))
        }
        GridRow {
            view(.done(name: "Laptop de la sala"))
            view(.failed("El código no coincidió. Vuelve a empezar y compara los dos números."))
        }
    }
    let host = NSHostingView(rootView: grid.background(Color(nsColor: .windowBackgroundColor)))
    host.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
    host.frame = CGRect(origin: .zero, size: host.fittingSize)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = host.appearance
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    return rep.representation(using: .png, properties: [:])!
}

@MainActor
private func view(_ step: PairingStep) -> some View {
    PairingView(step: step, onPick: { _ in }, onConfirm: {}, onRetry: {}, onClose: {})
}
