/// What a key press sends to the PC: the key itself, or the character the Mac's layout gives.
///
/// The PC reads a key with its own layout, so Shift+9 is `(` on an ABC Mac and `)` on a Latin
/// American laptop. Letters, digits and space stay as keys: they can be held, and programs that
/// look at keys and not at text still work.
public enum PCText {
    public static let maxBytes = 256

    /// True when the key gives this same character on the QWERTY layouts both computers use.
    public static func goesAsKey(_ text: String, usage: UInt8, modifiers: MacModifiers) -> Bool {
        guard modifiers.isDisjoint(with: [.option, .command, .control]) else { return false }
        let shift = modifiers.contains(.shift)
        switch usage {
        case 0x04...0x1D:
            let letter = String(UnicodeScalar((shift ? 0x41 : 0x61) + (usage - 0x04)))
            return text == letter
        case 0x1E...0x27:
            return !shift && text == String((Int(usage) - 0x1E + 1) % 10)
        case 0x2C:
            return text == " "
        default:
            return false
        }
    }

    /// Pieces that fit one TEXT frame. Control characters are dropped: the PC refuses them.
    public static func chunks(_ text: String) -> [String] {
        var chunks: [String] = []
        var current = ""
        for scalar in text.unicodeScalars where scalar.properties.generalCategory != .control {
            let piece = String(scalar)
            if current.utf8.count + piece.utf8.count > maxBytes {
                chunks.append(current)
                current = ""
            }
            current.unicodeScalars.append(scalar)
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}
