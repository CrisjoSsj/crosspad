/// What a key press produced with the Mac's own keyboard layout.
///
/// Typing sends characters, not key positions, so the tablet writes exactly what the Mac
/// would (`?`, `@`, accents with Option), whatever physical layout Android has selected.
public enum TypedKey: Equatable, Sendable {
    case text(String)
    /// An accent waiting for its letter (Option+E, then E gives é).
    case deadKey
    /// Return, Tab, arrows, function keys…: sent as HID keys.
    case notText

    public static func classify(output: String, deadKeyPending: Bool) -> TypedKey {
        if output.isEmpty {
            return deadKeyPending ? .deadKey : .notText
        }
        let isPrintable = output.unicodeScalars.allSatisfy { scalar in
            // Below space and DEL are control characters; U+F700…U+F8FF are Apple's
            // private-use codes for arrows and function keys.
            scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
        }
        return isPrintable ? .text(output) : .notText
    }

    /// With Command or Control held a key is a shortcut, so it keeps going as a HID key.
    public static func typesText(with modifiers: MacModifiers) -> Bool {
        modifiers.isDisjoint(with: [.command, .control])
    }
}

/// Characters Android's virtual key map cannot inject as text, typed with the tablet's
/// "Español" physical layout instead (`keyboard_layout_spanish.kcm`, key EQUALS).
public enum AndroidSpanishLayout {
    public struct Key: Equatable, Sendable {
        public let usage: UInt8
        public let shift: Bool
    }

    private static let equalsKey: UInt8 = 0x2E

    public static func key(for character: Character) -> Key? {
        switch character {
        case "¡": Key(usage: equalsKey, shift: false)
        case "¿": Key(usage: equalsKey, shift: true)
        default: nil
        }
    }

    /// scrcpy cannot inject ¡ and ¿ as text, so those two go as Spanish keys. A link that
    /// types every character as text sends them as text instead.
    public static func key(for character: Character, typingEveryCharacterAsText: Bool) -> Key? {
        typingEveryCharacterAsText ? nil : key(for: character)
    }
}
