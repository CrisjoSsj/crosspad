import Testing
@testable import CrosspadCore

@Suite("Link loss during a connection attempt")
struct PendingLinkLossTests {
    @Test("A new attempt has no remembered loss")
    func startsClear() {
        let loss = PendingLinkLoss()
        #expect(loss.reason == nil)
    }

    @Test("The first loss is remembered so a finished connect can discard the dead link")
    func recordsFirstLoss() {
        var loss = PendingLinkLoss()
        loss.record("helper connection closed")
        #expect(loss.reason == "helper connection closed")
    }

    @Test("A later loss does not replace the first reason")
    func keepsFirstReason() {
        var loss = PendingLinkLoss()
        loss.record("helper connection closed")
        loss.record("input server exited")
        #expect(loss.reason == "helper connection closed")
    }

    @Test("Resetting for the next attempt forgets the previous loss")
    func resetClearsLoss() {
        var loss = PendingLinkLoss()
        loss.record("helper connection closed")
        loss.reset()
        #expect(loss.reason == nil)
    }
}
