import Testing
@testable import CrosspadCore

@Suite("Asking before the PC controls this Mac")
struct PCPermissionAskTests {
    @Test("The first time the PC asks to be main it is refused with reason 1")
    func firstAskIsRefused() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: false)
        _ = mac.afterWelcome(now: 0)
        let actions = mac.receive(.main(change: 1, computer: .pc), now: 0.1)
        #expect(actions.contains(.send(.mainRefused(change: 1, reason: .needsPermission))))
        #expect(mac.stored.computer == .mac)
    }

    @Test("A permission refusal is the moment to ask the person")
    func refusalAsksThePerson() {
        #expect(PCPermissionAsk.shouldAsk(reason: .needsPermission, alreadyAllowed: false))
        #expect(!PCPermissionAsk.shouldAsk(reason: .desktopLocked, alreadyAllowed: false))
        #expect(!PCPermissionAsk.shouldAsk(reason: .needsPermission, alreadyAllowed: true))
    }
}
