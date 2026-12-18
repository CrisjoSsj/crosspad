import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let controller = AppController(adb: try Adb.locate())
            self.controller = controller
            controller.start()
        } catch {
            Log.app.fault("Cannot start: \(String(describing: error), privacy: .public)")
            let alert = NSAlert()
            alert.messageText = "Crosspad no encontró adb"
            alert.informativeText = "Instala las herramientas de Android (platform-tools) y vuelve a abrir Crosspad."
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)

// Quit cleanly on kill/Ctrl+C so the Mac cursor is always given back.
let signalSources = [SIGTERM, SIGINT].map { signalNumber in
    signal(signalNumber, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
    source.setEventHandler { NSApp.terminate(nil) }
    source.resume()
    return source
}

withExtendedLifetime(signalSources) {
    app.run()
}
