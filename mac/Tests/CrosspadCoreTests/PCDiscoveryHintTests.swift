import Testing
@testable import CrosspadCore

@Suite("PC discovery hints")
struct PCDiscoveryHintTests {
    private let fingerprint = [UInt8](repeating: 0xAB, count: 32)

    @Test("The discovery id is the first 16 hex digits of the pinned fingerprint")
    func idIsFirstSixteenHexDigits() {
        #expect(PCDiscoveryHint.id(from: fingerprint) == "abababababababab")
    }

    @Test("A TXT record with v=1 and a matching id is a hint for the paired PC")
    func matchingHint() {
        let hint = PCDiscoveryHint.parse(txt: ["v": "1", "id": "abababababababab"])
        #expect(hint == PCDiscoveryHint(version: 1, id: "abababababababab"))
        #expect(hint?.matches(fingerprint: fingerprint) == true)
    }

    @Test("A different id, a missing field or another version is not the paired PC")
    func rejectsWrongHint() {
        #expect(PCDiscoveryHint.parse(txt: ["v": "1", "id": "0123456789abcdef"])?.matches(fingerprint: fingerprint) == false)
        #expect(PCDiscoveryHint.parse(txt: ["v": "2", "id": "abababababababab"]) == nil)
        #expect(PCDiscoveryHint.parse(txt: ["v": "1"]) == nil)
        #expect(PCDiscoveryHint.parse(txt: [:]) == nil)
    }

    @Test("Browse only while pairing or while a paired PC is not connected")
    func browseOnlyWhenNeeded() {
        #expect(PCDiscoveryHint.shouldBrowse(pairing: true, paired: false, connected: false))
        #expect(PCDiscoveryHint.shouldBrowse(pairing: false, paired: true, connected: false))
        #expect(!PCDiscoveryHint.shouldBrowse(pairing: false, paired: true, connected: true))
        #expect(!PCDiscoveryHint.shouldBrowse(pairing: false, paired: false, connected: false))
        #expect(!PCDiscoveryHint.shouldBrowse(pairing: true, paired: true, connected: true))
    }
}
