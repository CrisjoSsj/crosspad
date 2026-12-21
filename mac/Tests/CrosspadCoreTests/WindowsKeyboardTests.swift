import Testing
@testable import CrosspadCore

@Suite("Mac keys translated for a Windows PC")
struct WindowsKeyboardTests {
    private func report(_ modifiers: UInt8, _ keys: UInt8...) -> [UInt8] {
        modifiersReport(modifiers, keys)
    }

    private func modifiersReport(_ modifiers: UInt8, _ keys: [UInt8]) -> [UInt8] {
        let padded = keys + Array(repeating: 0, count: 6 - keys.count)
        return [modifiers, 0] + padded
    }

    @Test("Command is Ctrl for app shortcuts, Control stays Control, Option is right Alt")
    func baseModifiers() {
        #expect(WindowsKeyboard.modifierByte(for: [.command]) == 0x01)
        #expect(WindowsKeyboard.modifierByte(for: [.control]) == 0x01)
        #expect(WindowsKeyboard.modifierByte(for: [.option]) == 0x40)
        #expect(WindowsKeyboard.modifierByte(for: [.shift]) == 0x02)
        var keyboard = WindowsKeyboard()
        #expect(keyboard.press(0x06, modifiers: [.command]) == [report(0x01, 0x06)]) // ⌘C → Ctrl+C
        #expect(keyboard.release(0x06, modifiers: [.command]) == [report(0x01)])
        #expect(keyboard.press(0x06, modifiers: [.control]) == [report(0x01, 0x06)])
    }

    @Test("Option+letter stays right Alt plus the key, so AltGr characters stay with the PC layout")
    func optionLetterLeftToLayout() {
        var keyboard = WindowsKeyboard()
        #expect(keyboard.press(0x14, modifiers: [.option]) == [report(0x40, 0x14)]) // ⌥Q
    }

    @Test("⌘Tab becomes Alt+Tab, and Alt stays held after Tab is released until Command is released")
    func commandTabHoldsAlt() {
        var keyboard = WindowsKeyboard()
        _ = keyboard.setModifiers([.command])
        #expect(keyboard.press(0x2B, modifiers: [.command]) == [report(0x04, 0x2B)])
        #expect(keyboard.release(0x2B, modifiers: [.command]) == [report(0x04)])
        #expect(keyboard.press(0x2B, modifiers: [.command]) == [report(0x04, 0x2B)])
        #expect(keyboard.release(0x2B, modifiers: [.command]) == [report(0x04)])
        #expect(keyboard.setModifiers([]) == [report(0x00)])
    }

    @Test("⌘Space is the Windows key, ⌘Q is Alt+F4, ⌘H is Windows+Down")
    func systemShortcuts() {
        var keyboard = WindowsKeyboard()
        #expect(keyboard.press(0x2C, modifiers: [.command]) == [report(0x08)]) // Windows key
        #expect(keyboard.release(0x2C, modifiers: [.command]) == [report(0x01)])
        #expect(keyboard.press(0x14, modifiers: [.command]) == [report(0x04, 0x3D)]) // Alt+F4
        #expect(keyboard.release(0x14, modifiers: [.command]) == [report(0x01)])
        #expect(keyboard.press(0x0B, modifiers: [.command]) == [report(0x08, 0x51)]) // Win+Down
        #expect(keyboard.release(0x0B, modifiers: [.command]) == [report(0x01)])
    }

    @Test("⌘⇧3 is the full Windows screenshot and ⌘⇧4 is the region snip")
    func screenshots() {
        var keyboard = WindowsKeyboard()
        #expect(keyboard.press(0x20, modifiers: [.command, .shift]) == [report(0x08, 0x46)]) // Win+PrtScn
        #expect(keyboard.release(0x20, modifiers: [.command, .shift]) == [report(0x03)])
        #expect(keyboard.press(0x21, modifiers: [.command, .shift]) == [report(0x0A, 0x16)]) // Win+Shift+S
    }

    struct WordMove: Sendable, CustomTestStringConvertible {
        let name: String
        let usage: UInt8
        let modifiers: MacModifiers
        let expectedMods: UInt8
        let expectedKey: UInt8
        var testDescription: String { name }
    }

    @Test("Mac word and line moves become the Windows equivalents", arguments: [
        WordMove(name: "⌥← → Ctrl+←", usage: 0x50, modifiers: .option, expectedMods: 0x01, expectedKey: 0x50),
        WordMove(name: "⌥→ → Ctrl+→", usage: 0x4F, modifiers: .option, expectedMods: 0x01, expectedKey: 0x4F),
        WordMove(name: "⌥⇧← → Ctrl+Shift+←", usage: 0x50, modifiers: [.option, .shift], expectedMods: 0x03, expectedKey: 0x50),
        WordMove(name: "⌥↑ → Ctrl+↑", usage: 0x52, modifiers: .option, expectedMods: 0x01, expectedKey: 0x52),
        WordMove(name: "⌥↓ → Ctrl+↓", usage: 0x51, modifiers: .option, expectedMods: 0x01, expectedKey: 0x51),
        WordMove(name: "⌘← → Home", usage: 0x50, modifiers: .command, expectedMods: 0x00, expectedKey: 0x4A),
        WordMove(name: "⌘→ → End", usage: 0x4F, modifiers: .command, expectedMods: 0x00, expectedKey: 0x4D),
        WordMove(name: "⌘⇧← → Shift+Home", usage: 0x50, modifiers: [.command, .shift], expectedMods: 0x02, expectedKey: 0x4A),
        WordMove(name: "⌘↑ → Ctrl+Home", usage: 0x52, modifiers: .command, expectedMods: 0x01, expectedKey: 0x4A),
        WordMove(name: "⌘↓ → Ctrl+End", usage: 0x51, modifiers: .command, expectedMods: 0x01, expectedKey: 0x4D),
        WordMove(name: "⌥⌫ → Ctrl+Backspace", usage: 0x2A, modifiers: .option, expectedMods: 0x01, expectedKey: 0x2A),
    ])
    func wordAndLineMoves(move: WordMove) {
        var keyboard = WindowsKeyboard()
        #expect(keyboard.press(move.usage, modifiers: move.modifiers) == [report(move.expectedMods, move.expectedKey)])
    }

    @Test("⌘⌫ deletes to the start of the line: Shift+Home, then Backspace")
    func commandBackspace() {
        var keyboard = WindowsKeyboard()
        let reports = keyboard.press(0x2A, modifiers: [.command])
        #expect(reports == [
            report(0x02, 0x4A), // Shift+Home
            report(0x02),
            report(0x00, 0x2A), // Backspace
        ])
        #expect(keyboard.release(0x2A, modifiers: [.command]) == [report(0x01)])
    }

    @Test("Release all clears keys, Alt-Tab hold and modifiers")
    func releaseAll() {
        var keyboard = WindowsKeyboard()
        _ = keyboard.press(0x2B, modifiers: [.command])
        #expect(keyboard.releaseAll() == [HIDKeyboard.releasedReport])
        #expect(keyboard.releaseAll() == [HIDKeyboard.releasedReport])
    }

    @Test("Command down, Tab, Tab, Command up: Alt stays left Alt and the sequence ends empty")
    func commandTabSequence() {
        var keyboard = WindowsKeyboard()
        var reports: [[UInt8]] = []
        reports += keyboard.setModifiers([.command])
        reports += keyboard.press(0x2B, modifiers: [.command])
        reports += keyboard.release(0x2B, modifiers: [.command])
        reports += keyboard.press(0x2B, modifiers: [.command])
        reports += keyboard.release(0x2B, modifiers: [.command])
        reports += keyboard.setModifiers([])
        #expect(reports == [
            report(0x01),
            report(0x04, 0x2B),
            report(0x04),
            report(0x04, 0x2B),
            report(0x04),
            report(0x00),
        ])
        #expect(reports.last == HIDKeyboard.releasedReport)
    }

    @Test("Command+C with Command released before C ends in the empty report")
    func commandReleasedBeforeC() {
        var keyboard = WindowsKeyboard()
        var reports: [[UInt8]] = []
        reports += keyboard.setModifiers([.command])
        reports += keyboard.press(0x06, modifiers: [.command])
        reports += keyboard.setModifiers([])
        reports += keyboard.release(0x06, modifiers: [])
        #expect(reports == [
            report(0x01),
            report(0x01, 0x06),
            report(0x00, 0x06),
            report(0x00),
        ])
        #expect(reports.last == HIDKeyboard.releasedReport)
    }

    @Test("Option+key uses right Alt for the whole press and ends empty")
    func optionKeySequence() {
        var keyboard = WindowsKeyboard()
        var reports: [[UInt8]] = []
        reports += keyboard.setModifiers([.option])
        reports += keyboard.press(0x14, modifiers: [.option])
        reports += keyboard.release(0x14, modifiers: [.option])
        reports += keyboard.setModifiers([])
        #expect(reports == [
            report(0x40),
            report(0x40, 0x14),
            report(0x40),
            report(0x00),
        ])
        #expect(reports.last == HIDKeyboard.releasedReport)
    }

    @Test("Command+Backspace held keeps Backspace down, then the sequence ends empty")
    func commandBackspaceHeldSequence() {
        var keyboard = WindowsKeyboard()
        var reports: [[UInt8]] = []
        reports += keyboard.setModifiers([.command])
        reports += keyboard.press(0x2A, modifiers: [.command])
        reports += keyboard.release(0x2A, modifiers: [.command])
        reports += keyboard.setModifiers([])
        #expect(reports == [
            report(0x01),
            report(0x02, 0x4A),
            report(0x02),
            report(0x00, 0x2A),
            report(0x01),
            report(0x00),
        ])
        #expect(reports.last == HIDKeyboard.releasedReport)
    }
}
