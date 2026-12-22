import Testing
@testable import CrosspadCore

@Suite("App Wi-Fi search limits")
struct TabletWifiSearchTests {
    @Test("The last known address is tried first, then announced helpers, with a cap")
    func lastHostThenAnnounced() {
        #expect(TabletWifiSearch.announcedCap == 4)
        #expect(TabletWifiSearch.lastHostTrustSeconds == 1.5)
        #expect(TabletWifiSearch.totalSeconds == 8)
        #expect(TabletWifiSearch.candidateSeconds > 0)
        #expect(TabletWifiSearch.candidateSeconds < TabletWifiAuth.handshakeTimeout)
    }

    @Test("A candidate never gets more time than the search has left")
    func remainingCapsTheCandidate() {
        #expect(TabletWifiSearch.limit(forLastHost: true, remaining: 8) == 1.5)
        #expect(TabletWifiSearch.limit(forLastHost: false, remaining: 8) == TabletWifiSearch.candidateSeconds)
        #expect(TabletWifiSearch.limit(forLastHost: true, remaining: 0.4) == 0.4)
        #expect(TabletWifiSearch.limit(forLastHost: false, remaining: 0) == 0)
    }
}
