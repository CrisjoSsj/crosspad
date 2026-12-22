import Foundation
import Testing
@testable import Crosspad
@testable import CrosspadCore

@Suite("Tablet helper Wi-Fi over loopback", .serialized, .timeLimit(.minutes(1)))
struct TabletWifiIntegrationTests {
    private let key = (0..<32).map { UInt8($0) }

    @Test("The right proof brings the helper greeting and the link stays up")
    func rightProof() throws {
        let world = try World(key: key, script: .serve)
        defer { world.stop() }
        let box = EventBox()
        try world.connect(box: box)
        #expect(box.events.contains(.availability(.accepting)))
        #expect(world.tablet.handshakeByteCount() == 64)
        world.connection.send(.hello)
        try waitUntil({ world.tablet.snapshot().contains(.command(.hello)) })
    }

    @Test("A wrong tablet proof is refused and nothing is trusted")
    func wrongProof() throws {
        let world = try World(key: key, script: .wrongProof)
        defer { world.stop() }
        let box = EventBox()
        #expect(throws: TabletWifiError.proofFailed) {
            try world.connect(box: box)
        }
        #expect(box.events.isEmpty)
    }

    @Test("A tablet with no key is refused with the cable reminder")
    func noKey() throws {
        let world = try World(key: key, script: .noKey)
        defer { world.stop() }
        #expect(throws: TabletWifiError.noKey) {
            try world.connect(box: EventBox())
        }
    }

    @Test("Three seconds of silence lose the link")
    func silence() throws {
        let world = try World(key: key, script: .silentAfterGreeting)
        defer { world.stop() }
        let box = EventBox()
        try world.connect(box: box)
        try waitUntil({ box.lost }, timeout: 5)
        #expect(box.lostCount == 1)
    }

    @Test("If the tablet disappears while it has the cursor, the Mac owns it again")
    func disappearWhileRemote() throws {
        let world = try World(key: key, script: .dropWhenCursorArrives)
        defer { world.stop() }
        let box = EventBox()
        try world.connect(box: box)
        var bridge = Bridge()
        _ = bridge.handle(.linksUp)
        _ = bridge.handle(.macPointerPushedEdge(y: 0.4))
        #expect(bridge.state == .remote(armed: false))
        world.connection.setTabletHasCursor(true)
        try waitUntil({ box.lost }, timeout: 4)
        let actions = bridge.handle(.linkLost)
        #expect(bridge.state == .offline)
        #expect(actions.contains(.releaseMacInPlace))
        #expect(box.lostCount == 1)
    }

    @Test("Stopping while the tablet has the cursor sends the release first")
    func stopWhileRemote() throws {
        let world = try World(key: key, script: .serve)
        defer { world.stop() }
        try world.connect(box: EventBox())
        world.connection.setTabletHasCursor(true)
        try waitUntil({ world.tablet.snapshot().contains(.tabletHasCursor(true)) })
        world.connection.stop()
        try waitUntil({ world.tablet.snapshot().contains(.tabletHasCursor(false)) })
        #expect(world.tablet.snapshot().contains(.keyboard(HIDKeyboard.releasedReport)))
    }
}

@Suite("Tablet helper Wi-Fi against a live server")
struct TabletWifiLiveServerTests {
    @Test(
        "Parking, a click, a scroll, a key, text and the release reach the helper",
        .enabled(if: LiveTablet.isConfigured)
    )
    func liveRoundTrip() throws {
        let live = try #require(LiveTablet.fromEnvironment())
        let connection = TabletWifiConnection(
            host: live.host, port: live.port, key: live.key, smoothness: .standard)
        let box = EventBox()
        try connection.start(
            onEvent: { box.record($0) },
            onLost: { _ in box.markLost() })
        defer { connection.stop() }
        connection.setSmoothness(.standard)
        connection.setTabletHasCursor(true)
        connection.parkPointer(at: .left)
        connection.sendMouse(dx: 0, dy: 0, wheel: 0, pan: 0, buttons: [.left])
        connection.sendMouse(dx: 0, dy: 0, wheel: 0, pan: 0, buttons: [])
        connection.sendTouchpad(HIDTouchpad.report(contacts: [], scanTime: 1))
        connection.sendKeyboard([0, 0, 0x04, 0, 0, 0, 0, 0])
        connection.sendKeyboard(HIDKeyboard.releasedReport)
        connection.sendText("a")
        connection.setTabletHasCursor(false)
        Thread.sleep(forTimeInterval: 0.4)
        #expect(!box.lost)
        #expect(box.events.contains(.availability(.accepting)))
    }
}

private struct LiveTablet {
    var host: String
    var port: UInt16
    var key: [UInt8]

    static var isConfigured: Bool { fromEnvironment() != nil }

    static func fromEnvironment() -> LiveTablet? {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["CROSSPAD_TABLET_WIFI_HOST"], !host.isEmpty,
              let portText = env["CROSSPAD_TABLET_WIFI_PORT"], let port = UInt16(portText),
              let keyText = env["CROSSPAD_TABLET_WIFI_KEY"], let key = hexKey(keyText)
        else { return nil }
        return LiveTablet(host: host, port: port, key: key)
    }

    private static func hexKey(_ text: String) -> [UInt8]? {
        let hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.count == 64 else { return nil }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes.count == 32 ? bytes : nil
    }
}

private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [HelperEvent] = []
    private var _lostCount = 0

    var events: [HelperEvent] { lock.withLock { _events } }
    var lost: Bool { lock.withLock { _lostCount > 0 } }
    var lostCount: Int { lock.withLock { _lostCount } }

    func record(_ event: HelperEvent) {
        lock.withLock { _events.append(event) }
    }

    func markLost() {
        lock.withLock { _lostCount += 1 }
    }
}

private struct World {
    var identity: TabletTestIdentity.Material
    var tablet: FakeTablet
    var connection: TabletWifiConnection

    init(key: [UInt8], script: FakeTablet.Script) throws {
        identity = try TabletTestIdentity.make()
        tablet = FakeTablet(
            identity: identity.identity, fingerprint: identity.fingerprint, key: key, script: script)
        try tablet.start()
        connection = TabletWifiConnection(
            host: "127.0.0.1", port: tablet.port, key: key, smoothness: .standard)
    }

    func connect(box: EventBox) throws {
        try connection.start(
            onEvent: { box.record($0) },
            onLost: { _ in box.markLost() })
    }

    func stop() {
        connection.stop()
        tablet.stop()
        TabletTestIdentity.destroy(identity)
    }
}

private func waitUntil(_ predicate: @escaping () -> Bool, timeout: TimeInterval = 4) throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if predicate() { return }
        Thread.sleep(forTimeInterval: 0.02)
    }
    throw WaitError.timeout
}

private enum WaitError: Error {
    case timeout
}
