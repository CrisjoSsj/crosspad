import Testing
@testable import CrosspadCore

@Suite("PC pairing on the Mac")
struct PCPairingTests {
    private let fingerprint = [UInt8](repeating: 0x11, count: 32)
    private let macNonce = [UInt8](repeating: 0x22, count: 32)
    private let pcNonce = [UInt8](repeating: 0x33, count: 32)
    private let token = [UInt8](repeating: 0x44, count: 32)
    private let commitHex = "c34c55150e3bcdb7a49bb766a428f862b29412c43392e2146a79a4c5f6eca933"

    private func bytes(_ hex: String) -> [UInt8] {
        stride(from: 0, to: hex.count, by: 2).map { index in
            let start = hex.index(hex.startIndex, offsetBy: index)
            let end = hex.index(start, offsetBy: 2)
            return UInt8(hex[start..<end], radix: 16)!
        }
    }

    private func started() -> PCPairing {
        var pairing = PCPairing(fingerprint: fingerprint, macNonce: macNonce, token: token)
        _ = pairing.start(now: 0)
        return pairing
    }

    private func afterReveal() -> PCPairing {
        var pairing = started()
        _ = pairing.receive(.pairCommit(bytes(commitHex)), now: 1)
        _ = pairing.receive(.pairReveal(pcNonce), now: 2)
        return pairing
    }

    @Test("The document pairing vectors produce the listed commitment, digest and code")
    func documentPairingVectors() {
        #expect(PCPairing.commitment(pcNonce: pcNonce) == bytes(commitHex))
        #expect(
            PCPairing.digest(fingerprint: fingerprint, macNonce: macNonce, pcNonce: pcNonce)
                == bytes("b7e79c59ba8f37e088746cd981662d21ab6953112ed14609849c83f56a65f6ef")
        )
        #expect(PCPairing.code(fingerprint: fingerprint, macNonce: macNonce, pcNonce: pcNonce) == "944352")
    }

    @Test("Starting pairing sends HELLO in pair mode")
    func startSendsHello() {
        var pairing = PCPairing(fingerprint: fingerprint, macNonce: macNonce, token: token)
        #expect(pairing.start(now: 0) == [.send(.hello(version: 1, mode: .pair))])
        #expect(pairing.state == .waitingForCommit)
    }

    @Test("A matching commitment makes the Mac send its nonce")
    func commitSendsNonce() {
        var pairing = started()
        #expect(pairing.receive(.pairCommit(bytes(commitHex)), now: 1) == [.send(.pairNonce(macNonce))])
        #expect(pairing.state == .waitingForReveal)
    }

    @Test("A matching reveal shows the six-digit code")
    func revealShowsCode() {
        var pairing = started()
        _ = pairing.receive(.pairCommit(bytes(commitHex)), now: 1)
        #expect(pairing.receive(.pairReveal(pcNonce), now: 2) == [.showCode("944352")])
        #expect(pairing.state == .showingCode)
        #expect(pairing.code == "944352")
    }

    @Test("A reveal that does not match the commitment fails and stores nothing")
    func mismatchCloses() {
        var pairing = started()
        _ = pairing.receive(.pairCommit(bytes(commitHex)), now: 1)
        var wrong = pcNonce
        wrong[0] ^= 0x01
        #expect(pairing.receive(.pairReveal(wrong), now: 2) == [.failed(.mismatch), .close])
        #expect(pairing.state == .failed(.mismatch))
        #expect(pairing.tokenToStore == nil)
    }

    @Test("The Mac never sends the token before both confirmations")
    func tokenWaitsForBothConfirmations() {
        var pairing = afterReveal()
        #expect(pairing.personConfirmed(now: 3) == [.send(.pairConfirmFromMac)])
        #expect(pairing.state == .waitingForPeerConfirm)
        #expect(!pairing.personConfirmed(now: 3.1).contains(.send(.pairToken(token))))

        var other = afterReveal()
        #expect(other.receive(.pairConfirmFromPC, now: 3).isEmpty)
        #expect(other.state == .showingCode)
        let afterPerson = other.personConfirmed(now: 4)
        #expect(afterPerson == [.send(.pairConfirmFromMac), .send(.pairToken(token))])
    }

    @Test("The token is sent only after the Mac has sent and received a confirmation")
    func tokenAfterSendAndReceiveConfirm() {
        var pairing = afterReveal()
        _ = pairing.personConfirmed(now: 3)
        #expect(pairing.receive(.pairConfirmFromPC, now: 4) == [.send(.pairToken(token))])
        #expect(pairing.state == .waitingForPaired)
    }

    @Test("PAIRED stores the token and the fingerprint")
    func pairedStoresToken() {
        var pairing = afterReveal()
        _ = pairing.personConfirmed(now: 3)
        _ = pairing.receive(.pairConfirmFromPC, now: 4)
        #expect(pairing.receive(.paired, now: 5) == [.store(token: token, fingerprint: fingerprint)])
        #expect(pairing.state == .paired)
        #expect(pairing.tokenToStore == token)
    }

    @Test("Cancelling ends the attempt with nothing stored")
    func cancelStoresNothing() {
        var pairing = afterReveal()
        #expect(pairing.personCancelled(now: 3) == [.failed(.cancelled), .close])
        #expect(pairing.tokenToStore == nil)
    }

    @Test("Sixty seconds without an answer from the PC ends the attempt")
    func timeoutWaitingForPC() {
        var pairing = started()
        #expect(pairing.tick(now: 59.9).isEmpty)
        #expect(pairing.tick(now: 60) == [.failed(.timeout), .close])
        #expect(pairing.tokenToStore == nil)
    }

    @Test("Waiting for the person to confirm the code does not use the 60 second PC answer timeout")
    func showingCodeDoesNotTimeoutAsSilence() {
        var pairing = afterReveal()
        #expect(pairing.tick(now: 70).isEmpty)
        #expect(pairing.state == .showingCode)
    }

    @Test("The whole pairing attempt ends after two minutes, including the code screen")
    func wholeAttemptTimesOutAtTwoMinutes() {
        var pairing = afterReveal()
        #expect(pairing.tick(now: 119.9).isEmpty)
        #expect(pairing.tick(now: 120) == [.failed(.timeout), .close])
        #expect(pairing.tokenToStore == nil)
        #expect(pairing.state == .failed(.timeout))
    }

    @Test("A message out of order ends the attempt")
    func outOfOrderFails() {
        var pairing = started()
        #expect(pairing.receive(.pairReveal(pcNonce), now: 1) == [.failed(.outOfOrder), .close])
        var later = afterReveal()
        #expect(later.receive(.paired, now: 3) == [.failed(.outOfOrder), .close])
    }

    @Test("A second message of the same kind ends the attempt")
    func duplicateFails() {
        var pairing = started()
        _ = pairing.receive(.pairCommit(bytes(commitHex)), now: 1)
        #expect(pairing.receive(.pairCommit(bytes(commitHex)), now: 2) == [.failed(.duplicate), .close])
        var confirmed = afterReveal()
        _ = confirmed.personConfirmed(now: 3)
        _ = confirmed.receive(.pairConfirmFromPC, now: 4)
        #expect(confirmed.receive(.pairConfirmFromPC, now: 5) == [.failed(.duplicate), .close])
    }

    @Test("The token is not given out after a failure")
    func failureNeverYieldsToken() {
        var pairing = afterReveal()
        _ = pairing.personConfirmed(now: 3)
        _ = pairing.personCancelled(now: 4)
        #expect(pairing.receive(.pairConfirmFromPC, now: 5).isEmpty)
        #expect(pairing.tokenToStore == nil)
        #expect(!pairing.personConfirmed(now: 6).contains(.send(.pairToken(token))))
    }
}
