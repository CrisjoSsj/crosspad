import Testing
@testable import CrosspadCore

@Suite("PC link frames")
struct PCFrameTests {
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

    @Test("Document vectors encode to the listed bytes")
    func documentVectorsEncode() {
        #expect(hex(PCFrame.encode(.enter(edge: .right, height: 0x8000))) == "100003028000")
        #expect(hex(PCFrame.encode(.move(dx: 5, dy: -3))) == "1200040005fffd")
        #expect(hex(PCFrame.encode(.buttons(0x01))) == "13000101")
        #expect(hex(PCFrame.encode(.scroll(vertical: -120, horizontal: 0))) == "140004ff880000")
        #expect(hex(PCFrame.encode(.keys([0x02, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00]))) == "1500080200040000000000")
        #expect(hex(PCFrame.encode(.leave)) == "110000")
        #expect(hex(PCFrame.encode(.entered(width: 1920))) == "8100020780")
        #expect(hex(PCFrame.encode(.returned(height: 0))) == "8200020000")
        #expect(hex(PCFrame.encode(.main(change: 7, computer: .pc))) == "3000050000000701")
        #expect(hex(PCFrame.encode(.mainOK(change: 7))) == "31000400000007")
        #expect(hex(PCFrame.encode(.mainRefused(change: 7, reason: .needsPermission))) == "3200050000000701")
        #expect(hex(PCFrame.encode(.placement(.left))) == "33000101")
    }

    @Test("Document vectors decode to typed messages")
    func documentVectorsDecode() throws {
        var decoder = PCFrameDecoder()
        let messages = try decoder.feed(
            bytes("100003028000")
                + bytes("1200040005fffd")
                + bytes("13000101")
                + bytes("140004ff880000")
                + bytes("1500080200040000000000")
                + bytes("110000")
                + bytes("8100020780")
                + bytes("8200020000")
                + bytes("3000050000000701")
                + bytes("31000400000007")
                + bytes("3200050000000701")
                + bytes("33000101")
        )
        #expect(messages == [
            .enter(edge: .right, height: 0x8000),
            .move(dx: 5, dy: -3),
            .buttons(0x01),
            .scroll(vertical: -120, horizontal: 0),
            .keys([0x02, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00]),
            .leave,
            .entered(width: 1920),
            .returned(height: 0),
            .main(change: 7, computer: .pc),
            .mainOK(change: 7),
            .mainRefused(change: 7, reason: .needsPermission),
            .placement(.left),
        ])
    }

    @Test("Every message in both directions round-trips through encode and decode")
    func everyMessageRoundTrips() throws {
        let nonce = [UInt8](repeating: 0x22, count: 32)
        let token = [UInt8](repeating: 0x44, count: 32)
        let commit = [UInt8](repeating: 0x55, count: 32)
        let samples: [PCMessage] = [
            .hello(version: 1, mode: .pair),
            .hello(version: 1, mode: .authenticate(token: token)),
            .pairNonce(nonce),
            .pairConfirmFromMac,
            .pairToken(token),
            .ping,
            .goodbyeFromMac,
            .placement(.right),
            .pairCommit(commit),
            .pairReveal(nonce),
            .pairConfirmFromPC,
            .paired,
            .welcome(version: 1, availability: 1),
            .pong,
            .goodbyeFromPC,
            .enter(edge: .left, height: 0),
            .leave,
            .move(dx: -1, dy: 2),
            .buttons(0x1F),
            .scroll(vertical: 1, horizontal: -1),
            .keys([UInt8](repeating: 0, count: 8)),
            .entered(width: 1920),
            .returned(height: 65535),
            .availability(0),
            .main(change: 0, computer: .mac),
            .mainOK(change: 1),
            .mainRefused(change: 2, reason: .desktopLocked),
            .mainRefused(change: 3, reason: .olderChange),
        ]
        var decoder = PCFrameDecoder()
        var encoded: [UInt8] = []
        for message in samples {
            encoded += PCFrame.encode(message)
        }
        #expect(try decoder.feed(encoded) == samples)
    }

    @Test("A frame split at every byte still decodes")
    func splitAtEveryByte() throws {
        var decoder = PCFrameDecoder()
        let frame = bytes("100003028000")
        var messages: [PCMessage] = []
        for byte in frame {
            messages += try decoder.feed([byte])
        }
        #expect(messages == [.enter(edge: .right, height: 0x8000)])
    }

    @Test("Two frames split across reads are reassembled")
    func reassemblesPartialReads() throws {
        var decoder = PCFrameDecoder()
        #expect(try decoder.feed(bytes("1000")).isEmpty)
        #expect(try decoder.feed(bytes("0302")).isEmpty)
        #expect(try decoder.feed(bytes("80001200040005fffd")) == [
            .enter(edge: .right, height: 0x8000),
            .move(dx: 5, dy: -3),
        ])
    }

    @Test("A payload over 4096 bytes ends the connection")
    func rejectsPayloadOver4096() {
        var decoder = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.payloadTooLarge(4097)) {
            try decoder.feed([0x10, 0x10, 0x01])
        }
    }

    @Test("A payload of 4096 bytes is still a wrong length for ENTER, not an oversize")
    func payloadOf4096IsWrongLengthForEnter() {
        var decoder = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.wrongLength(type: 0x10, length: 4096)) {
            try decoder.feed([0x10, 0x10, 0x00])
        }
    }

    @Test("An unknown type ends the connection")
    func rejectsUnknownType() {
        var decoder = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.unknownType(0x99)) {
            try decoder.feed([0x99, 0x00, 0x00])
        }
    }

    @Test("A wrong length for the type ends the connection")
    func rejectsWrongLength() {
        var decoder = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.wrongLength(type: 0x10, length: 0)) {
            try decoder.feed([0x10, 0x00, 0x00])
        }
        var entered = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.wrongLength(type: 0x81, length: 0)) {
            try entered.feed([0x81, 0x00, 0x00])
        }
        var keys = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.wrongLength(type: 0x15, length: 7)) {
            try keys.feed([0x15, 0x00, 0x07])
        }
        var hello = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.wrongLength(type: 0x01, length: 4)) {
            try hello.feed([0x01, 0x00, 0x04, 0x00, 0x01, 0x00, 0x00])
        }
    }

    @Test("HELLO authenticate without a 32-byte token is a wrong length")
    func helloAuthenticateNeedsToken() {
        var decoder = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.wrongLength(type: 0x01, length: 3)) {
            try decoder.feed([0x01, 0x00, 0x03, 0x00, 0x01, 0x01])
        }
    }

    @Test("HELLO pair with a token attached is a wrong length")
    func helloPairRejectsToken() {
        var decoder = PCFrameDecoder()
        var frame: [UInt8] = [0x01, 0x00, 0x23, 0x00, 0x01, 0x00]
        frame += [UInt8](repeating: 0x44, count: 32)
        #expect(throws: PCFrameDecoder.DecodeError.wrongLength(type: 0x01, length: 35)) {
            try decoder.feed(frame)
        }
    }

    @Test("An incomplete header or payload waits instead of failing")
    func truncatedFrameWaits() throws {
        var decoder = PCFrameDecoder()
        #expect(try decoder.feed([0x10]).isEmpty)
        #expect(try decoder.feed([0x00]).isEmpty)
        #expect(try decoder.feed([0x03, 0x02]).isEmpty)
        #expect(try decoder.feed([0x80]).isEmpty)
        #expect(try decoder.feed([0x00]) == [.enter(edge: .right, height: 0x8000)])
    }

    @Test("An availability other than 0 or 1 ends the connection")
    func rejectsUnknownAvailability() {
        var decoder = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.invalidPayload(type: 0x83)) {
            try decoder.feed([0x83, 0x00, 0x01, 0x02])
        }
        var welcome = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.invalidPayload(type: 0x80)) {
            try welcome.feed([0x80, 0x00, 0x03, 0x00, 0x01, 0x02])
        }
    }

    @Test("HELLO with an unknown mode ends the connection")
    func rejectsUnknownHelloMode() {
        var decoder = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.invalidPayload(type: 0x01)) {
            try decoder.feed([0x01, 0x00, 0x03, 0x00, 0x01, 0x02])
        }
    }

    @Test("The reserved byte of KEYS is ignored")
    func keysReservedByteIgnored() throws {
        var decoder = PCFrameDecoder()
        #expect(try decoder.feed([0x15, 0x00, 0x08, 0x02, 0xFF, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00]) == [
            .keys([0x02, 0xFF, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00]),
        ])
    }

    @Test("Random and truncated bytes never trap the decoder")
    func randomAndTruncatedNeverTrap() throws {
        var generator = SplitMix64(seed: 0xC0FFEE)
        for _ in 0..<200 {
            var decoder = PCFrameDecoder()
            let count = Int(generator.next() % 64)
            var chunk: [UInt8] = []
            for _ in 0..<count {
                chunk.append(UInt8(truncatingIfNeeded: generator.next()))
            }
            do {
                _ = try decoder.feed(chunk)
                if !chunk.isEmpty {
                    _ = try decoder.feed(Array(chunk.prefix(chunk.count / 2)))
                }
            } catch {
                // A decode error is allowed; a trap is not.
            }
        }
        var decoder = PCFrameDecoder()
        let truncated = Array(bytes("1500080200040000000000").dropLast())
        #expect(try decoder.feed(truncated).isEmpty)
    }
}

/// Deterministic generator so the random-bytes test is repeatable.
private struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
