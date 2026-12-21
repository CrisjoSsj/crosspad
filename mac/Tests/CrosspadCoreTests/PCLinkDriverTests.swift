import Testing
@testable import CrosspadCore

@Suite("PC link driver")
struct PCLinkDriverTests {
    private let fingerprint = [UInt8](repeating: 0x11, count: 32)
    private let macNonce = [UInt8](repeating: 0x22, count: 32)
    private let pcNonce = [UInt8](repeating: 0x33, count: 32)
    private let token = [UInt8](repeating: 0x44, count: 32)

    private func pairingDriver() -> PCLinkDriver {
        PCLinkDriver(
            mode: .pairing(macNonce: macNonce, token: token),
            storedMain: PCMainChoice(change: 0, computer: .mac),
            allowsPCControl: false
        )
    }

    private func authDriver() -> PCLinkDriver {
        PCLinkDriver(
            mode: .authenticate(token: token),
            storedMain: PCMainChoice(change: 0, computer: .mac),
            allowsPCControl: false
        )
    }

    @Test("TLS ready during pairing sends HELLO in pair mode")
    func pairingStartsWithHello() {
        var driver = pairingDriver()
        #expect(driver.tlsReady(fingerprint: fingerprint, now: 0) == [.send(.hello(version: 1, mode: .pair))])
    }

    @Test("A matching pairing handshake shows the six-digit code")
    func pairingShowsCode() {
        var driver = pairingDriver()
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        let commit = PCPairing.commitment(pcNonce: pcNonce)
        #expect(driver.receive(PCFrame.encode(.pairCommit(commit)), now: 1) == [.send(.pairNonce(macNonce))])
        #expect(driver.receive(PCFrame.encode(.pairReveal(pcNonce)), now: 2) == [.showCode("944352")])
    }

    @Test("A reveal that does not match the commitment stores nothing and closes")
    func wrongCommitmentCloses() {
        var driver = pairingDriver()
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        let commit = PCPairing.commitment(pcNonce: pcNonce)
        _ = driver.receive(PCFrame.encode(.pairCommit(commit)), now: 1)
        var wrong = pcNonce
        wrong[0] ^= 0x01
        let outputs = driver.receive(PCFrame.encode(.pairReveal(wrong)), now: 2)
        #expect(outputs.contains(.error(.pairingMismatch)))
        #expect(outputs.contains(.close))
        #expect(!outputs.contains { if case .store = $0 { true } else { false } })
    }

    @Test("While pairing, a WELCOME closes the connection")
    func pairingRejectsWelcome() {
        var driver = pairingDriver()
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        let outputs = driver.receive(PCFrame.encode(.welcome(version: 1, availability: 1)), now: 1)
        #expect(outputs.contains(.error(.unexpectedMessage)))
        #expect(outputs.contains(.close))
    }

    @Test("Authentication sends HELLO with the stored token")
    func authenticateSendsToken() {
        var driver = authDriver()
        #expect(
            driver.tlsReady(fingerprint: fingerprint, now: 0)
                == [.send(.hello(version: 1, mode: .authenticate(token: token)))]
        )
    }

    @Test("After WELCOME the Mac sends placement and MAIN, and ignores input until settled")
    func welcomeStartsSettlement() {
        var driver = authDriver()
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        let outputs = driver.receive(PCFrame.encode(.welcome(version: 1, availability: 1)), now: 1)
        #expect(outputs.contains(.send(.placement(.left))))
        #expect(outputs.contains(.send(.main(change: 0, computer: .mac))))
        #expect(outputs.contains(.connected))
        #expect(driver.receive(PCFrame.encode(.move(dx: 1, dy: 0)), now: 1.1).isEmpty)
    }

    @Test("Settlement finishes when both sides have answered")
    func settlementCompletes() {
        var driver = authDriver()
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        _ = driver.receive(PCFrame.encode(.welcome(version: 1, availability: 1)), now: 1)
        let afterMain = driver.receive(PCFrame.encode(.main(change: 0, computer: .mac)), now: 1.1)
        #expect(afterMain.contains(.send(.mainOK(change: 0))))
        let afterOK = driver.receive(PCFrame.encode(.mainOK(change: 0)), now: 1.2)
        #expect(afterOK.contains(.main(PCMainChoice(change: 0, computer: .mac))))
        #expect(driver.isSettled)
    }

    @Test("A frame that is too big closes the connection")
    func oversizedFrameCloses() {
        var driver = authDriver()
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        let outputs = driver.receive([0x84, 0x10, 0x01], now: 1)
        #expect(outputs.contains(.error(.badFrame)))
        #expect(outputs.contains(.close))
    }

    @Test("Three seconds of silence after WELCOME loses the link")
    func silenceLosesLink() {
        var driver = authDriver()
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        _ = driver.receive(PCFrame.encode(.welcome(version: 1, availability: 1)), now: 1)
        _ = driver.receive(PCFrame.encode(.main(change: 0, computer: .mac)), now: 1)
        _ = driver.receive(PCFrame.encode(.mainOK(change: 0)), now: 1)
        let outputs = driver.tick(now: 4.1)
        #expect(outputs.contains(.error(.linkLost)))
        #expect(outputs.contains(.close))
    }

    @Test("A locked Mac refuses to be controlled, and tells it apart from a missing permission")
    func lockedMacRefuses() {
        var driver = authDriver()
        _ = driver.setAllowsPCControl(true, now: 0)
        _ = driver.sessionInput(.desktopLocked(true), now: 0)
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        _ = driver.receive(PCFrame.encode(.welcome(version: 1, availability: 1)), now: 1)
        _ = driver.receive(PCFrame.encode(.main(change: 0, computer: .mac)), now: 1)
        _ = driver.receive(PCFrame.encode(.mainOK(change: 0)), now: 1)
        let asked = PCFrame.encode(.main(change: 1, computer: .pc))
        #expect(driver.receive(asked, now: 1.1).contains(.send(.mainRefused(change: 1, reason: .desktopLocked))))
        _ = driver.sessionInput(.desktopLocked(false), now: 1.2)
        #expect(driver.receive(asked, now: 1.3).contains(.send(.mainOK(change: 1))))
    }

    @Test("A damaged frame with the cursor on the PC gives it back", arguments: [PCComputer.mac, .pc])
    func damagedFrameGivesTheCursorBack(main: PCComputer) {
        var driver = PCLinkDriver(
            mode: .authenticate(token: [UInt8](repeating: 0x44, count: 32)),
            storedMain: PCMainChoice(change: 1, computer: main), allowsPCControl: true)
        _ = driver.tlsReady(fingerprint: fingerprint, now: 0)
        _ = driver.receive(PCFrame.encode(.welcome(version: 1, availability: 1)), now: 1)
        _ = driver.receive(PCFrame.encode(.main(change: 1, computer: main)), now: 1)
        _ = driver.receive(PCFrame.encode(.mainOK(change: 1)), now: 1)
        if main == .mac {
            _ = driver.sessionInput(.macPointerPushedEdge(height: 100), now: 1.1)
            _ = driver.receive(PCFrame.encode(.entered(width: 1920)), now: 1.2)
            #expect(driver.session.state == .remote(entered: true))
        } else {
            _ = driver.receive(PCFrame.encode(.enter(edge: .right, height: 100)), now: 1.2)
            #expect(driver.session.state == .active)
        }
        let outputs = driver.receive([0x84, 0x10, 0x01], now: 1.3)
        #expect(outputs == [
            .session(.releaseHeldInput), .session(.releaseMac(height: nil)), .error(.badFrame), .close,
        ])
    }
}
