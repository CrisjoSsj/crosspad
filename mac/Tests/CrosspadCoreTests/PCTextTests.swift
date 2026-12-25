import Testing
@testable import CrosspadCore

@Suite("Typing symbols on the PC as text")
struct PCTextTests {
    @Test("Document vectors", arguments: [
        ("(", [0x16, 0x00, 0x01, 0x28]),
        ("ñ", [0x16, 0x00, 0x02, 0xC3, 0xB1]),
        ("€", [0x16, 0x00, 0x03, 0xE2, 0x82, 0xAC]),
    ] as [(String, [UInt8])])
    func vectors(text: String, bytes: [UInt8]) {
        #expect(PCFrame.encode(.text(text)) == bytes)
    }

    @Test("Letters, digits and space that the key itself gives stay as keys", arguments: [
        ("a", 0x04, false), ("A", 0x04, true), ("z", 0x1D, false), ("Z", 0x1D, true),
        ("1", 0x1E, false), ("9", 0x26, false), ("0", 0x27, false), (" ", 0x2C, false), (" ", 0x2C, true),
    ] as [(String, UInt8, Bool)])
    func plainKeys(text: String, usage: UInt8, shift: Bool) {
        #expect(PCText.goesAsKey(text, usage: usage, modifiers: shift ? [.shift] : []))
    }

    @Test("Symbols, accents, Caps Lock, Option and other layouts go as text", arguments: [
        ("(", 0x26, [.shift]), (")", 0x27, [.shift]), ("/", 0x38, []), ("ñ", 0x33, []), ("á", 0x04, []),
        ("A", 0x04, []), ("a", 0x04, [.shift]), ("å", 0x04, [.option]), ("a", 0x04, [.option]),
        ("q", 0x04, []), ("1", 0x59, []), ("ab", 0x04, []), ("", 0x04, []),
    ] as [(String, UInt8, MacModifiers)])
    func symbols(text: String, usage: UInt8, modifiers: MacModifiers) {
        #expect(!PCText.goesAsKey(text, usage: usage, modifiers: modifiers))
    }

    @Test("Text is never cut inside a character's bytes, nor above 256 bytes, and without control characters")
    func chunks() {
        #expect(PCText.chunks("") == [])
        #expect(PCText.chunks("(") == ["("])
        #expect(PCText.chunks("a\u{0}\u{1B}\u{7F}\u{85}b") == ["ab"])
        #expect(PCText.chunks("\n") == [])
        #expect(PCText.chunks(String(repeating: "x", count: 256)) == [String(repeating: "x", count: 256)])
        #expect(PCText.chunks(String(repeating: "x", count: 257)).map(\.utf8.count) == [256, 1])
        #expect(PCText.chunks(String(repeating: "€", count: 86)).map(\.utf8.count) == [255, 3])
    }

    @Test("Only a PC that answers version 2 gets text; other versions end the link")
    func version() {
        for (version, typesText) in [(1, false), (2, true)] as [(UInt16, Bool)] {
            var driver = authDriver()
            let outputs = driver.receive(PCFrame.encode(.welcome(version: version, availability: 1)), now: 1)
            #expect(outputs.contains(.connected))
            #expect(driver.typesText == typesText)
        }
        for version in [0, 3] as [UInt16] {
            var driver = authDriver()
            let outputs = driver.receive(PCFrame.encode(.welcome(version: version, availability: 1)), now: 1)
            #expect(!outputs.contains(.connected))
            #expect(!driver.typesText)
        }
    }

    @Test("Text is sent only while the Mac's cursor is on the PC")
    func onlyWhileRemote() {
        var session = PCSession()
        _ = session.handle(.linksUp, now: 0)
        #expect(session.handle(.macInput(.text("(")), now: 0).isEmpty)
        _ = session.handle(.macPointerPushedEdge(height: 0), now: 0)
        _ = session.handle(.entered(width: 1920), now: 0)
        #expect(session.handle(.macInput(.text("(")), now: 0) == [.send(.text("("))])
        _ = session.handle(.returned(height: 0), now: 0)
        #expect(session.handle(.macInput(.text("(")), now: 0).isEmpty)
    }

    @Test("The PC may not send text to the Mac")
    func neverFromThePC() {
        var decoder = PCFrameDecoder()
        #expect(throws: PCFrameDecoder.DecodeError.unknownType(0x16)) {
            try decoder.feed([0x16, 0x00, 0x01, 0x28])
        }
    }

    private func authDriver() -> PCLinkDriver {
        var driver = PCLinkDriver(
            mode: .authenticate(token: [UInt8](repeating: 1, count: 32)),
            storedMain: PCMainChoice(change: 0, computer: .mac), allowsPCControl: false)
        _ = driver.tlsReady(fingerprint: [UInt8](repeating: 2, count: 32), now: 0)
        return driver
    }
}
