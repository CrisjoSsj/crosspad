import Testing
@testable import CrosspadCore

@Suite("PC certificate pin")
struct PCCertificatePinTests {
    @Test("The fingerprint is the SHA-256 of the certificate DER bytes")
    func fingerprintIsSHA256OfDER() {
        let der: [UInt8] = [0x30, 0x00]
        let fingerprint = PCCertificatePin.fingerprint(ofDER: der)
        #expect(fingerprint.count == 32)
        #expect(fingerprint == PCCertificatePin.fingerprint(ofDER: der))
        #expect(fingerprint != PCCertificatePin.fingerprint(ofDER: [0x30, 0x01]))
    }

    @Test("While pairing any certificate is accepted so the fingerprint can be stored later")
    func pairingAcceptsUnpinnedCertificate() {
        #expect(PCCertificatePin.accepts(der: [0x30, 0x00], pinned: nil))
    }

    @Test("After pairing only the pinned fingerprint is accepted")
    func pinnedCertificateMustMatch() {
        let der: [UInt8] = [0x30, 0x00]
        let pin = PCCertificatePin.fingerprint(ofDER: der)
        #expect(PCCertificatePin.accepts(der: der, pinned: pin))
        #expect(!PCCertificatePin.accepts(der: [0x30, 0x01], pinned: pin))
        #expect(!PCCertificatePin.accepts(der: der, pinned: [UInt8](repeating: 0, count: 32)))
    }
}
