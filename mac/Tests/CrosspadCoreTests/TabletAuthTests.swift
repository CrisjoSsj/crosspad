import Testing
@testable import CrosspadCore

@Suite("Tablet identity proof")
struct TabletAuthCryptoTests {
    private let key = [UInt8](repeating: 0x44, count: 32)
    private let nonce = [UInt8](repeating: 0x55, count: 32)
    private let proof: [UInt8] = [
        0xd0, 0x8a, 0x32, 0x25, 0xe1, 0xb4, 0x7d, 0x7f,
        0x0c, 0x27, 0x19, 0x5a, 0xc8, 0x2a, 0x8f, 0xd9,
        0xbc, 0xdc, 0xda, 0xc5, 0x54, 0xe6, 0xfb, 0xc9,
        0x92, 0x2f, 0xe2, 0x23, 0x15, 0x81, 0x2f, 0x4d,
    ]

    @Test("The published vector matches HMAC-SHA256 of the context and nonce")
    func vectorMatches() {
        #expect(TabletAuth.proof(key: key, nonce: nonce) == proof)
        #expect(TabletAuth.proofIsValid(proof, key: key, nonce: nonce))
    }

    @Test("A wrong proof or a short proof is rejected")
    func rejectsWrongProof() {
        var wrong = proof
        wrong[0] ^= 0x01
        #expect(!TabletAuth.proofIsValid(wrong, key: key, nonce: nonce))
        #expect(!TabletAuth.proofIsValid(Array(proof.dropLast()), key: key, nonce: nonce))
        #expect(!TabletAuth.proofIsValid(proof, key: key, nonce: [UInt8](repeating: 0x56, count: 32)))
    }

    @Test("KEY and CHALLENGE are a command byte plus exactly 32 bytes")
    func commandPayloads() {
        #expect(TabletAuth.keyMessage(key) == [0x40] + key)
        #expect(TabletAuth.challengeMessage(nonce) == [0x41] + nonce)
    }
}

@Suite("Auth frames from the helper")
struct TabletAuthDecoderTests {
    private let proof = [UInt8](repeating: 0xAB, count: 32)

    @Test("Type 5 is a proof of 32 bytes, not a 3-byte frame")
    func decodesProof() throws {
        var decoder = EdgeEventDecoder()
        let events = try decoder.feed(Array("PNT1".utf8) + [4, 0, 1, 5] + proof)
        #expect(events == [.availability(.accepting), .proof(proof)])
    }

    @Test("Type 6 with value 0 means the tablet has no key")
    func decodesNoKey() throws {
        var decoder = EdgeEventDecoder()
        #expect(try decoder.feed(Array("PNT1".utf8) + [6, 0, 0]) == [.noKey])
    }

    @Test("A proof or NO_KEY split at every byte still decodes")
    func splitAtEveryByte() throws {
        var decoder = EdgeEventDecoder()
        let bytes = Array("PNT1".utf8) + [5] + proof + [6, 0, 0]
        var events: [HelperEvent] = []
        for byte in bytes {
            events += try decoder.feed([byte])
        }
        #expect(events == [.proof(proof), .noKey])
    }

    @Test("NO_KEY with a value other than 0 is a decode error")
    func rejectsBadNoKey() {
        var decoder = EdgeEventDecoder()
        #expect(throws: EdgeEventDecoder.DecodeError.badNoKey(1)) {
            try decoder.feed(Array("PNT1".utf8) + [6, 0, 1])
        }
    }
}

@Suite("Cable identity flow")
struct CableAuthFlowTests {
    private let key = [UInt8](repeating: 0x11, count: 32)
    private let newKey = [UInt8](repeating: 0x22, count: 32)
    private let nonce = [UInt8](repeating: 0x33, count: 32)
    private let nextNonce = [UInt8](repeating: 0x34, count: 32)

    @Test("With a stored key the Mac only challenges, and a right proof finishes")
    func storedKeyRightProof() {
        var flow = CableAuthFlow()
        #expect(flow.start(existingKey: key, nonce: nonce, newKey: newKey) == [.sendChallenge(nonce)])
        let proof = TabletAuth.proof(key: key, nonce: nonce)
        #expect(flow.handle(.proof(proof), nonce: nextNonce, newKey: newKey) == [.finished])
        #expect(flow.state == .done)
    }

    @Test("With no Mac key the cable sends a new key, then stores it only after a right proof")
    func noMacKeyStoresAfterProof() {
        var flow = CableAuthFlow()
        #expect(flow.start(existingKey: nil, nonce: nonce, newKey: newKey)
            == [.sendKey(newKey), .sendChallenge(nonce)])
        let proof = TabletAuth.proof(key: newKey, nonce: nonce)
        #expect(flow.handle(.proof(proof), nonce: nextNonce, newKey: newKey)
            == [.storeKey(newKey), .finished])
    }

    @Test("NO_KEY or a wrong proof makes a new key and challenges again")
    func retriesAfterNoKeyOrWrongProof() {
        var flow = CableAuthFlow()
        _ = flow.start(existingKey: key, nonce: nonce, newKey: newKey)
        #expect(flow.handle(.noKey, nonce: nextNonce, newKey: newKey)
            == [.sendKey(newKey), .sendChallenge(nextNonce)])
        let proof = TabletAuth.proof(key: newKey, nonce: nextNonce)
        #expect(flow.handle(.proof(proof), nonce: nonce, newKey: newKey)
            == [.storeKey(newKey), .finished])

        var again = CableAuthFlow()
        _ = again.start(existingKey: key, nonce: nonce, newKey: newKey)
        #expect(again.handle(.proof([UInt8](repeating: 0, count: 32)), nonce: nextNonce, newKey: newKey)
            == [.sendKey(newKey), .sendChallenge(nextNonce)])
    }

    @Test("A timeout or lost link on the cable is only logged")
    func timeoutAndLossAreLogged() {
        var waiting = CableAuthFlow()
        _ = waiting.start(existingKey: key, nonce: nonce, newKey: newKey)
        #expect(waiting.handle(.timeout, nonce: nextNonce, newKey: newKey) == [.logFailure])
        #expect(waiting.state == .failed)

        var lostFirst = CableAuthFlow()
        _ = lostFirst.start(existingKey: key, nonce: nonce, newKey: newKey)
        #expect(lostFirst.handle(.linkLost, nonce: nextNonce, newKey: newKey) == [.logFailure])
        #expect(lostFirst.state == .failed)

        var afterKey = CableAuthFlow()
        _ = afterKey.start(existingKey: nil, nonce: nonce, newKey: newKey)
        #expect(afterKey.handle(.linkLost, nonce: nextNonce, newKey: newKey) == [.logFailure])
        #expect(afterKey.state == .failed)

        var timeoutAfterKey = CableAuthFlow()
        _ = timeoutAfterKey.start(existingKey: nil, nonce: nonce, newKey: newKey)
        #expect(timeoutAfterKey.handle(.timeout, nonce: nextNonce, newKey: newKey) == [.logFailure])
        #expect(timeoutAfterKey.state == .failed)
    }

    @Test("After a new key, a wrong proof or NO_KEY is logged and the key is not stored")
    func afterKeyRejectsWithoutStoring() {
        var wrong = CableAuthFlow()
        _ = wrong.start(existingKey: nil, nonce: nonce, newKey: newKey)
        #expect(wrong.handle(.proof([UInt8](repeating: 0, count: 32)), nonce: nextNonce, newKey: newKey)
            == [.logFailure])
        #expect(wrong.state == .failed)

        var noKey = CableAuthFlow()
        _ = noKey.start(existingKey: key, nonce: nonce, newKey: newKey)
        _ = noKey.handle(.noKey, nonce: nextNonce, newKey: newKey)
        #expect(noKey.handle(.noKey, nonce: nonce, newKey: key) == [.logFailure])
        #expect(noKey.state == .failed)
    }

    @Test("Idle, done and failed ignore later answers")
    func terminalStatesIgnoreAnswers() {
        var idle = CableAuthFlow()
        #expect(idle.handle(.noKey, nonce: nonce, newKey: newKey).isEmpty)
        #expect(idle.state == .idle)

        var done = CableAuthFlow()
        _ = done.start(existingKey: key, nonce: nonce, newKey: newKey)
        _ = done.handle(.proof(TabletAuth.proof(key: key, nonce: nonce)), nonce: nextNonce, newKey: newKey)
        #expect(done.handle(.timeout, nonce: nextNonce, newKey: newKey).isEmpty)
        #expect(done.state == .done)

        var failed = CableAuthFlow()
        _ = failed.start(existingKey: key, nonce: nonce, newKey: newKey)
        _ = failed.handle(.timeout, nonce: nextNonce, newKey: newKey)
        #expect(failed.handle(.noKey, nonce: nextNonce, newKey: newKey).isEmpty)
        #expect(failed.state == .failed)
    }
}

@Suite("Wi-Fi identity flow")
struct WifiAuthFlowTests {
    private let key = [UInt8](repeating: 0x11, count: 32)
    private let nonce = [UInt8](repeating: 0x33, count: 32)

    @Test("Wi-Fi challenges first and trusts only a right proof")
    func rightProofTrusts() {
        var flow = WifiAuthFlow()
        #expect(flow.start(hasKey: true, nonce: nonce) == [.sendChallenge(nonce)])
        let proof = TabletAuth.proof(key: key, nonce: nonce)
        #expect(flow.handle(.proof(proof), key: key) == [.trusted])
        #expect(flow.state == .trusted)
    }

    @Test("No Mac key, NO_KEY, a wrong proof, a timeout or a lost link all reject the tablet")
    func anythingElseRejects() {
        var noKey = WifiAuthFlow()
        #expect(noKey.start(hasKey: false, nonce: nonce) == [.rejected(.noKey)])

        for answer: TabletAuthAnswer in [
            .noKey, .proof([UInt8](repeating: 0, count: 32)), .timeout, .linkLost,
        ] {
            var flow = WifiAuthFlow()
            _ = flow.start(hasKey: true, nonce: nonce)
            let actions = flow.handle(answer, key: key)
            #expect(actions == [.rejected(answer == .noKey ? .noKey : .proofFailed)])
            #expect(flow.state == .rejected)
        }
    }

    @Test("Idle, trusted and rejected ignore later answers")
    func terminalStatesIgnoreAnswers() {
        var idle = WifiAuthFlow()
        #expect(idle.handle(.timeout, key: key).isEmpty)
        #expect(idle.state == .idle)

        var trusted = WifiAuthFlow()
        _ = trusted.start(hasKey: true, nonce: nonce)
        _ = trusted.handle(.proof(TabletAuth.proof(key: key, nonce: nonce)), key: key)
        #expect(trusted.handle(.noKey, key: key).isEmpty)
        #expect(trusted.state == .trusted)

        var rejected = WifiAuthFlow()
        _ = rejected.start(hasKey: true, nonce: nonce)
        _ = rejected.handle(.timeout, key: key)
        #expect(rejected.handle(.proof(TabletAuth.proof(key: key, nonce: nonce)), key: key).isEmpty)
        #expect(rejected.state == .rejected)
    }
}

@Suite("Auth status texts")
struct TabletAuthStatusTests {
    @Test("The menu and the arrangement window say why Wi-Fi cannot be used")
    func texts() {
        #expect(TabletAuth.noKeyStatus
            == "Conecta la tablet por cable una vez para poder usar el Wi‑Fi")
        #expect(TabletAuth.proofFailedStatus
            == "Esta tablet no es la tuya, o cambió. Conéctala por cable una vez")
        #expect(TabletAuth.noKeyArrangement == "Falta conectar por cable una vez")
        #expect(TabletAuth.proofFailedArrangement == "Esta tablet no es la tuya")
    }
}
