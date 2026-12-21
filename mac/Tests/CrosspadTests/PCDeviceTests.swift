import CoreGraphics
import Foundation
import Testing
@testable import Crosspad
@testable import CrosspadCore

@Suite("The laptop as a shared device")
@MainActor
struct PCDeviceTests {
    private let world = DeviceWorld()

    @Test("When the laptop comes in, whatever had the cursor gives it back before it is placed")
    func enteringBringsTheCursorHomeFirst() {
        world.device.handle(action: .parkMacPointer(edge: .left, height: 32768))
        #expect(world.log.lines == ["bring home", "place left 0.50"])
    }

    @Test("When the laptop leaves, a tablet it was using through this Mac gives the cursor back")
    func leavingFreesTheTablet() {
        world.device.handle(action: .parkMacPointer(edge: .right, height: 0))
        world.log.lines = []
        world.device.handle(action: .releaseHeldInput)
        world.device.handle(action: .releaseMac(height: nil))
        #expect(world.log.lines == ["release input", "bring home"])
        #expect(!world.device.menuStatus.hasCursor)
    }

    @Test("Leaving this Mac does not take the tablet's input away")
    func leavingDoesNotStopForwarding() {
        world.device.handle(action: .parkMacPointer(edge: .right, height: 0))
        world.device.handle(action: .releaseMac(height: nil))
        #expect(!world.log.lines.contains("stop forwarding"))
        #expect(!world.log.lines.contains { $0.hasPrefix("gave back") })
    }

    @Test("This Mac's cursor comes back from the laptop at the height the laptop says")
    func cursorComesBack() {
        world.device.handle(action: .captureMac)
        #expect(world.device.menuStatus.hasCursor)
        world.log.lines = []
        world.device.handle(action: .releaseMac(height: 65535))
        #expect(world.log.lines == ["stop forwarding", "gave back 1.00"])
        #expect(!world.device.menuStatus.hasCursor)
    }

    @Test("If something else took the cursor first, the laptop does not count as having it")
    func refusedCapture() {
        world.host.grants = false
        world.device.handle(action: .captureMac)
        #expect(!world.device.menuStatus.hasCursor)
    }

    @Test("Without a link nothing stays away or pressed, even if the session never said so")
    func losingTheLinkAlwaysReleases() {
        world.device.noteLink(.connected)
        world.device.handle(action: .captureMac)
        world.log.lines = []
        world.device.noteLink(.lost)
        #expect(world.log.lines == ["release input", "stop forwarding", "gave back in place"])
        #expect(!world.device.menuStatus.hasCursor)
        world.device.noteLink(.looking)
        #expect(world.log.lines.count == 3)
    }

    @Test("Moves, buttons, scroll and keys from the laptop are applied here")
    func laptopInputIsApplied() {
        world.device.handle(action: .applyMove(dx: 5, dy: -3))
        world.device.handle(action: .applyButtons(1))
        world.device.handle(action: .applyScroll(vertical: -120, horizontal: 7))
        world.device.handle(action: .applyKeys([0x02, 0, 0x04, 0, 0, 0, 0, 0]))
        #expect(world.log.lines == ["move 5 -3", "buttons 1", "scroll -120 7", "keys 2 4"])
    }

    @Test("Copy on the Mac keyboard is Ctrl+C on the laptop")
    func shortcutsAreTranslated() {
        #expect(world.device.pressKey(0x06, modifiers: [.command]) == [[0x01, 0, 0x06, 0, 0, 0, 0, 0]])
    }

    @Test("The menu says who has the cursor, what is missing and when it is ready")
    func menuTexts() {
        world.preferences.pcName = "Laptop de la sala"
        #expect(world.device.menuStatus.waitingText == nil)
        world.device.noteLink(.looking)
        #expect(world.device.menuStatus.waitingText == "Buscando Laptop de la sala…")
        world.device.noteLink(.connected)
        #expect(world.device.menuStatus.waitingText == nil)
        #expect(world.device.menuStatus.readyEdge == "izquierdo")
        #expect(world.device.canTakeCursor(on: .left, at: 0.5))
        world.device.noteMain(.pc)
        #expect(world.device.menuStatus.readyEdge == nil)
        #expect(!world.device.canTakeCursor(on: .left, at: 0.5))
        world.device.noteLink(.attention("Vuelve a emparejarla"))
        #expect(world.device.menuStatus.problemText == "Vuelve a emparejarla")
        #expect(!world.device.canTakeCursor(on: .left, at: 0.5))
    }
}

@MainActor
private final class DeviceWorld {
    let log = CallLog()
    let host: FakeHost
    let preferences: Preferences
    let device: PCDevice

    init() {
        let name = "app.crosspad.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        preferences = Preferences(defaults: defaults)
        host = FakeHost(log: log)
        device = PCDevice(
            preferences: preferences, link: PCLink(store: PCMemoryStore(), browse: false),
            input: FakeMacInput(log: log))
        device.attach(host: host)
    }
}

@MainActor
private final class CallLog {
    var lines: [String] = []
}

@MainActor
private final class FakeHost: SharedDeviceHost {
    private let log: CallLog
    var grants = true
    let macHasCursor = true

    init(log: CallLog) { self.log = log }

    func deviceWantsCursor(_ device: any SharedDevice, on side: TabletSide, at height: Double) -> Bool { grants }
    func deviceGaveCursorBack(_ device: any SharedDevice, at height: Double?) {
        log.lines.append("gave back \(height.map { String(format: "%.2f", $0) } ?? "in place")")
    }
    func deviceDidChange(_ device: any SharedDevice) {}
    func deviceStatusChanged(_ device: any SharedDevice) {}
    func showStatus(_ text: String) {}
    func stopForwarding(_ device: any SharedDevice) { log.lines.append("stop forwarding") }
    func bringCursorHome() { log.lines.append("bring home") }
}

@MainActor
private final class FakeMacInput: MacInputApplying {
    private let log: CallLog
    var onPushedOut: ((Double) -> Void)?

    init(log: CallLog) { self.log = log }

    func placeCursor(edge: PCEdge, height: Double) {
        log.lines.append("place \(edge) \(String(format: "%.2f", height))")
    }
    func applyMove(dx: Int, dy: Int) { log.lines.append("move \(dx) \(dy)") }
    func applyButtons(_ buttons: MouseButtons) { log.lines.append("buttons \(buttons.rawValue)") }
    func applyScroll(vertical: Int, horizontal: Int) { log.lines.append("scroll \(vertical) \(horizontal)") }
    func applyKeys(_ report: [UInt8]) { log.lines.append("keys \(report[0]) \(report[2])") }
    func releaseAll() { log.lines.append("release input") }
}
