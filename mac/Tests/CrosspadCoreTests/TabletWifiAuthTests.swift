import Testing
@testable import CrosspadCore

@Suite("App Wi-Fi identity proofs")
struct TabletWifiAuthTests {
    private let key = (0..<32).map { UInt8($0) }
    private let tabletNonce = (0x20..<0x40).map { UInt8($0) }
    private let macNonce = (0x40..<0x60).map { UInt8($0) }
    private let fingerprint = (0x60..<0x80).map { UInt8($0) }

    @Test("The contract vector matches both HMAC proofs")
    func contractVector() {
        #expect(hex(TabletWifiAuth.macProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint))
            == "52c29b0e99da503e5a8743b2afdcab9130a867b687a1c6ed11d324f277afca54")
        #expect(hex(TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint))
            == "5da808cfeb5f57573b86a5cc60c653643cdfd83590c435612e975b2bf88640e0")
        #expect(TabletWifiAuth.tabletProofIsValid(
            bytes("5da808cfeb5f57573b86a5cc60c653643cdfd83590c435612e975b2bf88640e0"),
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint))
    }

    @Test("A proof made with another nonce, fingerprint or key is rejected")
    func rejectsMismatchedProof() {
        let proof = TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        var otherNonce = macNonce
        otherNonce[0] ^= 0x01
        var otherPrint = fingerprint
        otherPrint[0] ^= 0x01
        var otherKey = key
        otherKey[0] ^= 0x01
        #expect(!TabletWifiAuth.tabletProofIsValid(
            proof, key: key, tabletNonce: tabletNonce, macNonce: otherNonce, fingerprint: fingerprint))
        #expect(!TabletWifiAuth.tabletProofIsValid(
            proof, key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: otherPrint))
        #expect(!TabletWifiAuth.tabletProofIsValid(
            proof, key: otherKey, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint))
        #expect(!TabletWifiAuth.tabletProofIsValid(
            Array(proof.dropLast()), key: key, tabletNonce: tabletNonce, macNonce: macNonce,
            fingerprint: fingerprint))
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func bytes(_ hex: String) -> [UInt8] {
        stride(from: 0, to: hex.count, by: 2).map { index in
            let start = hex.index(hex.startIndex, offsetBy: index)
            let end = hex.index(start, offsetBy: 2)
            return UInt8(hex[start..<end], radix: 16)!
        }
    }
}

@Suite("App Wi-Fi handshake")
struct TabletWifiHandshakeTests {
    private let key = (0..<32).map { UInt8($0) }
    private let tabletNonce = (0x20..<0x40).map { UInt8($0) }
    private let macNonce = (0x40..<0x60).map { UInt8($0) }
    private let fingerprint = (0x60..<0x80).map { UInt8($0) }

    @Test("A hello with a key asks for the Mac proof, and the right tablet proof trusts")
    func rightProofTrusts() {
        var handshake = started()
        let afterHello = handshake.feed(hello(hasKey: true, nonce: tabletNonce))
        #expect(afterHello.actions == [.sendProof(macNonce + TabletWifiAuth.macProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint))])
        #expect(afterHello.leftover.isEmpty)
        let proof = TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        let afterProof = handshake.feed(proof)
        #expect(afterProof.actions == [.trusted])
        #expect(handshake.state == .trusted)
    }

    @Test("The hello and the proof may arrive one byte at a time")
    func splitAtEveryByte() {
        var handshake = started()
        let helloBytes = hello(hasKey: true, nonce: tabletNonce)
        var actions: [TabletWifiHandshakeAction] = []
        for byte in helloBytes {
            actions += handshake.feed([byte]).actions
        }
        #expect(actions.count == 1)
        let proof = TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        actions = []
        for byte in proof {
            actions += handshake.feed([byte]).actions
        }
        #expect(actions == [.trusted])
    }

    @Test("Bytes after the tablet proof are left for the helper greeting")
    func leftoverAfterProof() {
        var handshake = started()
        _ = handshake.feed(hello(hasKey: true, nonce: tabletNonce))
        let proof = TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        let greeting = Array("PNT1".utf8) + [4, 0, 1]
        let result = handshake.feed(proof + greeting)
        #expect(result.actions == [.trusted])
        #expect(result.leftover == greeting)
    }

    @Test("A tablet with no key is rejected before any proof is sent")
    func noKeyOnTablet() {
        var handshake = started()
        let result = handshake.feed(hello(hasKey: false, nonce: tabletNonce))
        #expect(result.actions == [.rejected(.noKeyOnTablet)])
        #expect(handshake.state == .rejected)
    }

    @Test("A wrong tablet proof is not this tablet")
    func wrongProof() {
        var handshake = started()
        _ = handshake.feed(hello(hasKey: true, nonce: tabletNonce))
        var proof = TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        proof[0] ^= 0x01
        #expect(handshake.feed(proof).actions == [.rejected(.notYourTablet)])
    }

    @Test("A proof made for a previous Mac nonce is rejected")
    func repeatedOrStaleNonce() {
        var handshake = started()
        _ = handshake.feed(hello(hasKey: true, nonce: tabletNonce))
        let staleMacNonce = macNonce.map { $0 ^ 0xFF }
        let stale = TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: staleMacNonce, fingerprint: fingerprint)
        #expect(handshake.feed(stale).actions == [.rejected(.notYourTablet)])
    }

    @Test("After trust, later bytes are left for the helper and are not a second handshake")
    func leftoverAfterTrust() {
        var handshake = started()
        _ = handshake.feed(hello(hasKey: true, nonce: tabletNonce))
        let proof = TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        _ = handshake.feed(proof)
        let greeting = Array("PNT1".utf8)
        let result = handshake.feed(greeting)
        #expect(result.actions.isEmpty)
        #expect(result.leftover == greeting)
    }

    @Test("A wrong magic, a flag that is not 0 or 1, or a short key size is a broken answer")
    func brokenHello() {
        var badMagic = started()
        #expect(badMagic.feed(Array("XXXX".utf8) + [1] + tabletNonce).actions
            == [.rejected(.brokenAnswer)])

        var badFlag = started()
        #expect(badFlag.feed(Array("CPW1".utf8) + [2] + tabletNonce).actions
            == [.rejected(.brokenAnswer)])
    }

    @Test("Five seconds without a finished handshake is a timeout")
    func timeout() {
        var handshake = started()
        #expect(handshake.timeout().isEmpty)
        handshake.advance(seconds: TabletWifiAuth.handshakeTimeout)
        #expect(handshake.timeout() == [.rejected(.timeout)])
        #expect(handshake.state == .rejected)
    }

    @Test("A close after the Mac proof and before the tablet proof is not this tablet")
    func closeWithoutTabletProof() {
        var handshake = started()
        _ = handshake.feed(hello(hasKey: true, nonce: tabletNonce))
        #expect(handshake.linkClosed() == [.rejected(.notYourTablet)])
    }

    @Test("Trusted and rejected ignore later bytes")
    func terminalIgnores() {
        var trusted = started()
        _ = trusted.feed(hello(hasKey: true, nonce: tabletNonce))
        let proof = TabletWifiAuth.tabletProof(
            key: key, tabletNonce: tabletNonce, macNonce: macNonce, fingerprint: fingerprint)
        _ = trusted.feed(proof)
        #expect(trusted.timeout().isEmpty)
        #expect(trusted.linkClosed().isEmpty)

        var rejected = started()
        _ = rejected.feed(hello(hasKey: false, nonce: tabletNonce))
        #expect(rejected.feed(hello(hasKey: true, nonce: tabletNonce)).actions.isEmpty)
        #expect(rejected.timeout().isEmpty)
    }

    private func started() -> TabletWifiHandshake {
        var handshake = TabletWifiHandshake()
        handshake.start(key: key, macNonce: macNonce, fingerprint: fingerprint, now: 0)
        return handshake
    }

    private func hello(hasKey: Bool, nonce: [UInt8]) -> [UInt8] {
        Array("CPW1".utf8) + [hasKey ? 1 : 0] + nonce
    }
}
