import Testing
@testable import CrosspadCore

@Suite("Mac key codes to HID usages")
struct MacKeyMapTests {
    @Test("Letters, digits and editing keys map to their HID usages", arguments: [
        (UInt16(0x00), UInt8(0x04)), // A
        (0x06, 0x1D), // Z
        (0x12, 0x1E), // 1
        (0x1D, 0x27), // 0
        (0x24, 0x28), // Return
        (0x30, 0x2B), // Tab
        (0x31, 0x2C), // Space
        (0x33, 0x2A), // Delete (backspace)
        (0x35, 0x29), // Escape
        (0x75, 0x4C), // Forward delete
        (0x7B, 0x50), // Left arrow
        (0x7E, 0x52), // Up arrow
        (0x7A, 0x3A), // F1
        (0x6F, 0x45), // F12
    ])
    func mapsKey(keyCode: UInt16, usage: UInt8) {
        #expect(MacKeyMap.usage(forKeyCode: keyCode, isISO: false) == usage)
    }

    @Test("On ANSI keyboards the key left of 1 is Grave and § is the non-US key")
    func ansiGrave() {
        #expect(MacKeyMap.usage(forKeyCode: 0x32, isISO: false) == 0x35)
        #expect(MacKeyMap.usage(forKeyCode: 0x0A, isISO: false) == 0x64)
    }

    @Test("On ISO keyboards macOS swaps those two codes, so the mapping swaps them back")
    func isoSwap() {
        #expect(MacKeyMap.usage(forKeyCode: 0x0A, isISO: true) == 0x35)
        #expect(MacKeyMap.usage(forKeyCode: 0x32, isISO: true) == 0x64)
    }

    @Test("Modifier keys and unknown codes have no key usage")
    func noUsage() {
        #expect(MacKeyMap.usage(forKeyCode: 0x37, isISO: false) == nil) // Command
        #expect(MacKeyMap.usage(forKeyCode: 0x38, isISO: false) == nil) // Shift
        #expect(MacKeyMap.usage(forKeyCode: 0xFF, isISO: false) == nil)
    }
}

@Suite("HID keyboard reports")
struct HIDKeyboardTests {
    @Test("In Mac mode Command and Control are Ctrl, so app shortcuts mean what they mean on the Mac")
    func macModeBase() {
        #expect(HIDKeyboard.modifierByte(for: [.command]) == 0x01)
        #expect(HIDKeyboard.modifierByte(for: [.control]) == 0x01)
        #expect(HIDKeyboard.modifierByte(for: [.command, .control]) == 0x01)
    }

    @Test("In Task mode Command is the Xiaomi Task key (Meta) and Control is Ctrl")
    func taskModeBase() {
        #expect(HIDKeyboard.modifierByte(for: [.command], mode: .task) == 0x08)
        #expect(HIDKeyboard.modifierByte(for: [.control], mode: .task) == 0x01)
    }

    @Test("Mac mode: text and app shortcuts go as Ctrl (copy, select all, close tab)", arguments: [
        UInt8(0x06), // C: copy, not HyperOS's Calculator
        0x04, // A: select all, not HyperOS's screenshot
        0x19, // V
        0x1D, // Z
        0x1A, // W: close tab, as in a Mac browser
    ])
    func macModeAppShortcuts(usage: UInt8) {
        var keyboard = HIDKeyboard()
        #expect(keyboard.press(usage, modifiers: [.command]) == [0x01, 0, usage, 0, 0, 0, 0, 0])
    }

    struct SystemShortcut: Sendable, CustomTestStringConvertible {
        let name: String
        let usage: UInt8
        let modifiers: MacModifiers
        let expected: [UInt8]
        var testDescription: String { name }
    }

    @Test("Mac mode: Mac system shortcuts become their HyperOS equivalents", arguments: [
        SystemShortcut(name: "⌘Tab -> recents", usage: 0x2B, modifiers: .command, expected: [0x08, 0, 0x2B, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "⌘⇧Tab keeps Shift", usage: 0x2B, modifiers: [.command, .shift], expected: [0x0A, 0, 0x2B, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "⌘H -> home (Task+D)", usage: 0x0B, modifiers: .command, expected: [0x08, 0, 0x07, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "⌘Q -> close app (Task+W)", usage: 0x14, modifiers: .command, expected: [0x08, 0, 0x1A, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "⌃⌘Q -> lock (Task+L)", usage: 0x14, modifiers: [.command, .control], expected: [0x08, 0, 0x0F, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "⌘⇧3 -> full screenshot (Task+A)", usage: 0x20, modifiers: [.command, .shift], expected: [0x08, 0, 0x04, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "⌘⇧4 -> partial screenshot", usage: 0x21, modifiers: [.command, .shift], expected: [0x0A, 0, 0x04, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "⌘⇧5 -> partial screenshot", usage: 0x22, modifiers: [.command, .shift], expected: [0x0A, 0, 0x04, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "fn+N -> notifications (Task+N)", usage: 0x11, modifiers: .function, expected: [0x08, 0, 0x11, 0, 0, 0, 0, 0]),
        SystemShortcut(name: "fn+C -> control center (Task+M)", usage: 0x06, modifiers: .function, expected: [0x08, 0, 0x10, 0, 0, 0, 0, 0]),
    ])
    func macModeSystemShortcuts(shortcut: SystemShortcut) {
        var keyboard = HIDKeyboard()
        #expect(keyboard.press(shortcut.usage, modifiers: shortcut.modifiers) == shortcut.expected)
    }

    @Test("⌘3 without Shift stays an app shortcut (Ctrl+3)")
    func commandDigitWithoutShift() {
        var keyboard = HIDKeyboard()
        #expect(keyboard.press(0x20, modifiers: [.command]) == [0x01, 0, 0x20, 0, 0, 0, 0, 0])
    }

    @Test("Releasing a translated key releases what was sent and goes back to the plain modifiers")
    func translatedRelease() {
        var keyboard = HIDKeyboard()
        _ = keyboard.press(0x0B, modifiers: [.command])
        #expect(keyboard.release(0x0B, modifiers: [.command]) == [0x01, 0, 0, 0, 0, 0, 0, 0])
    }

    @Test("Fn alone on arrows or letters outside the table changes nothing")
    func functionWithoutShortcut() {
        var keyboard = HIDKeyboard()
        #expect(keyboard.press(0x50, modifiers: [.function]) == [0x00, 0, 0x50, 0, 0, 0, 0, 0])
    }

    @Test("Task mode sends Command as Task for every key, as HyperOS lists them")
    func taskModeRaw() {
        var keyboard = HIDKeyboard(mode: .task)
        #expect(keyboard.press(0x06, modifiers: [.command]) == [0x08, 0, 0x06, 0, 0, 0, 0, 0])
    }

    @Test("Shift and Option become Left Shift and Left Alt")
    func shiftAndOption() {
        #expect(HIDKeyboard.modifierByte(for: [.shift]) == 0x02)
        #expect(HIDKeyboard.modifierByte(for: [.option]) == 0x04)
        #expect(HIDKeyboard.modifierByte(for: [.shift, .option, .command]) == 0x07)
    }

    @Test("A pressed key fills the first key slot after the modifier and reserved bytes")
    func singleKey() {
        var keyboard = HIDKeyboard()
        #expect(keyboard.press(0x04, modifiers: [.shift]) == [0x02, 0, 0x04, 0, 0, 0, 0, 0])
    }

    @Test("Releasing a key keeps the others in press order")
    func releaseKeepsOrder() {
        var keyboard = HIDKeyboard()
        _ = keyboard.press(0x04, modifiers: [])
        _ = keyboard.press(0x05, modifiers: [])
        #expect(keyboard.release(0x04, modifiers: []) == [0, 0, 0x05, 0, 0, 0, 0, 0])
    }

    @Test("Auto-repeat of a held key does not add it twice")
    func repeatIsIgnored() {
        var keyboard = HIDKeyboard()
        _ = keyboard.press(0x04, modifiers: [])
        #expect(keyboard.press(0x04, modifiers: []) == [0, 0, 0x04, 0, 0, 0, 0, 0])
    }

    @Test("Only six keys fit; a seventh is dropped instead of corrupting the report")
    func sixKeyRollover() {
        var keyboard = HIDKeyboard()
        for usage in UInt8(0x04)...0x09 {
            _ = keyboard.press(usage, modifiers: [])
        }
        #expect(keyboard.press(0x0A, modifiers: []) == [0, 0, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09])
    }

    @Test("Changing modifiers alone updates the modifier byte and keeps held keys")
    func modifiersOnly() {
        var keyboard = HIDKeyboard()
        _ = keyboard.press(0x06, modifiers: [])
        #expect(keyboard.setModifiers([.command]) == [0x01, 0, 0x06, 0, 0, 0, 0, 0])
    }

    @Test("Release all clears keys and modifiers so nothing stays stuck on the tablet")
    func releaseAll() {
        var keyboard = HIDKeyboard()
        _ = keyboard.press(0x04, modifiers: [.shift])
        #expect(keyboard.releaseAll() == HIDKeyboard.releasedReport)
        #expect(HIDKeyboard.releasedReport == [0, 0, 0, 0, 0, 0, 0, 0])
    }

    @Test("The descriptor is scrcpy's 8-byte boot keyboard")
    func descriptor() {
        #expect(HIDKeyboard.reportDescriptor.count == 63)
        #expect(HIDKeyboard.reportDescriptor.prefix(4) == [0x05, 0x01, 0x09, 0x06])
        #expect(HIDKeyboard.reportDescriptor.last == 0xC0)
    }
}
