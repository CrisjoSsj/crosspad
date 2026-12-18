import Testing
@testable import CrosspadCore

@Suite("Bridge state machine")
struct BridgeTests {
    private func readyBridge() -> Bridge {
        var bridge = Bridge()
        _ = bridge.handle(.linksUp)
        return bridge
    }

    private func remoteArmedBridge() -> Bridge {
        var bridge = readyBridge()
        _ = bridge.handle(.macPointerPushedEdge(y: 0.4))
        _ = bridge.handle(.tabletEdge(.exit(y: 0.4)))
        return bridge
    }

    @Test("Starts offline and ignores the Mac edge until both links are up")
    func offlineIgnoresEdge() {
        var bridge = Bridge()
        #expect(bridge.state == .offline)
        #expect(bridge.handle(.macPointerPushedEdge(y: 0.5)).isEmpty)
        #expect(bridge.state == .offline)
    }

    @Test("Pushing the Mac edge captures the Mac and parks the tablet pointer at the same height")
    func entersRemote() {
        var bridge = readyBridge()
        #expect(bridge.handle(.macPointerPushedEdge(y: 0.25)) == [.captureMac, .parkTabletPointer(y: 0.25)])
        #expect(bridge.state == .remote(armed: false))
    }

    @Test("While parking, the pointer crossing the tablet strip does not send it back")
    func ignoresStripWhileParking() {
        var bridge = readyBridge()
        _ = bridge.handle(.macPointerPushedEdge(y: 0.25))
        #expect(bridge.handle(.tabletEdge(.enter(y: 0.25))).isEmpty)
        #expect(bridge.handle(.tabletEdge(.move(y: 0.25))).isEmpty)
        #expect(bridge.state == .remote(armed: false))
    }

    @Test("Leaving the strip arms the return")
    func exitArms() {
        var bridge = readyBridge()
        _ = bridge.handle(.macPointerPushedEdge(y: 0.25))
        #expect(bridge.handle(.tabletEdge(.exit(y: 0.25))).isEmpty)
        #expect(bridge.state == .remote(armed: true))
    }

    @Test("Touching the tablet strip when armed returns the cursor to the Mac at the same height")
    func returnsToMac() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.tabletEdge(.enter(y: 0.8))) == [.releaseMac(y: 0.8)])
        #expect(bridge.state == .local)
    }

    @Test("If the strip never confirms the parking, the Mac gets its cursor back")
    func armTimeoutReleases() {
        var bridge = readyBridge()
        _ = bridge.handle(.macPointerPushedEdge(y: 0.25))
        #expect(bridge.handle(.armTimeout) == [.releaseMacInPlace])
        #expect(bridge.state == .local)
    }

    @Test("A late arm timeout after the return was armed changes nothing")
    func armTimeoutAfterArmingIsIgnored() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.armTimeout).isEmpty)
        #expect(bridge.state == .remote(armed: true))
    }

    @Test("The emergency shortcut always gives the cursor back to the Mac")
    func emergencyRelease() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.emergencyRelease) == [.releaseMacInPlace])
        #expect(bridge.state == .local)
    }

    @Test("Losing a link while on the tablet releases the Mac and goes offline")
    func linkLostWhileRemote() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.linkLost) == [.releaseMacInPlace])
        #expect(bridge.state == .offline)
    }

    @Test("Losing a link while on the Mac only goes offline")
    func linkLostWhileLocal() {
        var bridge = readyBridge()
        #expect(bridge.handle(.linkLost).isEmpty)
        #expect(bridge.state == .offline)
    }

    @Test("Pushing the Mac edge again while on the tablet does nothing")
    func edgeWhileRemoteIgnored() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.macPointerPushedEdge(y: 0.1)).isEmpty)
        #expect(bridge.state == .remote(armed: true))
    }

    @Test("Strip events while on the Mac are ignored")
    func stripWhileLocalIgnored() {
        var bridge = readyBridge()
        #expect(bridge.handle(.tabletEdge(.enter(y: 0.5))).isEmpty)
        #expect(bridge.state == .local)
    }
}
