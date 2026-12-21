import Testing
@testable import CrosspadCore

@Suite("Mac session with one PC")
struct PCSessionTests {
    private func connectedMacMain() -> PCSession {
        var session = PCSession(main: .mac, allowsPCControl: false, returnEdge: .right)
        _ = session.handle(.linksUp, now: 0)
        return session
    }

    private func connectedPCMain() -> PCSession {
        var session = PCSession(main: .pc, allowsPCControl: true, returnEdge: .right)
        _ = session.handle(.linksUp, now: 0)
        return session
    }

    private func remoteEntered() -> PCSession {
        var session = connectedMacMain()
        _ = session.handle(.macPointerPushedEdge(height: 0x8000), now: 0.1)
        _ = session.handle(.entered(width: 1920), now: 0.2)
        return session
    }

    private func macBeingControlled() -> PCSession {
        var session = connectedPCMain()
        _ = session.handle(.peerEnter(edge: .left, height: 0x4000), now: 0.1)
        return session
    }

    @Test("Starts offline and ignores the Mac edge until the link is up")
    func offlineIgnoresEdge() {
        var session = PCSession(main: .mac, allowsPCControl: false, returnEdge: .right)
        #expect(session.state == .offline)
        #expect(session.handle(.macPointerPushedEdge(height: 1), now: 0).isEmpty)
    }

    @Test("As the main one, pushing the edge captures the Mac and sends ENTER")
    func macMainEntersRemote() {
        var session = connectedMacMain()
        #expect(session.handle(.macPointerPushedEdge(height: 0x8000), now: 0.1) == [
            .captureMac,
            .send(.enter(edge: .left, height: 0x8000)),
        ])
        #expect(session.state == .remote(entered: false))
    }

    @Test("RETURN is ignored before ENTERED")
    func returnIgnoredBeforeEntered() {
        var session = connectedMacMain()
        _ = session.handle(.macPointerPushedEdge(height: 0x8000), now: 0.1)
        #expect(session.handle(.returned(height: 0x1000), now: 0.2).isEmpty)
        #expect(session.state == .remote(entered: false))
    }

    @Test("RETURN after ENTERED gives the Mac its cursor back at that height")
    func returnAfterEntered() {
        var session = remoteEntered()
        #expect(session.handle(.returned(height: 0x2000), now: 0.3) == [
            .releaseHeldInput,
            .releaseMac(height: 0x2000),
        ])
        #expect(session.state == .idle)
    }

    @Test("No ENTERED within 1.5 s gives the Mac its cursor back")
    func enterTimeoutReleases() {
        var session = connectedMacMain()
        _ = session.handle(.macPointerPushedEdge(height: 0x8000), now: 0.1)
        #expect(session.handle(.tick, now: 1.5) == [.send(.ping)])
        #expect(session.handle(.tick, now: 1.6) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
            .send(.leave),
        ])
        #expect(session.state == .idle)
    }

    @Test("ENTERED stops the 1.5 s wait")
    func enteredCancelsTimeout() {
        var session = connectedMacMain()
        _ = session.handle(.macPointerPushedEdge(height: 0x8000), now: 0.1)
        #expect(session.handle(.entered(width: 1920), now: 0.2).isEmpty)
        #expect(session.handle(.tick, now: 2).contains(.send(.ping)) || session.handle(.tick, now: 2).isEmpty)
        #expect(session.state == .remote(entered: true))
    }

    @Test("The Mac sends PING every second while connected")
    func pingEverySecond() {
        var session = connectedMacMain()
        #expect(session.handle(.tick, now: 0.5).isEmpty)
        #expect(session.handle(.tick, now: 1) == [.send(.ping)])
        _ = session.handle(.heardFromPC, now: 1.1)
        #expect(session.handle(.tick, now: 2) == [.send(.ping)])
    }

    @Test("Three seconds of silence is a lost link and gives the cursor back")
    func silenceLosesLink() {
        var session = remoteEntered()
        _ = session.handle(.heardFromPC, now: 0.2)
        let lost = session.handle(.tick, now: 3.3)
        #expect(lost.contains(.releaseHeldInput))
        #expect(lost.contains(.releaseMac(height: nil)))
        #expect(session.state == .offline)
    }

    @Test("AVAILABILITY 0 while the cursor is on the PC gives the Mac its cursor back")
    func availabilityZeroWhileRemote() {
        var session = remoteEntered()
        #expect(session.handle(.availability(0), now: 0.3) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
            .send(.leave),
        ])
        #expect(session.state == .paused)
    }

    @Test("Changing the main one while the cursor is away gives it back and releases held input")
    func mainChangeWhileAway() {
        var session = remoteEntered()
        #expect(session.handle(.mainChanged(.pc), now: 0.3) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
            .send(.leave),
        ])
        #expect(session.state == .idle)
        #expect(session.main == .pc)
    }

    @Test("Switching sharing off while remote gives the cursor back and stops the link")
    func switchedOffWhileRemote() {
        var session = remoteEntered()
        #expect(session.handle(.turnedOff, now: 0.3) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
            .send(.leave),
            .send(.goodbyeFromMac),
            .stopLink,
        ])
        #expect(session.state == .off)
    }

    @Test("The emergency shortcut gives the cursor back to the Mac")
    func emergencyWhileRemote() {
        var session = remoteEntered()
        #expect(session.handle(.emergencyRelease, now: 0.3) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
            .send(.leave),
        ])
        #expect(session.state == .idle)
    }

    @Test("Losing the link while remote gives the cursor back and sends nothing")
    func linkLostWhileRemote() {
        var session = remoteEntered()
        #expect(session.handle(.linkLost, now: 0.3) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
        ])
        #expect(session.state == .offline)
    }

    @Test("In remote, a long push towards home gives the Mac its cursor back and sends LEAVE")
    func remoteLongPushLeaves() {
        var session = remoteEntered()
        #expect(session.handle(.pointerMoved(dx: -4000, buttonHeld: false), now: 0.3).isEmpty)
        #expect(session.handle(.pointerMoved(dx: -1, buttonHeld: false), now: 0.4) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
            .send(.leave),
        ])
        #expect(session.state == .idle)
    }

    @Test("A wide PC desktop makes the long push longer than 4000")
    func wideDesktopLengthensLongPush() {
        var session = connectedMacMain()
        _ = session.handle(.macPointerPushedEdge(height: 0x8000), now: 0.1)
        _ = session.handle(.entered(width: 5000), now: 0.2)
        #expect(session.handle(.pointerMoved(dx: -4001, buttonHeld: false), now: 0.3).isEmpty)
        #expect(session.handle(.pointerMoved(dx: -1999, buttonHeld: false), now: 0.4).isEmpty)
        #expect(session.handle(.pointerMoved(dx: -1, buttonHeld: false), now: 0.5) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
            .send(.leave),
        ])
        #expect(session.state == .idle)
    }

    @Test("When the Mac receives the cursor it sends its own desktop width in ENTERED")
    func macSendsDesktopWidthInEntered() {
        var session = connectedPCMain()
        _ = session.handle(.desktopWidth(3840), now: 0.05)
        #expect(session.handle(.peerEnter(edge: .left, height: 0x4000), now: 0.1) == [
            .parkMacPointer(edge: .left, height: 0x4000),
            .send(.entered(width: 3840)),
        ])
    }

    @Test("As the other computer, ENTER places the Mac pointer and answers ENTERED")
    func pcMainEnterMakesMacActive() {
        var session = connectedPCMain()
        #expect(session.handle(.peerEnter(edge: .left, height: 0x4000), now: 0.1) == [
            .parkMacPointer(edge: .left, height: 0x4000),
            .send(.entered(width: 0)),
        ])
        #expect(session.state == .active)
    }

    @Test("As the other computer, input is applied only after consent")
    func inputNeedsConsent() {
        var session = PCSession(main: .pc, allowsPCControl: false, returnEdge: .right)
        _ = session.handle(.linksUp, now: 0)
        let actions = session.handle(.incoming(.move(dx: 3, dy: 1)), now: 0.1)
        #expect(actions.contains(.endSession) || actions.isEmpty)
        #expect(session.state != .active)
    }

    @Test("In active, pushing out through the edge that faces the PC sends RETURN with that height")
    func activeEdgePushReturns() {
        var session = macBeingControlled()
        #expect(session.handle(.macCursorPushedOut(height: 0x2200, buttonHeld: true), now: 0.2).isEmpty)
        #expect(session.state == .active)
        #expect(session.handle(.macCursorPushedOut(height: 0x2200, buttonHeld: false), now: 0.3) == [
            .releaseHeldInput,
            .releaseMac(height: 0x2200),
            .send(.returned(height: 0x2200)),
        ])
        #expect(session.state == .idle)
    }

    @Test("ReturnEscape is not the way back while the Mac is being controlled")
    func activeIgnoresLongPush() {
        var session = macBeingControlled()
        #expect(session.handle(.pointerMoved(dx: 4001, buttonHeld: false), now: 0.2).isEmpty)
        #expect(session.state == .active)
    }

    @Test("LEAVE while the Mac is being controlled releases held input")
    func leaveWhileActive() {
        var session = macBeingControlled()
        #expect(session.handle(.incoming(.leave), now: 0.2) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
        ])
        #expect(session.state == .idle)
    }

    @Test("The emergency shortcut while the Mac is being controlled returns control")
    func emergencyWhileActive() {
        var session = macBeingControlled()
        #expect(session.handle(.emergencyRelease, now: 0.2) == [
            .releaseHeldInput,
            .releaseMac(height: 0x4000),
            .send(.returned(height: 0x4000)),
        ])
        #expect(session.state == .idle)
    }

    @Test("AVAILABILITY 0 from the PC while the Mac is main pauses sharing")
    func availabilityZeroWhileIdle() {
        var session = connectedMacMain()
        #expect(session.handle(.availability(0), now: 0.2).isEmpty)
        #expect(session.state == .paused)
    }

    @Test("AVAILABILITY can drop and return often, as when an administrator window comes and goes")
    func availabilityCanFlicker() {
        var session = connectedMacMain()
        #expect(session.handle(.availability(0), now: 0.2).isEmpty)
        #expect(session.state == .paused)
        #expect(session.handle(.availability(1), now: 0.3).isEmpty)
        #expect(session.state == .idle)
        #expect(session.handle(.availability(0), now: 0.4).isEmpty)
        #expect(session.state == .paused)
    }

    @Test("Changing the main one while the Mac is being controlled gives the cursor back")
    func mainChangeWhileActive() {
        var session = macBeingControlled()
        #expect(session.handle(.mainChanged(.mac), now: 0.2) == [
            .releaseHeldInput,
            .releaseMac(height: 0x4000),
            .send(.returned(height: 0x4000)),
        ])
        #expect(session.main == .mac)
        #expect(session.state == .idle)
    }

    @Test("Switching off while the Mac is being controlled releases input and closes")
    func switchedOffWhileActive() {
        var session = macBeingControlled()
        let actions = session.handle(.turnedOff, now: 0.2)
        #expect(actions.contains(.releaseHeldInput))
        #expect(actions.contains(.releaseMac(height: 0x4000)))
        #expect(actions.contains(.stopLink))
        #expect(session.state == .off)
    }

    @Test("Losing the link while the Mac is being controlled releases input and sends nothing")
    func linkLostWhileActive() {
        var session = macBeingControlled()
        #expect(session.handle(.linkLost, now: 0.2) == [
            .releaseHeldInput,
            .releaseMac(height: nil),
        ])
        #expect(session.state == .offline)
    }

    @Test("If the session was paused, making the PC the main one leaves idle so ENTER can arrive")
    func changeMainFromPausedWhenPCBecomesMain() {
        var session = PCSession(main: .mac, allowsPCControl: true, returnEdge: .right)
        _ = session.handle(.linksUp, now: 0)
        _ = session.handle(.availability(0), now: 0.2)
        #expect(session.state == .paused)
        #expect(session.handle(.mainChanged(.pc), now: 0.3).isEmpty)
        #expect(session.state == .idle)
        #expect(session.handle(.peerEnter(edge: .left, height: 0x1000), now: 0.4) == [
            .parkMacPointer(edge: .left, height: 0x1000),
            .send(.entered(width: 0)),
        ])
    }

    @Test("If the PC is unavailable, making the Mac the main one stays paused")
    func changeMainKeepsPausedWhenMacIsMainAndPCUnavailable() {
        var session = connectedMacMain()
        _ = session.handle(.availability(0), now: 0.2)
        _ = session.handle(.mainChanged(.pc), now: 0.3)
        #expect(session.handle(.mainChanged(.mac), now: 0.4).isEmpty)
        #expect(session.state == .paused)
    }

    @Test("A locked Mac keeps the PC as main but refuses ENTER until it reports available again")
    func lockedMacBlocksEnterUntilAvailable() {
        var session = connectedPCMain()
        #expect(session.handle(.desktopLocked(true), now: 0.05) == [.send(.availability(0))])
        #expect(session.main == .pc)
        #expect(session.handle(.peerEnter(edge: .left, height: 0x1000), now: 0.1).isEmpty)
        #expect(session.state == .idle)
        #expect(session.handle(.desktopLocked(false), now: 0.2) == [.send(.availability(1))])
        #expect(session.handle(.peerEnter(edge: .left, height: 0x1000), now: 0.3) == [
            .parkMacPointer(edge: .left, height: 0x1000),
            .send(.entered(width: 0)),
        ])
        #expect(session.state == .active)
    }

    @Test("Until settlement finishes, ENTER from the PC is ignored")
    func unsettledIgnoresEnter() {
        var session = connectedPCMain()
        _ = session.handle(.settling(true), now: 0.05)
        #expect(session.handle(.incoming(.enter(edge: .left, height: 1)), now: 0.1).isEmpty)
        #expect(session.state == .idle)
    }

    @Test("A pending change of main stops the Mac from sending ENTER")
    func pendingMainBlocksEnter() {
        var session = connectedMacMain()
        _ = session.handle(.mainChangePending(true), now: 0.1)
        #expect(session.handle(.macPointerPushedEdge(height: 1), now: 0.2).isEmpty)
        #expect(session.state == .idle)
    }
}
