import Testing
@testable import CrosspadCore

@Suite("USB helper heartbeat")
struct LinkHeartbeatTests {
    @Test("A hello is due every second while the helper is answering")
    func helloEverySecond() {
        var beat = LinkHeartbeat(now: 10)
        let early = beat.tick(now: 10.5)
        let due = beat.tick(now: 11)
        beat.heard(at: 11.1)
        let next = beat.tick(now: 12)
        #expect(early == .wait)
        #expect(due == .sendHello)
        #expect(next == .sendHello)
    }

    @Test("Three seconds with no bytes from the helper means the link is lost")
    func threeSecondsOfSilenceIsLost() {
        var beat = LinkHeartbeat(now: 0)
        beat.heard(at: 0.2)
        let stillAlive = beat.tick(now: 3.1)
        let lost = beat.tick(now: 3.2)
        #expect(stillAlive == .sendHello)
        #expect(lost == .lost)
    }

    @Test("Any received bytes count as life and postpone the loss")
    func anyBytesCountAsLife() {
        var beat = LinkHeartbeat(now: 0)
        let firstHello = beat.tick(now: 2.9)
        beat.heard(at: 2.9)
        let afterLife = beat.tick(now: 5.8)
        let lost = beat.tick(now: 5.9)
        #expect(firstHello == .sendHello)
        #expect(afterLife == .sendHello)
        #expect(lost == .lost)
    }

    @Test("While the Mac has the cursor the heartbeat ticks once a second")
    func idleTickIsOnceASecond() {
        #expect(LinkHeartbeat.tickInterval(tabletHasCursor: false) == 1)
        #expect(LinkHeartbeat.tickLeeway(tabletHasCursor: false) > 0)
    }

    @Test("While the tablet has the cursor the heartbeat ticks faster and still drops at 3 seconds")
    func remoteTickStaysFast() {
        #expect(LinkHeartbeat.tickInterval(tabletHasCursor: true) < 1)
        #expect(LinkHeartbeat.silenceLimit == 3)
        var beat = LinkHeartbeat(now: 0)
        beat.heard(at: 0.2)
        let stillAlive = beat.tick(now: 3.1)
        let lost = beat.tick(now: 3.2)
        #expect(stillAlive == .sendHello)
        #expect(lost == .lost)
    }

    @Test("Sleep and wake of the Mac do not count as helper silence")
    func sleepDoesNotCountAsSilence() {
        var beat = LinkHeartbeat(now: 0)
        beat.heard(at: 0.1)
        beat.woke(at: 40)
        let justAwake = beat.tick(now: 40.2)
        let helloDue = beat.tick(now: 42.9)
        let lost = beat.tick(now: 43.1)
        #expect(justAwake == .wait)
        #expect(helloDue == .sendHello)
        #expect(lost == .lost)
    }
}
