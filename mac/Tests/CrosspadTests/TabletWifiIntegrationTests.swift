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

    @Test("Parking sends the full slam and the step back, without losing distance")
    func parkingKeepsDistance() throws {
        let world = try World(key: key, script: .serve)
        defer { world.stop() }
        try world.connect(box: EventBox())
        world.connection.parkPointer(at: .left)
        try waitUntil({
            mouseTotals(world.tablet.snapshot()).dx == -3994
        })
        let totals = mouseTotals(world.tablet.snapshot())
        #expect(totals.dx == -3994)
        #expect(totals.dy == 0)
        let motion = mouseDeltas(world.tablet.snapshot())
        #expect(motion.reduce(0) { $0 + $1.dx } == -3994)
        let slam = motion.prefix { $0.dx < 0 }.reduce(0) { $0 + $1.dx }
        let step = motion.drop { $0.dx < 0 }.reduce(0) { $0 + $1.dx }
        #expect(slam == -4000)
        #expect(step == 6)
    }

    @Test("A refused connection fails at once instead of waiting out the handshake")
    func refusedConnectionFailsFast() throws {
        let connection = TabletWifiConnection(
            host: "127.0.0.1", port: 1, key: key, smoothness: .standard)
        let started = Date()
        #expect(throws: TabletWifiError.noTablet) {
            try connection.start(onEvent: { _ in }, onLost: { _ in })
        }
        #expect(Date().timeIntervalSince(started) < 2)
        let stopping = Date()
        connection.stop()
        #expect(Date().timeIntervalSince(stopping) < 0.15)
    }

    @Test("Starting a connection that was already stopped fails at once")
    func startAfterStopFailsFast() throws {
        let connection = TabletWifiConnection(
            host: "127.0.0.1", port: 1, key: key, smoothness: .standard)
        connection.stop()
        let started = Date()
        #expect(throws: TabletWifiError.noTablet) {
            try connection.start(
                timeout: 1.5, onEvent: { _ in }, onLost: { _ in })
        }
        #expect(Date().timeIntervalSince(started) < 0.2)
    }

    @Test("A silent last host is given up in about a second and a half")
    func lastHostTrustLimit() throws {
        let world = try World(key: key, script: .silentHandshake)
        defer { world.stop() }
        let started = Date()
        #expect(throws: TabletWifiError.helperNotAnswering) {
            try world.connection.start(
                timeout: TabletWifiSearch.lastHostTrustSeconds,
                onEvent: { _ in }, onLost: { _ in })
        }
        #expect(Date().timeIntervalSince(started) < 2.2)
        world.connection.stop()
    }

    @Test("Stopping a connection that never became trusted does not wait out the release")
    func stopUntrustedIsImmediate() throws {
        let world = try World(key: key, script: .holdProof)
        defer {
            world.tablet.releaseProof()
            world.stop()
        }
        let box = EventBox()
        let started = Flag()
        let connection = world.connection
        Thread.detachNewThread {
            try? connection.start(onEvent: { box.record($0) }, onLost: { _ in box.markLost() })
            started.set()
        }
        try waitUntil({ world.tablet.handshakeByteCount() == 64 })
        let stopping = Date()
        world.connection.stop()
        #expect(Date().timeIntervalSince(stopping) < 0.15)
        try waitUntil({ started.value })
        #expect(!box.events.contains(.availability(.accepting)))
    }

    @Test("An attempt cancelled in the middle of the handshake never becomes trusted, and a new one stays up")
    func cancelDuringHandshake() throws {
        let world = try World(key: key, script: .holdProof)
        defer {
            world.tablet.releaseProof()
            world.stop()
        }
        let first = EventBox()
        let firstDone = Flag()
        let firstConnection = world.connection
        Thread.detachNewThread {
            try? firstConnection.start(onEvent: { first.record($0) }, onLost: { _ in first.markLost() })
            firstDone.set()
        }
        try waitUntil({ world.tablet.handshakeByteCount() == 64 })
        world.connection.stop()
        try waitUntil({ firstDone.value })
        #expect(!first.events.contains(.availability(.accepting)))

        let second = TabletWifiConnection(
            host: "127.0.0.1", port: world.tablet.port, key: key, smoothness: .standard)
        defer { second.stop() }
        let box = EventBox()
        try second.start(onEvent: { box.record($0) }, onLost: { _ in box.markLost() })
        #expect(box.events.contains(.availability(.accepting)))
        world.tablet.releaseProof()
        Thread.sleep(forTimeInterval: 0.4)
        #expect(!box.lost)
        #expect(world.tablet.provenCount() == 1)
        #expect(!first.events.contains(.availability(.accepting)))
    }

    @Test("A switched-off that follows the greeting is not overtaken by the stale greeting")
    func greetingKeepsOrder() throws {
        let world = try World(key: key, script: .switchedOffAfterGreeting)
        defer { world.stop() }
        let box = EventBox()
        try world.connect(box: box)
        try waitUntil({
            box.events.contains(.availability(.switchedOff))
        })
        let availability = box.events.compactMap { event -> TabletAvailability? in
            if case .availability(let value) = event { return value }
            return nil
        }
        #expect(availability.first == .accepting)
        #expect(availability.last == .switchedOff)
        if let accepting = availability.firstIndex(of: .accepting),
           let off = availability.firstIndex(of: .switchedOff) {
            #expect(accepting < off)
        }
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
        try waitUntil({
            box.events.contains(where: { if case .edge(.enter) = $0 { true } else { false } })
                && box.events.contains(where: { if case .edge(.exit) = $0 { true } else { false } })
        })
        let edges = box.events.compactMap { event -> TabletEdgeEvent? in
            if case .edge(let edge) = event { return edge }
            return nil
        }
        #expect(edges.contains(where: { if case .enter = $0 { true } else { false } }))
        #expect(edges.contains(where: { if case .exit = $0 { true } else { false } }))
        if let enter = edges.firstIndex(where: { if case .enter = $0 { true } else { false } }),
           let exit = edges.firstIndex(where: { if case .exit = $0 { true } else { false } }) {
            #expect(enter < exit)
        }
        connection.sendMouse(dx: 0, dy: 0, wheel: 0, pan: 0, buttons: [.left])
        connection.sendMouse(dx: 0, dy: 0, wheel: 0, pan: 0, buttons: [])
        var scroll = TwoFingerScroll(unitsPerPoint: 2)
        var micros: UInt64 = 0
        for report in scroll.handle(phase: .began, dx: 0, dy: 8, momentum: false, micros: micros) {
            connection.sendTouchpad(report)
        }
        for dy in [-6.0, -6.0, -6.0] {
            micros += 10_000
            for report in scroll.handle(phase: .changed, dx: 0, dy: dy, momentum: false, micros: micros) {
                connection.sendTouchpad(report)
            }
        }
        micros += 10_000
        for report in scroll.handle(phase: .ended, dx: 0, dy: 0, momentum: false, micros: micros) {
            connection.sendTouchpad(report)
        }
        connection.sendKeyboard([0, 0, 0x04, 0, 0, 0, 0, 0])
        connection.sendKeyboard(HIDKeyboard.releasedReport)
        connection.sendText("¿ñ")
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

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool { lock.withLock { _value } }
    func set() { lock.withLock { _value = true } }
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

private func mouseDeltas(_ messages: [TabletWifiMessage]) -> [(dx: Int, dy: Int)] {
    messages.compactMap { message in
        guard case .mouse(_, let report) = message, report.count == 5 else { return nil }
        return (Int(Int8(bitPattern: report[1])), Int(Int8(bitPattern: report[2])))
    }
}

private func mouseTotals(_ messages: [TabletWifiMessage]) -> (dx: Int, dy: Int) {
    mouseDeltas(messages).reduce((0, 0)) { ($0.0 + $1.dx, $0.1 + $1.dy) }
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
