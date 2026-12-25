//! HID usages to set 1 scan codes and back, from Microsoft's keyboard scan code specification.
//!
//! Injecting scan codes instead of virtual keys lets the laptop's own layout decide the
//! characters, the same as a physical keyboard plugged into it.

use crate::frame::KeyReport;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Stroke {
    /// Set 1 make code; `extended` is the 0xE0 prefix.
    Scan { code: u8, extended: bool },
    /// Pause sends E1 1D 45 and cannot be injected as one scan code; use its virtual key.
    Pause,
}

const fn s(code: u8) -> Option<Stroke> {
    Some(Stroke::Scan {
        code,
        extended: false,
    })
}

const fn e(code: u8) -> Option<Stroke> {
    Some(Stroke::Scan {
        code,
        extended: true,
    })
}

/// Usages 0x04 (A) to 0x65 (Application).
#[rustfmt::skip]
const MAIN: [Option<Stroke>; 0x62] = [
    s(0x1E), s(0x30), s(0x2E), s(0x20), s(0x12), s(0x21), s(0x22), s(0x23), // A-H
    s(0x17), s(0x24), s(0x25), s(0x26), s(0x32), s(0x31), s(0x18), s(0x19), // I-P
    s(0x10), s(0x13), s(0x1F), s(0x14), s(0x16), s(0x2F), s(0x11), s(0x2D), // Q-X
    s(0x15), s(0x2C), // Y Z
    s(0x02), s(0x03), s(0x04), s(0x05), s(0x06), s(0x07), s(0x08), s(0x09), s(0x0A), s(0x0B), // 1-0
    s(0x1C), s(0x01), s(0x0E), s(0x0F), s(0x39), // Enter Esc Backspace Tab Space
    s(0x0C), s(0x0D), s(0x1A), s(0x1B), s(0x2B), s(0x2B), // - = [ ] \ non-US #
    s(0x27), s(0x28), s(0x29), s(0x33), s(0x34), s(0x35), s(0x3A), // ; ' ` , . / CapsLock
    s(0x3B), s(0x3C), s(0x3D), s(0x3E), s(0x3F), s(0x40), // F1-F6
    s(0x41), s(0x42), s(0x43), s(0x44), s(0x57), s(0x58), // F7-F12
    e(0x37), s(0x46), Some(Stroke::Pause), // PrintScreen ScrollLock Pause
    e(0x52), e(0x47), e(0x49), e(0x53), e(0x4F), e(0x51), // Insert Home PgUp Delete End PgDn
    e(0x4D), e(0x4B), e(0x50), e(0x48), // Right Left Down Up
    s(0x45), e(0x35), s(0x37), s(0x4A), s(0x4E), e(0x1C), // NumLock KP/ KP* KP- KP+ KPEnter
    s(0x4F), s(0x50), s(0x51), s(0x4B), s(0x4C), s(0x4D), // KP1-KP6
    s(0x47), s(0x48), s(0x49), s(0x52), s(0x53), // KP7 KP8 KP9 KP0 KP.
    s(0x56), e(0x5D), // non-US \ (ISO), Application
];

/// Usages 0xE0 to 0xE7, in the order of the modifier byte's bits.
#[rustfmt::skip]
const MODIFIERS: [Option<Stroke>; 8] = [
    s(0x1D), s(0x2A), s(0x38), e(0x5B), // left Ctrl Shift Alt Windows
    e(0x1D), s(0x36), e(0x38), e(0x5C), // right Ctrl Shift Alt Windows
];

pub fn scan_from_hid(usage: u8) -> Option<Stroke> {
    match usage {
        0x04..=0x65 => MAIN[usize::from(usage - 0x04)],
        0xE0..=0xE7 => MODIFIERS[usize::from(usage - 0xE0)],
        _ => None,
    }
}

/// For the PC as the main computer: what a low-level hook reports, as a HID usage.
/// Both backslash keys send 0x2B, so it becomes the US one (0x31).
pub fn hid_from_scan(code: u8, extended: bool) -> Option<u8> {
    let target = Stroke::Scan { code, extended };
    (0x04..=0x65u8)
        .chain(0xE0..=0xE7)
        .find(|&u| scan_from_hid(u) == Some(target))
}

/// The HID usage of a key as a low-level hook reports it, measured on Windows 11. `None` for keys
/// with no usage and for the ones Windows makes up, such as the left Ctrl before AltGr (0x21D).
pub fn hid_from_hook(vk: u32, scan: u32, extended: bool) -> Option<u8> {
    const SIMULATED: u32 = 0x200;
    const VK_CANCEL: u32 = 0x03; // Ctrl+Pause
    const VK_PAUSE: u32 = 0x13;
    const VK_SNAPSHOT: u32 = 0x2C;
    const VK_NUMLOCK: u32 = 0x90;
    const VK_PACKET: u32 = 0xE7; // text, not a key
    if scan & SIMULATED != 0 {
        return None;
    }
    match vk {
        VK_PACKET => None,
        VK_PAUSE | VK_CANCEL => Some(0x48),
        VK_SNAPSHOT => Some(0x46),
        VK_NUMLOCK => Some(0x53),
        // Right Shift comes marked as extended, which its scan code is not.
        _ => hid_from_scan(u8::try_from(scan).ok()?, extended && scan != 0x36),
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct KeyChange {
    pub usage: u8,
    pub down: bool,
}

/// Keys that are real usages; 0 is empty and 1 to 3 are rollover errors.
fn usages(r: &KeyReport) -> impl Iterator<Item = u8> + '_ {
    r.keys.iter().copied().filter(|&k| k >= 0x04)
}

/// The keyboard had too many keys down to say which; the previous state still holds.
pub fn is_rollover(r: &KeyReport) -> bool {
    r.keys.iter().any(|&k| (0x01..=0x03).contains(&k))
}

/// What to press and release to go from `old` to `new`. Releases come first; modifiers are
/// pressed before keys and released after them, so Shift+A never types a lowercase a.
pub fn diff_keys(old: &KeyReport, new: &KeyReport) -> Vec<KeyChange> {
    if is_rollover(new) {
        return Vec::new();
    }
    let mut out = Vec::new();
    for k in usages(old) {
        if !usages(new).any(|n| n == k) {
            out.push(KeyChange {
                usage: k,
                down: false,
            });
        }
    }
    for bit in 0..8 {
        let m = 1u8 << bit;
        if old.modifiers & m != 0 && new.modifiers & m == 0 {
            out.push(KeyChange {
                usage: 0xE0 + bit,
                down: false,
            });
        }
    }
    for bit in 0..8 {
        let m = 1u8 << bit;
        if old.modifiers & m == 0 && new.modifiers & m != 0 {
            out.push(KeyChange {
                usage: 0xE0 + bit,
                down: true,
            });
        }
    }
    for k in usages(new) {
        if !usages(old).any(|o| o == k) {
            out.push(KeyChange {
                usage: k,
                down: true,
            });
        }
    }
    out
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ButtonChange {
    /// One of 1 left, 2 right, 4 middle, 8 back, 16 forward.
    pub button: u8,
    pub down: bool,
}

pub const BUTTON_MASK: u8 = 0b1_1111;

pub fn diff_buttons(old: u8, new: u8) -> Vec<ButtonChange> {
    let (old, new) = (old & BUTTON_MASK, new & BUTTON_MASK);
    let mut out = Vec::new();
    for down in [false, true] {
        for bit in 0..5 {
            let b = 1u8 << bit;
            if (old & b != 0) != (new & b != 0) && (new & b != 0) == down {
                out.push(ButtonChange { button: b, down });
            }
        }
    }
    out
}

/// The PC's default mode towards a Mac: Ctrl becomes Command and the Windows key becomes
/// Control, so Ctrl+C still copies.
pub fn mac_shortcuts(r: KeyReport) -> KeyReport {
    let m = r.modifiers;
    let ctrl = m & 0b0001_0001;
    let gui = m & 0b1000_1000;
    KeyReport {
        modifiers: (m & !0b1001_1001) | (ctrl << 3) | (gui >> 3),
        keys: r.keys,
    }
}
