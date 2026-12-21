/// Mac modifier keys, independent of CoreGraphics so the mapping stays testable.
public struct MacModifiers: OptionSet, Sendable, Equatable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let shift = MacModifiers(rawValue: 1 << 0)
    public static let control = MacModifiers(rawValue: 1 << 1)
    public static let option = MacModifiers(rawValue: 1 << 2)
    public static let command = MacModifiers(rawValue: 1 << 3)
    /// The fn/Globe key.
    public static let function = MacModifiers(rawValue: 1 << 4)
}

/// How the Mac Command key behaves on the tablet.
public enum CommandRole: String, CaseIterable, Sendable {
    /// As on the Mac: app shortcuts (⌘C, ⌘V, ⌘A, ⌘W…) go as Ctrl, and the Mac's system
    /// shortcuts (⌘Tab, ⌘H, ⌘Q, ⌘⇧3, fn+N…) become their HyperOS equivalents.
    case mac
    /// Command is the Xiaomi Task key (Meta) for every key, as HyperOS lists its shortcuts.
    case task
}

/// Boot keyboard with 6-key rollover: [modifiers, reserved, key1...key6].
/// Same descriptor as scrcpy's `hid_keyboard.c` (usages 0x00...0x65).
public struct HIDKeyboard: Sendable {
    public static let reportDescriptor: [UInt8] = [
        0x05, 0x01, 0x09, 0x06, 0xA1, 0x01,
        0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
        0x75, 0x08, 0x95, 0x01, 0x81, 0x01,
        0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x75, 0x01, 0x95, 0x05, 0x91, 0x02,
        0x75, 0x03, 0x95, 0x01, 0x91, 0x01,
        0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x15, 0x00, 0x25, 0x65, 0x75, 0x08, 0x95, 0x06, 0x81, 0x00,
        0xC0,
    ]

    /// No keys and no modifiers: sent when control returns to the Mac so nothing stays held.
    public static let releasedReport: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]

    private static let maxKeys = 6
    private static let leftControl: UInt8 = 1 << 0
    private static let leftShift: UInt8 = 1 << 1
    private static let leftAlt: UInt8 = 1 << 2
    /// Left GUI, which Android reads as Meta: the Task key (shown as ⌘) on Xiaomi keyboards.
    private static let leftMeta: UInt8 = 1 << 3

    public let mode: CommandRole
    /// Each held Mac key with the HID usage it was sent as.
    private var pressed: [(mac: UInt8, hid: UInt8)] = []
    private var modifiers: MacModifiers = []
    /// While a translated shortcut's key is held, the modifiers that shortcut needs.
    private var shortcutModifiers: (mac: UInt8, byte: UInt8)?

    public init(mode: CommandRole = .mac) {
        self.mode = mode
    }

    /// Modifiers for keys that are not translated shortcuts.
    public static func modifierByte(for modifiers: MacModifiers, mode: CommandRole = .mac) -> UInt8 {
        var byte: UInt8 = 0
        if modifiers.contains(.command) { byte |= mode == .mac ? leftControl : leftMeta }
        if modifiers.contains(.control) { byte |= leftControl }
        if modifiers.contains(.shift) { byte |= leftShift }
        if modifiers.contains(.option) { byte |= leftAlt }
        return byte
    }

    public mutating func press(_ usage: UInt8, modifiers: MacModifiers) -> [UInt8] {
        self.modifiers = modifiers
        let shortcut = mode == .mac ? Self.hyperOSShortcut(for: usage, modifiers: modifiers) : nil
        if !pressed.contains(where: { $0.mac == usage }), pressed.count < Self.maxKeys {
            pressed.append((usage, shortcut?.usage ?? usage))
        }
        shortcutModifiers = shortcut.map { (usage, $0.modifiers) }
        return report
    }

    public mutating func release(_ usage: UInt8, modifiers: MacModifiers) -> [UInt8] {
        self.modifiers = modifiers
        pressed.removeAll { $0.mac == usage }
        if shortcutModifiers?.mac == usage {
            shortcutModifiers = nil
        }
        return report
    }

    public mutating func setModifiers(_ modifiers: MacModifiers) -> [UInt8] {
        self.modifiers = modifiers
        shortcutModifiers = nil
        return report
    }

    public mutating func releaseAll() -> [UInt8] {
        pressed = []
        modifiers = []
        shortcutModifiers = nil
        return report
    }

    private var report: [UInt8] {
        let keys = pressed.map(\.hid) + Array(repeating: 0, count: Self.maxKeys - pressed.count)
        return [shortcutModifiers?.byte ?? Self.modifierByte(for: modifiers, mode: mode), 0] + keys
    }

    /// Mac system shortcuts mapped to the HyperOS Task-key shortcut that does the same thing.
    private static func hyperOSShortcut(for usage: UInt8, modifiers: MacModifiers) -> (usage: UInt8, modifiers: UInt8)? {
        let shift = modifiers.contains(.shift)
        if modifiers.contains(.command) {
            switch usage {
            case 0x2B: return (0x2B, leftMeta | (shift ? leftShift : 0)) // ⌘Tab: recent apps
            case 0x0B: return (0x07, leftMeta) // ⌘H: home (Task+D)
            case 0x14: return modifiers.contains(.control) ? (0x0F, leftMeta) : (0x1A, leftMeta) // ⌃⌘Q lock, ⌘Q close
            case 0x20 where shift: return (0x04, leftMeta) // ⌘⇧3: full screenshot (Task+A)
            case 0x21 where shift, 0x22 where shift: return (0x04, leftMeta | leftShift) // ⌘⇧4/5: partial
            default: return nil
            }
        }
        if modifiers.contains(.function) {
            switch usage {
            case 0x11: return (0x11, leftMeta) // fn+N: notifications (Task+N)
            case 0x06: return (0x10, leftMeta) // fn+C: control center (Task+M)
            default: return nil
            }
        }
        return nil
    }
}

/// macOS virtual key codes (HIToolbox `kVK_*`) to USB HID keyboard usages, by physical position.
public enum MacKeyMap {
    private static let kVKISOSection: UInt16 = 0x0A
    private static let kVKANSIGrave: UInt16 = 0x32
    private static let hidGrave: UInt8 = 0x35
    private static let hidNonUSBackslash: UInt8 = 0x64

    public static func usage(forKeyCode keyCode: UInt16, isISO: Bool) -> UInt8? {
        // Apple ISO keyboards report the key left of 1 as kVK_ISO_Section and the key
        // left of Z as kVK_ANSI_Grave, the reverse of their PC positions.
        switch keyCode {
        case kVKISOSection: return isISO ? hidGrave : hidNonUSBackslash
        case kVKANSIGrave: return isISO ? hidNonUSBackslash : hidGrave
        case 0x39: return 0x39 // Caps Lock
        default: return table[keyCode]
        }
    }

    /// Reverse of `usage(forKeyCode:isISO:)`, including the ISO swap and the modifier keys.
    public static func keyCode(forUsage usage: UInt8, isISO: Bool) -> UInt16? {
        switch usage {
        case hidGrave: return isISO ? kVKISOSection : kVKANSIGrave
        case hidNonUSBackslash: return isISO ? kVKANSIGrave : kVKISOSection
        case 0x39: return 0x39
        case 0xE0: return 0x3B // Left Control
        case 0xE1: return 0x38 // Left Shift
        case 0xE2: return 0x3A // Left Option
        case 0xE3: return 0x37 // Left Command
        case 0xE4: return 0x3E // Right Control
        case 0xE5: return 0x3C // Right Shift
        case 0xE6: return 0x3D // Right Option
        case 0xE7: return 0x36 // Right Command
        default: return reverse[usage]
        }
    }

    /// HID boot-keyboard modifier bits to the Mac modifier set.
    public static func modifierFlags(fromHID byte: UInt8) -> MacModifiers {
        var modifiers: MacModifiers = []
        if byte & 0x11 != 0 { modifiers.insert(.control) }
        if byte & 0x22 != 0 { modifiers.insert(.shift) }
        if byte & 0x44 != 0 { modifiers.insert(.option) }
        if byte & 0x88 != 0 { modifiers.insert(.command) }
        return modifiers
    }

    private static let reverse: [UInt8: UInt16] = {
        var map: [UInt8: UInt16] = [:]
        for (keyCode, usage) in table {
            map[usage] = keyCode
        }
        return map
    }()

    private static let table: [UInt16: UInt8] = [
        0x00: 0x04, 0x01: 0x16, 0x02: 0x07, 0x03: 0x09, 0x04: 0x0B, 0x05: 0x0A, 0x06: 0x1D, 0x07: 0x1B,
        0x08: 0x06, 0x09: 0x19, 0x0B: 0x05, 0x0C: 0x14, 0x0D: 0x1A, 0x0E: 0x08, 0x0F: 0x15, 0x10: 0x1C,
        0x11: 0x17, 0x12: 0x1E, 0x13: 0x1F, 0x14: 0x20, 0x15: 0x21, 0x16: 0x23, 0x17: 0x22, 0x18: 0x2E,
        0x19: 0x26, 0x1A: 0x24, 0x1B: 0x2D, 0x1C: 0x25, 0x1D: 0x27, 0x1E: 0x30, 0x1F: 0x12, 0x20: 0x18,
        0x21: 0x2F, 0x22: 0x0C, 0x23: 0x13, 0x24: 0x28, 0x25: 0x0F, 0x26: 0x0D, 0x27: 0x34, 0x28: 0x0E,
        0x29: 0x33, 0x2A: 0x31, 0x2B: 0x36, 0x2C: 0x38, 0x2D: 0x11, 0x2E: 0x10, 0x2F: 0x37, 0x30: 0x2B,
        0x31: 0x2C, 0x33: 0x2A, 0x35: 0x29,
        // Keypad
        0x41: 0x63, 0x43: 0x55, 0x45: 0x57, 0x47: 0x53, 0x4B: 0x54, 0x4C: 0x58, 0x4E: 0x56,
        0x52: 0x62, 0x53: 0x59, 0x54: 0x5A, 0x55: 0x5B, 0x56: 0x5C, 0x57: 0x5D, 0x58: 0x5E, 0x59: 0x5F,
        0x5B: 0x60, 0x5C: 0x61,
        // Function and navigation keys
        0x7A: 0x3A, 0x78: 0x3B, 0x63: 0x3C, 0x76: 0x3D, 0x60: 0x3E, 0x61: 0x3F, 0x62: 0x40, 0x64: 0x41,
        0x65: 0x42, 0x6D: 0x43, 0x67: 0x44, 0x6F: 0x45, 0x72: 0x49, 0x73: 0x4A, 0x74: 0x4B, 0x75: 0x4C,
        0x77: 0x4D, 0x79: 0x4E, 0x7C: 0x4F, 0x7B: 0x50, 0x7D: 0x51, 0x7E: 0x52, 0x6E: 0x65,
    ]
}
