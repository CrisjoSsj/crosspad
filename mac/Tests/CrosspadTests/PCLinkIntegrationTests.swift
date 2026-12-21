import Foundation
import Testing
@testable import Crosspad
@testable import CrosspadCore

@Suite("PC link over loopback", .serialized, .timeLimit(.minutes(1)))
struct PCLinkIntegrationTests {
    @Test("Pairing with the right code stores the token and fingerprint")
    func pairingWithRightCode() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        world.link.pair(host: "127.0.0.1", port: world.pc.port, name: "estudio")
        try waitUntil({ world.box.code != nil })
        world.link.confirmCode()
        world.pc.confirmCode()
        try waitUntil({ world.store.load() != nil && world.box.connected })
        let peer = try #require(world.store.load())
        #expect(peer.fingerprint == world.identity.fingerprint)
        #expect(peer.token.count == 32)
        #expect(peer.name == "estudio")
    }

    @Test("A wrong commitment stores nothing")
    func wrongCommitment() throws {
        let world = try World(script: .wrongCommitment)
        defer { world.stop() }
        world.link.pair(host: "127.0.0.1", port: world.pc.port, name: "estudio")
        try waitUntil({ world.box.errors.contains(PCLinkCopy.pairingMismatch) || world.box.errors.contains(PCLinkCopy.pairingFailed) })
        #expect(world.store.load() == nil)
        #expect(world.box.code == nil)
    }

    @Test("A certificate that changed after pairing sends nothing of ours")
    func changedCertificateSendsNothing() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        try world.pairAndConnect()
        world.pc.stop()
        let other = try PCTestIdentity.make()
        defer { PCTestIdentity.destroy(other) }
        let impostor = FakePC(identity: other.identity, fingerprint: other.fingerprint, script: .recordOnly)
        try impostor.start()
        defer { impostor.stop() }
        world.link.connect(host: "127.0.0.1", port: impostor.port)
        try waitUntil({ world.box.errors.contains(PCLinkCopy.certificateChanged) })
        Thread.sleep(forTimeInterval: 0.2)
        #expect(impostor.receivedAppBytes == 0)
        #expect(impostor.received.isEmpty)
    }

    @Test("A wrong token never reaches WELCOME")
    func wrongToken() throws {
        let identity = try PCTestIdentity.make()
        defer { PCTestIdentity.destroy(identity) }
        let pc = FakePC(identity: identity.identity, fingerprint: identity.fingerprint, script: .rejectToken)
        pc.expectedToken = [UInt8](repeating: 0x44, count: 32)
        try pc.start()
        defer { pc.stop() }
        let store = PCMemoryStore(
            peer: PCStoredPeer(
                token: [UInt8](repeating: 0x55, count: 32),
                fingerprint: identity.fingerprint,
                name: "estudio"
            )
        )
        let box = Box()
        let link = PCLink(store: store, callbacks: box.callbacks, browse: false)
        defer { link.stop() }
        link.start()
        link.connect(host: "127.0.0.1", port: pc.port)
        try waitUntil({ box.errors.contains(PCLinkCopy.wrongToken) || box.states.contains(.lost) })
        #expect(!box.connected)
        #expect(!pc.received.contains(.welcome(version: 1, availability: 1)))
    }

    @Test("A reconnect settles who is the main one")
    func reconnectSettles() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        try world.pairAndConnect()
        world.link.stop()
        world.box.resetConnection()
        world.link.start()
        world.link.connect(host: "127.0.0.1", port: world.pc.port)
        try waitUntil({ world.box.connected && world.pc.received.contains(.main(change: 0, computer: .mac)) })
        #expect(world.pc.received.contains(.placement(.left)))
    }

    @Test("Three seconds of silence lose the link")
    func silenceLosesLink() throws {
        let world = try World(script: .silentAfterWelcome)
        defer { world.stop() }
        try world.pairAndConnect()
        let started = Date()
        try waitUntil({ world.box.states.contains(.lost) }, timeout: 5)
        #expect(Date().timeIntervalSince(started) >= 2.5)
    }

    @Test("A close in the middle of a frame loses the link without trapping")
    func closeMidFrame() throws {
        let world = try World(script: .closeMidFrame)
        defer { world.stop() }
        world.link.pair(host: "127.0.0.1", port: world.pc.port, name: "estudio")
        try waitUntil({ world.box.code != nil })
        world.link.confirmCode()
        world.pc.confirmCode()
        try waitUntil({ world.box.states.contains(.lost) || world.box.errors.contains(PCLinkCopy.lost) })
        #expect(world.store.load() != nil)
    }

    @Test("A failed pairing ends and does not try again")
    func failedPairingDoesNotRetry() throws {
        let world = try World(script: .wrongCommitment)
        defer { world.stop() }
        world.link.pair(host: "127.0.0.1", port: world.pc.port, name: "estudio")
        try waitUntil({
            world.box.errors.contains(PCLinkCopy.pairingMismatch) || world.box.errors.contains(PCLinkCopy.pairingFailed)
        })
        let hellos = world.pc.received.filter { if case .hello = $0 { true } else { false } }.count
        Thread.sleep(forTimeInterval: 2.2)
        let later = world.pc.received.filter { if case .hello = $0 { true } else { false } }.count
        #expect(later == hellos)
        #expect(world.store.load() == nil)
        #expect(world.box.code == nil)
        #expect(world.box.errors.filter { $0 == PCLinkCopy.pairingMismatch || $0 == PCLinkCopy.pairingFailed }.count == 1)
    }

    @Test("Two announced PCs do not replace a pairing code")
    func twoPCsDoNotReplaceTheCode() throws {
        let first = try PCTestIdentity.make()
        let second = try PCTestIdentity.make()
        defer { PCTestIdentity.destroy(first); PCTestIdentity.destroy(second) }
        let left = FakePC(identity: first.identity, fingerprint: first.fingerprint, script: .pairThenServe)
        let right = FakePC(identity: second.identity, fingerprint: second.fingerprint, script: .pairThenServe)
        try left.start()
        try right.start()
        defer { left.stop(); right.stop() }
        let box = Box()
        let link = PCLink(store: PCMemoryStore(), callbacks: box.callbacks, browse: false)
        defer { link.stop() }
        link.pair()
        link.noteFound(name: "estudio", id: "aaaaaaaaaaaaaaaa", host: "127.0.0.1", port: left.port)
        link.noteFound(name: "taller", id: "bbbbbbbbbbbbbbbb", host: "127.0.0.1", port: right.port)
        try waitUntil({ box.found.count == 2 })
        Thread.sleep(forTimeInterval: 0.3)
        #expect(left.received.isEmpty)
        #expect(right.received.isEmpty)
        link.choosePC(id: "aaaaaaaaaaaaaaaa")
        try waitUntil({ box.code != nil })
        let code = box.code
        link.noteFound(name: "estudio", id: "aaaaaaaaaaaaaaaa", host: "127.0.0.1", port: left.port)
        link.noteFound(name: "taller", id: "bbbbbbbbbbbbbbbb", host: "127.0.0.1", port: right.port)
        Thread.sleep(forTimeInterval: 0.4)
        #expect(box.code == code)
        #expect(right.received.isEmpty)
        #expect(left.received.filter { if case .hello = $0 { true } else { false } }.count == 1)
    }

    @Test("Taking permission away while the PC is main makes the Mac the main one")
    func revokePermissionWhileConnected() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        try world.pairAndConnect()
        world.link.allowPCControl(true)
        world.link.chooseMain(.pc)
        try waitUntil({ world.pc.received.contains(.main(change: 1, computer: .pc)) })
        world.link.allowPCControl(false)
        try waitUntil({ world.pc.received.contains { message in
            if case .main(let change, let computer) = message { return computer == .mac && change > 1 }
            return false
        } })
    }

    @Test("A retry left over from the last loss does not cut the new connection")
    func leftoverRetryLeavesTheLinkAlone() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        try world.pairAndConnect()
        world.pc.dropConnection()
        try waitUntil({ world.box.states.contains(.lost) })
        world.link.connect(host: "127.0.0.1", port: world.pc.port)
        try waitUntil({ world.box.connected })
        let before = world.box.states.count
        Thread.sleep(forTimeInterval: 2.5)
        #expect(world.box.connected)
        #expect(world.box.states.count == before)
    }

    @Test("Closing the link from this side gives the cursor back")
    func stoppingGivesTheCursorBack() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        try world.pairAndConnect()
        try waitUntil({
            world.link.handle(.macPointerPushedEdge(height: 100))
            return world.box.actions.contains(.captureMac)
        })
        world.link.stop()
        try waitUntil({ world.box.actions.contains(.releaseMac(height: nil)) })
    }

    @Test("The main computer can be chosen with the PC away, and the next connection tells it")
    func chooseMainWhileAway() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        try world.pairAndConnect()
        world.link.allowPCControl(true)
        world.link.stop()
        world.link.chooseMain(.pc)
        try waitUntil({ world.box.mains.last == .pc })
        #expect(world.store.load()?.main == PCMainChoice(change: 1, computer: .pc))
        world.link.start()
        world.link.connect(host: "127.0.0.1", port: world.pc.port)
        try waitUntil({ world.pc.received.contains(.main(change: 1, computer: .pc)) })
    }

    @Test("Choosing the PC with it away still needs permission to control this Mac")
    func chooseMainWhileAwayNeedsPermission() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        try world.pairAndConnect()
        world.link.stop()
        world.link.chooseMain(.pc)
        try waitUntil({ world.box.permissionAsked })
        #expect(world.store.load()?.main.computer == .mac)
    }

    @Test("If the saved laptop cannot be read, the person is told what to do")
    func unreadableStore() throws {
        let box = Box()
        let link = PCLink(store: PCMemoryStore(), callbacks: box.callbacks, browse: false)
        link.start()
        try waitUntil({ box.states.last == .attention(PCLinkCopy.keyUnreadable) })
        link.stop()
        try waitUntil({ box.states.last == .stopped })
    }

    @Test("A placement change while connected is sent at once")
    func placementChangesWhileConnected() throws {
        let world = try World(script: .pairThenServe)
        defer { world.stop() }
        try world.pairAndConnect()
        #expect(world.pc.received.contains(.placement(.left)))
        world.link.setMacEdge(.left)
        try waitUntil({ world.pc.received.contains(.placement(.right)) })
    }

    @Test("A frame that is too big closes the connection")
    func oversizedFrame() throws {
        let world = try World(script: .oversizedFrame)
        defer { world.stop() }
        world.link.pair(host: "127.0.0.1", port: world.pc.port, name: "estudio")
        try waitUntil({ world.box.code != nil })
        world.link.confirmCode()
        world.pc.confirmCode()
        try waitUntil({
            world.box.errors.contains(PCLinkCopy.badFrame) || world.box.states.contains(.lost)
        })
        #expect(world.store.load() != nil)
    }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var _states: [PCLinkState] = []
    private var _errors: [String] = []
    private var _code: String?
    private var _connected = false
    private var _found: [PCFound] = []
    private var _actions: [PCSessionAction] = []
    private var _mains: [PCComputer] = []
    private var _permissionAsked = false

    var callbacks: PCLinkCallbacks {
        PCLinkCallbacks(
            onState: { [weak self] state in self?.record(state) },
            onCode: { [weak self] code in self?.setCode(code) },
            onAction: { [weak self] action in self?.record(action) },
            onError: { [weak self] text in self?.record(error: text) },
            onFound: { [weak self] found in self?.record(found) },
            onPermissionNeeded: { [weak self] in self?.recordPermissionAsked() },
            onMain: { [weak self] computer in self?.record(computer) }
        )
    }

    var actions: [PCSessionAction] { lock.withLock { _actions } }
    var mains: [PCComputer] { lock.withLock { _mains } }
    var permissionAsked: Bool { lock.withLock { _permissionAsked } }

    var found: [PCFound] {
        lock.lock(); defer { lock.unlock() }
        return _found
    }

    var states: [PCLinkState] {
        lock.lock(); defer { lock.unlock() }
        return _states
    }

    var errors: [String] {
        lock.lock(); defer { lock.unlock() }
        return _errors
    }

    var code: String? {
        lock.lock(); defer { lock.unlock() }
        return _code
    }

    var connected: Bool {
        lock.lock(); defer { lock.unlock() }
        return _connected
    }

    func resetConnection() {
        lock.lock()
        _connected = false
        lock.unlock()
    }

    private func record(_ action: PCSessionAction) { lock.withLock { _actions.append(action) } }
    private func record(_ computer: PCComputer) { lock.withLock { _mains.append(computer) } }
    private func recordPermissionAsked() { lock.withLock { _permissionAsked = true } }

    private func record(_ state: PCLinkState) {
        lock.lock()
        _states.append(state)
        _connected = state == .connected
        lock.unlock()
    }

    private func record(error: String) {
        lock.lock()
        _errors.append(error)
        lock.unlock()
    }

    private func record(_ found: [PCFound]) {
        lock.lock()
        _found = found
        lock.unlock()
    }

    private func setCode(_ code: String) {
        lock.lock()
        _code = code
        lock.unlock()
    }
}

private struct World {
    var identity: PCTestIdentity.Material
    var pc: FakePC
    var store: PCMemoryStore
    var box: Box
    var link: PCLink

    init(script: FakePC.Script) throws {
        identity = try PCTestIdentity.make()
        pc = FakePC(identity: identity.identity, fingerprint: identity.fingerprint, script: script)
        try pc.start()
        store = PCMemoryStore()
        box = Box()
        link = PCLink(store: store, callbacks: box.callbacks, browse: false)
    }

    func pairAndConnect() throws {
        link.pair(host: "127.0.0.1", port: pc.port, name: "estudio")
        try waitUntil({ box.code != nil })
        link.confirmCode()
        pc.confirmCode()
        try waitUntil({ store.load() != nil && box.connected })
    }

    func stop() {
        link.stop()
        pc.stop()
        PCTestIdentity.destroy(identity)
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
