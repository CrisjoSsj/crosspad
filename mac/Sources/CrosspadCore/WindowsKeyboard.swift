/// Translates Mac keys into HID reports a Windows PC understands.
/// Command is Ctrl for app shortcuts; Mac system shortcuts become their Windows equivalents.
public struct WindowsKeyboard: Sendable {
    private static let maxKeys = 6
    private static let leftControl: UInt8 = 1 << 0
    private static let leftShift: UInt8 = 1 << 1
    private static let leftAlt: UInt8 = 1 << 2
    private static let leftMeta: UInt8 = 1 << 3
    /// Right Alt is AltGr: Spanish layouts need it for @, #, brackets and braces.
    private static let rightAlt: UInt8 = 1 << 6

    private var pressed: [(mac: UInt8, hid: UInt8)] = []
    private var modifiers: MacModifiers = []
    /// While a translated shortcut's key is held, the modifiers that shortcut needs.
    private var shortcutModifiers: (mac: UInt8, byte: UInt8)?
    /// After ⌘Tab, Alt stays down until Command is released, so Tab can be pressed again.
    private var altHeldForTab = false
    /// ⌘Space holds the Windows key until Space is released.
    private var windowsKeyHeldForSpace = false

    public init() {}

    /// Command and Control are Ctrl; Option is right Alt (AltGr); Shift is Shift.
    public static func modifierByte(for modifiers: MacModifiers) -> UInt8 {
        var byte: UInt8 = 0
        if modifiers.contains(.command) { byte |= leftControl }
        if modifiers.contains(.control) { byte |= leftControl }
        if modifiers.contains(.shift) { byte |= leftShift }
        if modifiers.contains(.option) { byte |= rightAlt }
        return byte
    }

    public mutating func press(_ usage: UInt8, modifiers: MacModifiers) -> [[UInt8]] {
        self.modifiers = modifiers
        if usage == 0x2A, modifiers.contains(.command), !modifiers.contains(.option) {
            return pressCommandBackspace()
        }
        let shortcut = Self.shortcut(for: usage, modifiers: modifiers)
        if !pressed.contains(where: { $0.mac == usage }), pressed.count < Self.maxKeys {
            if let hid = shortcut?.usage {
                pressed.append((usage, hid))
            } else if shortcut == nil {
                pressed.append((usage, usage))
            }
        }
        shortcutModifiers = shortcut.map { (usage, $0.modifiers) }
        if usage == 0x2B, modifiers.contains(.command) { altHeldForTab = true }
        if usage == 0x2C, modifiers.contains(.command) { windowsKeyHeldForSpace = true }
        return [report]
    }

    public mutating func release(_ usage: UInt8, modifiers: MacModifiers) -> [[UInt8]] {
        self.modifiers = modifiers
        pressed.removeAll { $0.mac == usage }
        if shortcutModifiers?.mac == usage {
            shortcutModifiers = nil
        }
        if usage == 0x2C { windowsKeyHeldForSpace = false }
        return [report]
    }

    public mutating func setModifiers(_ modifiers: MacModifiers) -> [[UInt8]] {
        self.modifiers = modifiers
        shortcutModifiers = nil
        if !modifiers.contains(.command) {
            altHeldForTab = false
            windowsKeyHeldForSpace = false
        }
        return [report]
    }

    public mutating func releaseAll() -> [[UInt8]] {
        pressed = []
        modifiers = []
        shortcutModifiers = nil
        altHeldForTab = false
        windowsKeyHeldForSpace = false
        return [report]
    }

    private mutating func pressCommandBackspace() -> [[UInt8]] {
        shortcutModifiers = nil
        // Select to the start of the line, then delete: Windows has no single ⌘⌫.
        let select = Self.pack(modifiers: Self.leftShift, keys: [0x4A])
        let selected = Self.pack(modifiers: Self.leftShift, keys: [])
        let delete = Self.pack(modifiers: 0, keys: [0x2A])
        pressed.removeAll { $0.mac == 0x2A }
        pressed.append((0x2A, 0x2A))
        return [select, selected, delete]
    }

    private var report: [UInt8] {
        Self.pack(modifiers: currentModifierByte, keys: pressed.map(\.hid))
    }

    private var currentModifierByte: UInt8 {
        if windowsKeyHeldForSpace { return Self.leftMeta }
        if let shortcutModifiers { return shortcutModifiers.byte }
        if altHeldForTab {
            var byte = Self.leftAlt
            if modifiers.contains(.shift) { byte |= Self.leftShift }
            return byte
        }
        return Self.modifierByte(for: modifiers)
    }

    private static func pack(modifiers: UInt8, keys: [UInt8]) -> [UInt8] {
        let padded = keys + Array(repeating: 0, count: max(0, maxKeys - keys.count))
        return [modifiers, 0] + Array(padded.prefix(maxKeys))
    }

    /// Mac system shortcuts and word/line moves mapped to the Windows keys that do the same thing.
    private static func shortcut(for usage: UInt8, modifiers: MacModifiers) -> (usage: UInt8?, modifiers: UInt8)? {
        let shift = modifiers.contains(.shift)
        if modifiers.contains(.command) {
            switch usage {
            case 0x2B: return (0x2B, leftAlt | (shift ? leftShift : 0)) // ⌘Tab → Alt+Tab
            case 0x2C: return (nil, leftMeta) // ⌘Space → Windows key
            case 0x14: return (0x3D, leftAlt) // ⌘Q → Alt+F4
            case 0x0B: return (0x51, leftMeta) // ⌘H → Win+Down
            case 0x20 where shift: return (0x46, leftMeta) // ⌘⇧3 → Win+PrtScn
            case 0x21 where shift: return (0x16, leftMeta | leftShift) // ⌘⇧4 → Win+Shift+S
            case 0x50: return (0x4A, shift ? leftShift : 0) // ⌘← → Home
            case 0x4F: return (0x4D, shift ? leftShift : 0) // ⌘→ → End
            case 0x52: return (0x4A, leftControl | (shift ? leftShift : 0)) // ⌘↑ → Ctrl+Home
            case 0x51: return (0x4D, leftControl | (shift ? leftShift : 0)) // ⌘↓ → Ctrl+End
            default: break
            }
        }
        if modifiers.contains(.option) {
            switch usage {
            case 0x50, 0x4F, 0x52, 0x51, 0x2A:
                return (usage, leftControl | (shift ? leftShift : 0))
            default: break
            }
        }
        return nil
    }
}
