import Foundation
import Testing
@testable import CrosspadCore

@Suite("Choosing the main computer")
struct PCMainTests {
    @Test("The first time, the Mac is the main one with change number 0")
    func firstTimeMacIsMain() {
        let mac = PCMainControl(identity: .mac, allowsControlByPeer: false)
        #expect(mac.stored == PCMainChoice(change: 0, computer: .mac))
        #expect(mac.main == .mac)
    }

    @Test("A local choice sends MAIN with the next change number and stores only after MAIN_OK")
    func storesOnlyAfterOK() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: true)
        #expect(mac.choose(.pc, now: 0) == [.send(.main(change: 1, computer: .pc)), .stopSendingInput])
        #expect(mac.main == .mac)
        #expect(mac.pending?.change == 1)
        #expect(mac.receive(.mainOK(change: 1), now: 0.1) == [.applied(PCMainChoice(change: 1, computer: .pc)), .sendAvailability])
        #expect(mac.stored == PCMainChoice(change: 1, computer: .pc))
        #expect(mac.pending == nil)
    }

    @Test("A refusal leaves the earlier choice in place")
    func refusalKeepsEarlierChoice() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: true)
        _ = mac.choose(.pc, now: 0)
        #expect(mac.receive(.mainRefused(change: 1, reason: .needsPermission), now: 0.1) == [.refused(.needsPermission)])
        #expect(mac.stored.computer == .mac)
        #expect(mac.pending == nil)
    }

    @Test("The Mac does not ask the PC to become main until this Mac has allowed it")
    func macDoesNotRequestPCMainWithoutConsent() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: false)
        #expect(mac.choose(.pc, now: 0) == [.refused(.needsPermission)])
        #expect(mac.stored.computer == .mac)
        #expect(mac.pending == nil)
    }

    @Test("The receiver refuses MAIN when the Mac has not allowed the PC to control it")
    func refusesWithoutConsent() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: false)
        #expect(mac.receive(.main(change: 1, computer: .pc), now: 0) == [
            .send(.mainRefused(change: 1, reason: .needsPermission)),
        ])
        #expect(mac.stored.computer == .mac)
    }

    @Test("The receiver refuses MAIN when the desktop is locked")
    func refusesWhenLocked() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: true, desktopLocked: true)
        #expect(mac.receive(.main(change: 1, computer: .pc), now: 0) == [
            .send(.mainRefused(change: 1, reason: .desktopLocked)),
        ])
    }

    @Test("An older change number is refused and nothing changes")
    func refusesOlderChange() {
        var mac = PCMainControl(
            identity: .mac,
            stored: PCMainChoice(change: 4, computer: .mac),
            allowsControlByPeer: true
        )
        #expect(mac.receive(.main(change: 3, computer: .pc), now: 0) == [
            .send(.mainRefused(change: 3, reason: .olderChange)),
        ])
        #expect(mac.stored.change == 4)
    }

    @Test("A newer MAIN is stored and answered with MAIN_OK")
    func acceptsNewerMain() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: true)
        #expect(mac.receive(.main(change: 1, computer: .pc), now: 0) == [
            .send(.mainOK(change: 1)),
            .applied(PCMainChoice(change: 1, computer: .pc)),
            .sendAvailability,
        ])
        #expect(mac.main == .pc)
    }

    @Test("Without MAIN_OK in 3 seconds the link is lost and the earlier choice stays")
    func timeoutKeepsEarlierChoice() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: true)
        _ = mac.choose(.pc, now: 0)
        #expect(mac.tick(now: 2.9).isEmpty)
        #expect(mac.tick(now: 3) == [.linkLost])
        #expect(mac.stored.computer == .mac)
        #expect(mac.pending == nil)
    }

    @Test("After WELCOME the Mac sends MAIN with the last change it knows")
    func welcomeSendsLastMain() {
        var mac = PCMainControl(
            identity: .mac,
            stored: PCMainChoice(change: 7, computer: .pc),
            allowsControlByPeer: true
        )
        #expect(mac.afterWelcome(now: 0) == [.send(.main(change: 7, computer: .pc)), .stopSendingInput])
        #expect(mac.isSettling)
    }

    @Test("After WELCOME the higher change number wins")
    func settlementHigherNumberWins() {
        var mac = PCMainControl(
            identity: .mac,
            stored: PCMainChoice(change: 2, computer: .mac),
            allowsControlByPeer: true
        )
        _ = mac.afterWelcome(now: 0)
        let actions = mac.receive(.main(change: 5, computer: .pc), now: 0.1)
        #expect(mac.stored == PCMainChoice(change: 5, computer: .pc))
        #expect(actions.contains(.applied(PCMainChoice(change: 5, computer: .pc))))
        #expect(actions.contains(.send(.mainOK(change: 5))))
        #expect(mac.isSettling)
        _ = mac.receive(.mainOK(change: 5), now: 0.2)
        #expect(!mac.isSettling)
    }

    @Test("Equal change numbers with different answers make the Mac the main one")
    func settlementTieGoesToMac() {
        var mac = PCMainControl(
            identity: .mac,
            stored: PCMainChoice(change: 3, computer: .pc),
            allowsControlByPeer: true
        )
        var pc = PCMainControl(
            identity: .pc,
            stored: PCMainChoice(change: 3, computer: .mac),
            allowsControlByPeer: true
        )
        _ = mac.afterWelcome(now: 0)
        _ = pc.afterWelcome(now: 0)
        let macAnswer = mac.receive(.main(change: 3, computer: .mac), now: 0.1)
        let pcAnswer = pc.receive(.main(change: 3, computer: .pc), now: 0.1)
        #expect(macAnswer.contains(.send(.mainOK(change: 3))))
        #expect(pcAnswer.contains(.send(.mainOK(change: 3))))
        _ = mac.receive(.mainOK(change: 3), now: 0.2)
        _ = pc.receive(.mainOK(change: 3), now: 0.2)
        #expect(mac.main == .mac)
        #expect(pc.main == .mac)
        #expect(mac.stored.change == 3)
        #expect(pc.stored.change == 3)
        #expect(!mac.isSettling)
        #expect(!pc.isSettling)
    }

    @Test("If the winning PC choice is refused because consent was taken away, the Mac is the main one")
    func settlementRefusedFallsBackToMac() {
        var mac = PCMainControl(
            identity: .mac,
            stored: PCMainChoice(change: 1, computer: .mac),
            allowsControlByPeer: false
        )
        _ = mac.afterWelcome(now: 0)
        let actions = mac.receive(.main(change: 4, computer: .pc), now: 0.1)
        #expect(mac.main == .mac)
        #expect(mac.stored.change == 4)
        #expect(actions.contains(.send(.mainRefused(change: 4, reason: .needsPermission))))
        _ = mac.receive(.mainOK(change: 4), now: 0.2)
        #expect(mac.main == .mac)
        #expect(!mac.isSettling)
    }

    @Test("Settlement keeps the PC as main when the Mac is locked, and the Mac reports unavailable")
    func settlementIgnoresLockedDesktop() {
        var mac = PCMainControl(
            identity: .mac,
            stored: PCMainChoice(change: 2, computer: .pc),
            allowsControlByPeer: true,
            desktopLocked: true
        )
        var pc = PCMainControl(
            identity: .pc,
            stored: PCMainChoice(change: 2, computer: .pc),
            allowsControlByPeer: true
        )
        _ = mac.afterWelcome(now: 0)
        _ = pc.afterWelcome(now: 0)
        let macActions = mac.receive(.main(change: 2, computer: .pc), now: 0.1)
        let pcActions = pc.receive(.main(change: 2, computer: .pc), now: 0.1)
        #expect(macActions.contains(.send(.mainOK(change: 2))))
        #expect(!macActions.contains(.send(.mainRefused(change: 2, reason: .desktopLocked))))
        #expect(macActions.contains(.sendAvailability))
        #expect(pcActions.contains(.send(.mainOK(change: 2))))
        _ = mac.receive(.mainOK(change: 2), now: 0.2)
        _ = pc.receive(.mainOK(change: 2), now: 0.2)
        #expect(mac.main == .pc)
        #expect(pc.main == .pc)
        #expect(!mac.isSettling)
        #expect(!pc.isSettling)
    }

    @Test("Without the other settlement answer in 3 seconds the link is lost")
    func settlementTimeoutLosesLink() {
        var mac = PCMainControl(identity: .mac, allowsControlByPeer: true)
        _ = mac.afterWelcome(now: 0)
        #expect(mac.tick(now: 2.9).isEmpty)
        #expect(mac.tick(now: 3) == [.linkLost])
        #expect(mac.stored.computer == .mac)
    }

    @Test("At the maximum change number a new choice is refused locally")
    func maxChangeNumberDoesNotWrap() {
        var mac = PCMainControl(
            identity: .mac,
            stored: PCMainChoice(change: .max, computer: .mac),
            allowsControlByPeer: true
        )
        #expect(mac.choose(.pc, now: 0).isEmpty)
        #expect(mac.pending == nil)
        #expect(mac.stored.change == .max)
    }

    @Test("Every crossing of MAIN messages, and a lost link at each step, ends with the same main computer")
    func everyInterleavingAgreesAtRest() {
        let starts: [(PCMainChoice, PCMainChoice, Bool)] = [
            (PCMainChoice(change: 0, computer: .mac), PCMainChoice(change: 0, computer: .mac), true),
            (PCMainChoice(change: 2, computer: .mac), PCMainChoice(change: 2, computer: .mac), true),
            (PCMainChoice(change: 1, computer: .pc), PCMainChoice(change: 1, computer: .pc), true),
            (PCMainChoice(change: 1, computer: .pc), PCMainChoice(change: 1, computer: .pc), false),
        ]
        for start in [
            (PCMainChoice(change: 2, computer: .mac), PCMainChoice(change: 3, computer: .pc), true),
            (PCMainChoice(change: 3, computer: .pc), PCMainChoice(change: 3, computer: .mac), true),
            (PCMainChoice(change: 1, computer: .mac), PCMainChoice(change: 4, computer: .pc), false),
        ] {
            explore(macStored: start.0, pcStored: start.1, consent: start.2, trigger: .welcomeOnly)
        }
        let triggers: [Trigger] = [
            .macChooses(.pc),
            .pcChooses(.mac),
            .bothChoose,
            .welcomeOnly,
        ]
        for start in starts {
            for trigger in triggers {
                explore(macStored: start.0, pcStored: start.1, consent: start.2, trigger: trigger)
            }
        }
    }
}

private enum Trigger {
    case macChooses(PCComputer)
    case pcChooses(PCComputer)
    case bothChoose
    case welcomeOnly
}

private struct World: Equatable {
    var mac: PCMainControl
    var pc: PCMainControl
    var toMac: [PCMessage]
    var toPC: [PCMessage]
    var linkUp: Bool
    var now: TimeInterval
}

private func explore(macStored: PCMainChoice, pcStored: PCMainChoice, consent: Bool, trigger: Trigger) {
    var start = World(
        mac: PCMainControl(identity: .mac, stored: macStored, allowsControlByPeer: consent),
        pc: PCMainControl(identity: .pc, stored: pcStored, allowsControlByPeer: true),
        toMac: [],
        toPC: [],
        linkUp: true,
        now: 0
    )
    applyTrigger(&start, trigger)
    var seen: Set<String> = []
    var stack = [start]
    var steps = 0
    while let world = stack.popLast() {
        steps += 1
        #expect(steps < 20_000, "interleaving search grew too large")
        let key = fingerprint(world)
        if seen.contains(key) { continue }
        seen.insert(key)

        if !world.linkUp {
            var settled = world
            reconnectAndSettle(&settled)
            #expect(settled.mac.main == settled.pc.main)
            continue
        }

        if world.toMac.isEmpty && world.toPC.isEmpty && world.mac.pending == nil && world.pc.pending == nil
            && !world.mac.isSettling && !world.pc.isSettling
        {
            #expect(world.mac.main == world.pc.main)
            var lost = world
            lost.linkUp = false
            _ = lost.mac.linkLost()
            _ = lost.pc.linkLost()
            stack.append(lost)
            continue
        }

        if !world.toMac.isEmpty {
            var next = world
            let message = next.toMac.removeFirst()
            enqueue(&next, fromMac: next.mac.receive(message, now: next.now))
            stack.append(next)
        }
        if !world.toPC.isEmpty {
            var next = world
            let message = next.toPC.removeFirst()
            enqueue(&next, fromPC: next.pc.receive(message, now: next.now))
            stack.append(next)
        }
        if world.toMac.count + world.toPC.count >= 2 {
            var swapped = world
            if swapped.toMac.count >= 2 { swapped.toMac.swapAt(0, 1) }
            if swapped.toPC.count >= 2 { swapped.toPC.swapAt(0, 1) }
            if swapped != world { stack.append(swapped) }
        }
        if world.mac.pending != nil || world.pc.pending != nil || world.mac.isSettling || world.pc.isSettling {
            var timed = world
            timed.now += 3
            enqueue(&timed, fromMac: timed.mac.tick(now: timed.now))
            enqueue(&timed, fromPC: timed.pc.tick(now: timed.now))
            if (timed.mac.pending == nil && timed.pc.pending == nil && !timed.mac.isSettling && !timed.pc.isSettling)
                && (world.mac.pending != nil || world.pc.pending != nil || world.mac.isSettling || world.pc.isSettling)
            {
                timed.linkUp = false
            }
            if timed.mac.pending == nil && timed.pc.pending == nil && (world.mac.isSettling || world.pc.isSettling)
                && timed.mac.main != timed.pc.main
            {
                timed.linkUp = false
            }
            stack.append(timed)
        }
        if world.mac.isSettling || world.pc.isSettling {
            #expect(
                PCPermission.decide(
                    .move(dx: 1, dy: 0),
                    main: world.mac.main,
                    macAllowsPCControl: true,
                    mainChangePending: false,
                    unsettled: true
                ) == .ignore
            )
        }
        var dropped = world
        dropped.linkUp = false
        dropped.toMac = []
        dropped.toPC = []
        _ = dropped.mac.linkLost()
        _ = dropped.pc.linkLost()
        stack.append(dropped)
    }
}

private func applyTrigger(_ world: inout World, _ trigger: Trigger) {
    switch trigger {
    case .macChooses(let computer):
        enqueue(&world, fromMac: world.mac.choose(computer, now: 0))
    case .pcChooses(let computer):
        enqueue(&world, fromPC: world.pc.choose(computer, now: 0))
    case .bothChoose:
        enqueue(&world, fromMac: world.mac.choose(.pc, now: 0))
        enqueue(&world, fromPC: world.pc.choose(.mac, now: 0))
    case .welcomeOnly:
        enqueue(&world, fromMac: world.mac.afterWelcome(now: 0))
        enqueue(&world, fromPC: world.pc.afterWelcome(now: 0))
    }
}

private func enqueue(_ world: inout World, fromMac actions: [PCMainAction]) {
    for action in actions {
        if case .send(let message) = action {
            world.toPC.append(message)
        }
        if case .linkLost = action {
            world.linkUp = false
        }
    }
}

private func enqueue(_ world: inout World, fromPC actions: [PCMainAction]) {
    for action in actions {
        if case .send(let message) = action {
            world.toMac.append(message)
        }
        if case .linkLost = action {
            world.linkUp = false
        }
    }
}

private func reconnectAndSettle(_ world: inout World) {
    world.linkUp = true
    world.toMac = []
    world.toPC = []
    world.now += 1
    enqueue(&world, fromMac: world.mac.afterWelcome(now: world.now))
    enqueue(&world, fromPC: world.pc.afterWelcome(now: world.now))
    var guardCount = 0
    while (!world.toMac.isEmpty || !world.toPC.isEmpty) && guardCount < 20 {
        guardCount += 1
        if !world.toMac.isEmpty {
            let message = world.toMac.removeFirst()
            enqueue(&world, fromMac: world.mac.receive(message, now: world.now))
        }
        if !world.toPC.isEmpty {
            let message = world.toPC.removeFirst()
            enqueue(&world, fromPC: world.pc.receive(message, now: world.now))
        }
    }
}

private func fingerprint(_ world: World) -> String {
    "\(world.mac.stored):\(String(describing: world.mac.pending)):\(world.pc.stored):\(String(describing: world.pc.pending)):\(world.toMac):\(world.toPC):\(world.linkUp):\(world.mac.isSettling):\(world.pc.isSettling):\(world.now)"
}
