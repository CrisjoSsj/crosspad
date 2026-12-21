import Testing
@testable import CrosspadCore

@Suite("Permission checks on frames from the PC")
struct PCPermissionTests {
    @Test("Input from the PC is accepted only when the PC is main and the Mac allowed it")
    func inputNeedsPCMainAndConsent() {
        #expect(
            PCPermission.decide(
                .move(dx: 1, dy: 0),
                main: .pc,
                macAllowsPCControl: true,
                mainChangePending: false
            ) == .accept
        )
        #expect(
            PCPermission.decide(
                .move(dx: 1, dy: 0),
                main: .pc,
                macAllowsPCControl: false,
                mainChangePending: false
            ) == .endSession
        )
        #expect(
            PCPermission.decide(
                .enter(edge: .left, height: 1),
                main: .mac,
                macAllowsPCControl: true,
                mainChangePending: false
            ) == .endSession
        )
    }

    @Test("Answers from the PC are accepted only when the Mac is the main one")
    func answersOnlyWhenMacIsMain() {
        #expect(
            PCPermission.decide(.entered(width: 1920), main: .mac, macAllowsPCControl: false, mainChangePending: false) == .accept
        )
        #expect(
            PCPermission.decide(.returned(height: 1), main: .mac, macAllowsPCControl: false, mainChangePending: false)
                == .accept
        )
        #expect(
            PCPermission.decide(.availability(1), main: .mac, macAllowsPCControl: false, mainChangePending: false)
                == .accept
        )
        #expect(
            PCPermission.decide(.entered(width: 1920), main: .pc, macAllowsPCControl: true, mainChangePending: false) == .endSession
        )
        #expect(
            PCPermission.decide(.returned(height: 1), main: .pc, macAllowsPCControl: true, mainChangePending: false)
                == .endSession
        )
    }

    @Test("A frame from the wrong side ends the session")
    func wrongSideEndsSession() {
        #expect(
            PCPermission.decide(.ping, main: .mac, macAllowsPCControl: false, mainChangePending: false) == .endSession
        )
        #expect(
            PCPermission.decide(.hello(version: 1, mode: .pair), main: .mac, macAllowsPCControl: false, mainChangePending: false)
                == .endSession
        )
        #expect(
            PCPermission.decide(.pairNonce([UInt8](repeating: 1, count: 32)), main: .mac, macAllowsPCControl: false, mainChangePending: false)
                == .endSession
        )
        #expect(
            PCPermission.decide(.keys([UInt8](repeating: 0, count: 8)), main: .mac, macAllowsPCControl: true, mainChangePending: false)
                == .endSession
        )
    }

    @Test("Input already on its way during a change of main is ignored until MAIN_OK")
    func inFlightInputIgnoredDuringChange() {
        #expect(
            PCPermission.decide(
                .move(dx: 4, dy: 0),
                main: .mac,
                macAllowsPCControl: true,
                mainChangePending: true
            ) == .ignore
        )
        #expect(
            PCPermission.decide(
                .buttons(1),
                main: .pc,
                macAllowsPCControl: true,
                mainChangePending: true
            ) == .ignore
        )
        #expect(
            PCPermission.decide(
                .returned(height: 9),
                main: .pc,
                macAllowsPCControl: true,
                mainChangePending: true
            ) == .ignore
        )
    }

    @Test("Until settlement finishes, input is ignored and does not close the session")
    func inputIgnoredUntilSettled() {
        #expect(
            PCPermission.decide(
                .move(dx: 1, dy: 0),
                main: .mac,
                macAllowsPCControl: true,
                mainChangePending: false,
                unsettled: true
            ) == .ignore
        )
        #expect(
            PCPermission.decide(
                .enter(edge: .left, height: 1),
                main: .pc,
                macAllowsPCControl: true,
                mainChangePending: false,
                unsettled: true
            ) == .ignore
        )
    }

    @Test("MAIN, PONG, WELCOME, GOODBYE and pairing frames from the PC are accepted")
    func controlFramesAccepted() {
        #expect(PCPermission.decide(.pong, main: .mac, macAllowsPCControl: false, mainChangePending: false) == .accept)
        #expect(
            PCPermission.decide(.welcome(version: 1, availability: 1), main: .mac, macAllowsPCControl: false, mainChangePending: false)
                == .accept
        )
        #expect(
            PCPermission.decide(.goodbyeFromPC, main: .mac, macAllowsPCControl: false, mainChangePending: false) == .accept
        )
        #expect(
            PCPermission.decide(.main(change: 1, computer: .pc), main: .mac, macAllowsPCControl: false, mainChangePending: false)
                == .accept
        )
        #expect(
            PCPermission.decide(.pairCommit([UInt8](repeating: 0, count: 32)), main: .mac, macAllowsPCControl: false, mainChangePending: false)
                == .accept
        )
    }
}
