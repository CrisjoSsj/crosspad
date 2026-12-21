import Testing
@testable import CrosspadCore

@Suite("Who has the cursor among shared devices")
struct CursorOwnerTests {
    private let left = "desk-left"
    private let right = "desk-right"

    @Test("The Mac starts with the cursor, and one device can take it")
    func oneDeviceTakesCursor() {
        var owner = CursorOwner()
        #expect(owner.holder == nil)
        #expect(owner.take(left) == .taken)
        #expect(owner.holder == left)
    }

    @Test("A crossing is refused while another device already has the cursor")
    func refusesCrossingWhileAnotherHolds() {
        var owner = CursorOwner()
        #expect(owner.take(left) == .taken)
        #expect(owner.take(right) == .refused)
        #expect(owner.holder == left)
    }

    @Test("Both devices asking at once still leave only one holder")
    func bothAskingAtOnce() {
        var owner = CursorOwner()
        let first = owner.take(left)
        let second = owner.take(right)
        #expect(first == .taken)
        #expect(second == .refused)
        #expect(owner.holder == left)
        #expect(owner.take(left) == .taken)
        #expect(owner.holder == left)
    }

    @Test("Losing the holder brings the cursor home")
    func lostHolderComesHome() {
        var owner = CursorOwner()
        _ = owner.take(left)
        #expect(owner.lost(left) == .cameHome)
        #expect(owner.holder == nil)
    }

    @Test("Losing a device that does not have the cursor leaves the holder alone")
    func losingTheOtherDeviceDoesNothing() {
        var owner = CursorOwner()
        _ = owner.take(right)
        #expect(owner.lost(left) == .ignored)
        #expect(owner.holder == right)
    }

    @Test("Switching the holder off or removing it brings the cursor home")
    func offOrRemovedComesHome() {
        var owner = CursorOwner()
        _ = owner.take(left)
        #expect(owner.switchedOff(left) == .cameHome)
        #expect(owner.holder == nil)

        _ = owner.take(right)
        #expect(owner.removed(right) == .cameHome)
        #expect(owner.holder == nil)
    }

    @Test("A late give-back from a device that no longer has the cursor does nothing")
    func lateGiveBackIgnored() {
        var owner = CursorOwner()
        _ = owner.take(left)
        #expect(owner.giveBack(left) == .cameHome)
        #expect(owner.holder == nil)
        #expect(owner.giveBack(left) == .ignored)
        _ = owner.take(right)
        #expect(owner.giveBack(left) == .ignored)
        #expect(owner.holder == right)
    }
}
