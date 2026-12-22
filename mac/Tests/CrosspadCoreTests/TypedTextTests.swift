import Testing
@testable import CrosspadCore

@Suite("Typing with the Mac's own keyboard layout")
struct TypedTextTests {
    @Test("Inject text is type 1, a 4-byte big-endian UTF-8 length, then the bytes")
    func injectTextMessage() {
        #expect(ScrcpyControl.injectText("é") == [1, 0, 0, 0, 2, 0xC3, 0xA9])
        #expect(ScrcpyControl.injectText("?") == [1, 0, 0, 0, 1, 0x3F])
    }

    @Test("Printable output from the Mac layout is typed as text", arguments: ["?", "a", "A", "é", "ñ", " ", "@"])
    func printableIsText(output: String) {
        #expect(TypedKey.classify(output: output, deadKeyPending: false) == .text(output))
    }

    @Test("No output while a dead key waits (Option+E before the vowel) is a pending accent")
    func deadKey() {
        #expect(TypedKey.classify(output: "", deadKeyPending: true) == .deadKey)
    }

    @Test("Control characters and Apple's function-key characters are not text", arguments: [
        "\r", "\t", "\u{8}", "\u{1B}", "\u{7F}", "\u{F700}", "\u{F728}", "",
    ])
    func specialKeysAreNotText(output: String) {
        #expect(TypedKey.classify(output: output, deadKeyPending: false) == .notText)
    }

    @Test("Command or Control turn a key into a shortcut instead of text")
    func shortcutsSkipText() {
        #expect(TypedKey.typesText(with: []))
        #expect(TypedKey.typesText(with: [.shift, .option]))
        #expect(!TypedKey.typesText(with: [.command]))
        #expect(!TypedKey.typesText(with: [.control, .shift]))
    }

    @Test("¡ and ¿ use the tablet's Spanish layout key, since Android cannot inject them as text")
    func spanishFallback() {
        #expect(AndroidSpanishLayout.key(for: "¡") == AndroidSpanishLayout.Key(usage: 0x2E, shift: false))
        #expect(AndroidSpanishLayout.key(for: "¿") == AndroidSpanishLayout.Key(usage: 0x2E, shift: true))
        #expect(AndroidSpanishLayout.key(for: "?") == nil)
    }

    @Test("A link that types every character as text does not remap ¡ and ¿ to Spanish keys")
    func everyCharacterAsText() {
        #expect(AndroidSpanishLayout.key(for: "¡", typingEveryCharacterAsText: true) == nil)
        #expect(AndroidSpanishLayout.key(for: "¿", typingEveryCharacterAsText: true) == nil)
        #expect(AndroidSpanishLayout.key(for: "¡", typingEveryCharacterAsText: false)
            == AndroidSpanishLayout.Key(usage: 0x2E, shift: false))
        #expect(AndroidSpanishLayout.key(for: "ñ", typingEveryCharacterAsText: true) == nil)
    }
}
