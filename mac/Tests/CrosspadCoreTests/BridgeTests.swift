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

    private func pausedBridge() -> Bridge {
        var bridge = readyBridge()
        _ = bridge.handle(.tabletAvailability(.switchedOff))
        return bridge
    }

    @Test("Starts offline and ignores the Mac edge until both links are up")
    func offlineIgnoresEdge() {
        var bridge = Bridge()
        #expect(bridge.state == .offline)
        #expect(bridge.handle(.macPointerPushedEdge(y: 0.5)).isEmpty)
        #expect(bridge.state == .offline)
    }

    @Test("Starts off when sharing was saved as off")
    func startsOffWhenDisabled() {
        let bridge = Bridge(enabled: false)
        #expect(bridge.state == .off)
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

    @Test("Turning sharing off from offline stops the link")
    func turnedOffFromOffline() {
        var bridge = Bridge()
        #expect(bridge.handle(.turnedOff) == [.stopLink])
        #expect(bridge.state == .off)
    }

    @Test("Turning sharing off from local stops the link")
    func turnedOffFromLocal() {
        var bridge = readyBridge()
        #expect(bridge.handle(.turnedOff) == [.stopLink])
        #expect(bridge.state == .off)
    }

    @Test("Turning sharing off while parking releases the Mac in place, then stops the link")
    func turnedOffFromRemoteUnarmed() {
        var bridge = readyBridge()
        _ = bridge.handle(.macPointerPushedEdge(y: 0.25))
        #expect(bridge.handle(.turnedOff) == [.releaseMacInPlace, .stopLink])
        #expect(bridge.state == .off)
    }

    @Test("Turning sharing off while on the tablet releases the Mac in place, then stops the link")
    func turnedOffFromRemoteArmed() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.turnedOff) == [.releaseMacInPlace, .stopLink])
        #expect(bridge.state == .off)
    }

    @Test("Turning sharing off from paused stops the link")
    func turnedOffFromPaused() {
        var bridge = pausedBridge()
        #expect(bridge.handle(.turnedOff) == [.stopLink])
        #expect(bridge.state == .off)
    }

    @Test("Turning sharing off when already off does nothing")
    func turnedOffFromOffIsIgnored() {
        var bridge = Bridge(enabled: false)
        #expect(bridge.handle(.turnedOff).isEmpty)
        #expect(bridge.state == .off)
    }

    @Test("Turning sharing on from off goes offline and starts the link")
    func turnedOnFromOff() {
        var bridge = Bridge(enabled: false)
        #expect(bridge.handle(.turnedOn) == [.startLink])
        #expect(bridge.state == .offline)
    }

    @Test("Turning sharing on while already on does nothing")
    func turnedOnWhenAlreadyOnIsIgnored() {
        var bridge = readyBridge()
        #expect(bridge.handle(.turnedOn).isEmpty)
        #expect(bridge.state == .local)
    }

    @Test("While off, links, edges and availability are ignored")
    func offIgnoresEverythingElse() {
        var bridge = Bridge(enabled: false)
        #expect(bridge.handle(.linksUp).isEmpty)
        #expect(bridge.handle(.linkLost).isEmpty)
        #expect(bridge.handle(.macPointerPushedEdge(y: 0.5)).isEmpty)
        #expect(bridge.handle(.tabletEdge(.enter(y: 0.5))).isEmpty)
        #expect(bridge.handle(.tabletAvailability(.switchedOff)).isEmpty)
        #expect(bridge.handle(.armTimeout).isEmpty)
        #expect(bridge.handle(.emergencyRelease).isEmpty)
        #expect(bridge.state == .off)
    }

    @Test("The tablet switching off while the Mac has the cursor pauses sharing")
    func localToPaused() {
        var bridge = readyBridge()
        #expect(bridge.handle(.tabletAvailability(.switchedOff)).isEmpty)
        #expect(bridge.state == .paused)
    }

    @Test("The tablet switching off while parking gives the Mac its cursor back and pauses")
    func remoteUnarmedToPaused() {
        var bridge = readyBridge()
        _ = bridge.handle(.macPointerPushedEdge(y: 0.25))
        #expect(bridge.handle(.tabletAvailability(.switchedOff)) == [.releaseMacInPlace])
        #expect(bridge.state == .paused)
    }

    @Test("The tablet switching off while it has the cursor gives the Mac its cursor back and pauses")
    func remoteArmedToPaused() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.tabletAvailability(.switchedOff)) == [.releaseMacInPlace])
        #expect(bridge.state == .paused)
    }

    @Test("The tablet switching back on leaves pause and the Mac has the cursor")
    func pausedToLocal() {
        var bridge = pausedBridge()
        #expect(bridge.handle(.tabletAvailability(.accepting)).isEmpty)
        #expect(bridge.state == .local)
    }

    @Test("Losing a link while paused goes offline")
    func pausedLinkLost() {
        var bridge = pausedBridge()
        #expect(bridge.handle(.linkLost).isEmpty)
        #expect(bridge.state == .offline)
    }

    @Test("The Mac edge is ignored while paused")
    func pausedIgnoresMacEdge() {
        var bridge = pausedBridge()
        #expect(bridge.handle(.macPointerPushedEdge(y: 0.5)).isEmpty)
        #expect(bridge.state == .paused)
    }

    @Test("Availability switched off before links up makes the link come up paused")
    func linksUpPausedWhenRememberedUnavailable() {
        var bridge = Bridge()
        #expect(bridge.handle(.tabletAvailability(.switchedOff)).isEmpty)
        #expect(bridge.state == .offline)
        #expect(bridge.handle(.linksUp).isEmpty)
        #expect(bridge.state == .paused)
    }

    @Test("Availability accepting before links up still comes up local")
    func linksUpLocalWhenRememberedAvailable() {
        var bridge = Bridge()
        #expect(bridge.handle(.tabletAvailability(.accepting)).isEmpty)
        #expect(bridge.handle(.linksUp).isEmpty)
        #expect(bridge.state == .local)
    }

    @Test("Losing a link forgets a previous unavailable report")
    func linkLostResetsAvailabilityMemory() {
        var bridge = Bridge()
        _ = bridge.handle(.tabletAvailability(.switchedOff))
        _ = bridge.handle(.linkLost)
        #expect(bridge.handle(.linksUp).isEmpty)
        #expect(bridge.state == .local)
    }

    @Test("Turning sharing off forgets a previous unavailable report")
    func turnedOffResetsAvailabilityMemory() {
        var bridge = Bridge()
        _ = bridge.handle(.tabletAvailability(.switchedOff))
        _ = bridge.handle(.turnedOff)
        _ = bridge.handle(.turnedOn)
        #expect(bridge.handle(.linksUp).isEmpty)
        #expect(bridge.state == .local)
    }

    @Test("Availability accepting while already local changes nothing")
    func availabilityTrueWhileLocalIgnored() {
        var bridge = readyBridge()
        #expect(bridge.handle(.tabletAvailability(.accepting)).isEmpty)
        #expect(bridge.state == .local)
    }

    @Test("A missing accessibility service pauses like the tablet switch, and keeps the reason")
    func serviceMissingPauses() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.tabletAvailability(.serviceMissing)) == [.releaseMacInPlace])
        #expect(bridge.state == .paused)
        #expect(bridge.tabletAvailability == .serviceMissing)
        #expect(bridge.handle(.tabletAvailability(.accepting)).isEmpty)
        #expect(bridge.state == .local)
    }

    @Test("Pushing toward the silent return edge gives the cursor back at the crossing height")
    func returnEscapeReleasesAtCrossing() {
        var bridge = remoteArmedBridge()
        #expect(bridge.handle(.returnEscape) == [.releaseMac(y: 0.4)])
        #expect(bridge.state == .local)
    }

    @Test("The emergency shortcut gives the cursor back even when the strip never spoke")
    func emergencyReleaseWhenStripSilent() {
        var bridge = readyBridge()
        _ = bridge.handle(.macPointerPushedEdge(y: 0.25))
        #expect(bridge.handle(.emergencyRelease) == [.releaseMacInPlace])
        #expect(bridge.state == .local)
    }
}
