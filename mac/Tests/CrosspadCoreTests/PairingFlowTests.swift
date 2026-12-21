import Testing
@testable import CrosspadCore

@Suite("Pairing a laptop from the Mac")
struct PairingFlowTests {
    @Test("Opening the window starts searching with an empty list")
    func startsSearching() {
        var flow = PairingFlow()
        #expect(flow.open() == .searching([]))
    }

    @Test("PCs appear in the list as they are found")
    func showsFoundPCs() {
        var flow = PairingFlow()
        _ = flow.open()
        let step = flow.found([
            PairingCandidate(id: "aaaaaaaaaaaaaaaa", name: "Laptop de la sala"),
            PairingCandidate(id: "bbbbbbbbbbbbbbbb", name: "PC del estudio"),
        ])
        #expect(step == .searching([
            PairingCandidate(id: "aaaaaaaaaaaaaaaa", name: "Laptop de la sala"),
            PairingCandidate(id: "bbbbbbbbbbbbbbbb", name: "PC del estudio"),
        ]))
    }

    @Test("Picking a PC shows connecting and ignores later finds for the attempt")
    func pickConnects() {
        var flow = PairingFlow()
        _ = flow.open()
        _ = flow.found([PairingCandidate(id: "aaaaaaaaaaaaaaaa", name: "Laptop de la sala")])
        #expect(flow.pick(id: "aaaaaaaaaaaaaaaa") == .connecting(name: "Laptop de la sala"))
        #expect(flow.found([PairingCandidate(id: "bbbbbbbbbbbbbbbb", name: "PC del estudio")])
            == .connecting(name: "Laptop de la sala"))
    }

    @Test("The code screen waits for Coincide, then for the laptop")
    func codeThenWaitForPeer() {
        var flow = PairingFlow()
        _ = flow.open()
        _ = flow.found([PairingCandidate(id: "aaaaaaaaaaaaaaaa", name: "Laptop de la sala")])
        _ = flow.pick(id: "aaaaaaaaaaaaaaaa")
        #expect(flow.showCode("944352") == .code("944352", name: "Laptop de la sala"))
        #expect(flow.confirm() == .waitingForPeer("944352", name: "Laptop de la sala"))
        #expect(flow.paired() == .done(name: "Laptop de la sala"))
        #expect(flow.chosenName == "Laptop de la sala")
    }

    @Test("A failure keeps the Spanish reason and retry starts searching again")
    func failureAndRetry() {
        var flow = PairingFlow()
        _ = flow.open()
        #expect(flow.fail(PCLinkCopy.pairingMismatch) == .failed(PCLinkCopy.pairingMismatch))
        #expect(flow.retry() == .searching([]))
    }

    @Test("Closing at any step cancels the pairing")
    func closeCancels() {
        var flow = PairingFlow()
        _ = flow.open()
        _ = flow.found([PairingCandidate(id: "aaaaaaaaaaaaaaaa", name: "Laptop de la sala")])
        _ = flow.pick(id: "aaaaaaaaaaaaaaaa")
        _ = flow.showCode("944352")
        #expect(flow.close() == nil)
        #expect(flow.cancelled)
    }
}
