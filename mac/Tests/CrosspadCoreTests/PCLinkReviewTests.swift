import Testing
@testable import CrosspadCore

@Suite("PC link review")
struct PCLinkReviewTests {
    @Test("A damaged preference falls back to the first choice instead of trapping")
    func damagedPreferenceFallsBack() {
        #expect(PCMainChoice.stored(change: -1, computer: -1) == PCMainChoice(change: 0, computer: .mac))
        #expect(PCMainChoice.stored(change: Int.max, computer: 9) == PCMainChoice(change: 0, computer: .mac))
        #expect(PCMainChoice.stored(change: 7, computer: 1) == PCMainChoice(change: 7, computer: .pc))
    }

    @Test("The PC edge that faces the Mac is the opposite of the Mac edge that faces the PC")
    func oneEdgeFact() {
        #expect(PCEdge.facingMac(whenMacFaces: .right) == .left)
        #expect(PCEdge.facingMac(whenMacFaces: .left) == .right)
    }

    @Test("The timer is slow while the Mac has the cursor and faster while the cursor is away")
    func tickPaceFollowsTheCursor() {
        #expect(PCLinkPace.interval(cursorAway: false) == 1)
        #expect(PCLinkPace.leeway(cursorAway: false) == 0.25)
        #expect(PCLinkPace.interval(cursorAway: true) == 0.25)
        #expect(PCLinkPace.leeway(cursorAway: true) == 0.05)
        #expect(!PCSessionState.idle.cursorIsAway)
        #expect(PCSessionState.remote(entered: false).cursorIsAway)
        #expect(PCSessionState.remote(entered: true).cursorIsAway)
        #expect(PCSessionState.active.cursorIsAway)
    }

    @Test("Taking permission away while the PC is main makes the Mac the main one")
    func revokePermissionWhilePCIsMain() {
        var driver = PCLinkDriver(
            mode: .authenticate(token: [UInt8](repeating: 1, count: 32)),
            storedMain: PCMainChoice(change: 4, computer: .pc),
            allowsPCControl: true,
            returnEdge: .right
        )
        _ = driver.tlsReady(fingerprint: [UInt8](repeating: 2, count: 32), now: 0)
        _ = driver.receive(PCFrame.encode(.welcome(version: 1, availability: 1)), now: 1)
        _ = driver.receive(PCFrame.encode(.main(change: 4, computer: .pc)), now: 1.1)
        _ = driver.receive(PCFrame.encode(.mainOK(change: 4)), now: 1.2)
        let outputs = driver.setAllowsPCControl(false, now: 2)
        #expect(outputs.contains(.send(.main(change: 5, computer: .mac))))
    }

    @Test("A placement change while connected sends the new PC edge at once")
    func placementChangesAtOnce() {
        var driver = PCLinkDriver(
            mode: .authenticate(token: [UInt8](repeating: 1, count: 32)),
            storedMain: PCMainChoice(change: 0, computer: .mac),
            allowsPCControl: false,
            returnEdge: .right
        )
        _ = driver.tlsReady(fingerprint: [UInt8](repeating: 2, count: 32), now: 0)
        let welcome = driver.receive(PCFrame.encode(.welcome(version: 1, availability: 1)), now: 1)
        #expect(welcome.contains(.send(.placement(.left))))
        let moved = driver.setMacEdge(.left)
        #expect(moved.contains(.send(.placement(.right))))
    }
}
