use crosspad_core::frame::KeyReport;
use crosspad_core::keys::{
    diff_buttons, diff_keys, hid_from_scan, mac_shortcuts, scan_from_hid, ButtonChange, KeyChange,
    Stroke,
};

fn scan(code: u8, extended: bool) -> Option<Stroke> {
    Some(Stroke::Scan { code, extended })
}

#[test]
fn letters_digits_and_common_keys_follow_microsofts_table() {
    assert_eq!(scan_from_hid(0x04), scan(0x1E, false)); // A
    assert_eq!(scan_from_hid(0x1D), scan(0x2C, false)); // Z
    assert_eq!(scan_from_hid(0x1E), scan(0x02, false)); // 1
    assert_eq!(scan_from_hid(0x27), scan(0x0B, false)); // 0
    assert_eq!(scan_from_hid(0x28), scan(0x1C, false)); // Enter
    assert_eq!(scan_from_hid(0x2C), scan(0x39, false)); // Space
    assert_eq!(scan_from_hid(0x35), scan(0x29, false)); // grave accent
    assert_eq!(scan_from_hid(0x44), scan(0x57, false)); // F11
    assert_eq!(scan_from_hid(0x45), scan(0x58, false)); // F12
    assert_eq!(scan_from_hid(0x64), scan(0x56, false)); // the key beside left Shift on ISO keyboards
}

#[test]
fn navigation_keys_and_keypad_enter_are_extended() {
    for (usage, code) in [
        (0x46, 0x37), // Print Screen
        (0x49, 0x52), // Insert
        (0x4A, 0x47), // Home
        (0x4B, 0x49), // Page Up
        (0x4C, 0x53), // Delete
        (0x4D, 0x4F), // End
        (0x4E, 0x51), // Page Down
        (0x4F, 0x4D), // Right
        (0x50, 0x4B), // Left
        (0x51, 0x50), // Down
        (0x52, 0x48), // Up
        (0x54, 0x35), // keypad /
        (0x58, 0x1C), // keypad Enter
        (0x65, 0x5D), // Application
    ] {
        assert_eq!(scan_from_hid(usage), scan(code, true), "usage {usage:#04x}");
    }
    // The same codes without the flag are the keypad.
    assert_eq!(scan_from_hid(0x5E), scan(0x4D, false)); // keypad 6
    assert_eq!(scan_from_hid(0x62), scan(0x52, false)); // keypad 0
}

#[test]
fn pause_has_no_single_scan_code() {
    assert_eq!(scan_from_hid(0x48), Some(Stroke::Pause));
}

#[test]
fn modifiers_map_left_and_right() {
    assert_eq!(scan_from_hid(0xE0), scan(0x1D, false)); // left Ctrl
    assert_eq!(scan_from_hid(0xE1), scan(0x2A, false)); // left Shift
    assert_eq!(scan_from_hid(0xE2), scan(0x38, false)); // left Alt
    assert_eq!(scan_from_hid(0xE3), scan(0x5B, true)); // left Windows
    assert_eq!(scan_from_hid(0xE4), scan(0x1D, true)); // right Ctrl
    assert_eq!(scan_from_hid(0xE5), scan(0x36, false)); // right Shift
    assert_eq!(scan_from_hid(0xE6), scan(0x38, true)); // right Alt
    assert_eq!(scan_from_hid(0xE7), scan(0x5C, true)); // right Windows
}

#[test]
fn every_usage_from_a_to_application_and_every_modifier_has_a_stroke() {
    for usage in (0x04..=0x65u8).chain(0xE0..=0xE7) {
        assert!(
            scan_from_hid(usage).is_some(),
            "usage {usage:#04x} has no stroke"
        );
    }
    assert_eq!(scan_from_hid(0x00), None);
    assert_eq!(scan_from_hid(0x03), None);
    assert_eq!(scan_from_hid(0x66), None);
}

#[test]
fn no_two_usages_share_a_stroke_except_the_two_backslash_keys() {
    let mut seen = std::collections::HashMap::new();
    for usage in (0x04..=0x65u8).chain(0xE0..=0xE7) {
        if let Some(s) = scan_from_hid(usage) {
            if let Some(other) = seen.insert(s, usage) {
                assert_eq!(
                    (other, usage),
                    (0x31, 0x32),
                    "{other:#04x} and {usage:#04x} collide"
                );
            }
        }
    }
}

#[test]
fn scan_codes_turn_back_into_the_same_usage() {
    for usage in (0x04..=0x65u8).chain(0xE0..=0xE7) {
        if let Some(Stroke::Scan { code, extended }) = scan_from_hid(usage) {
            let back = hid_from_scan(code, extended);
            // US and ISO keyboards send one code for both backslash keys.
            let want = if usage == 0x32 { 0x31 } else { usage };
            assert_eq!(back, Some(want), "usage {usage:#04x}");
        }
    }
    assert_eq!(hid_from_scan(0x7F, false), None);
}

#[test]
fn key_changes_release_before_pressing_and_put_modifiers_around_keys() {
    let none = KeyReport::default();
    let shift_a = KeyReport {
        modifiers: 0x02,
        keys: [0x04, 0, 0, 0, 0, 0],
    };
    assert_eq!(
        diff_keys(&none, &shift_a),
        vec![
            KeyChange {
                usage: 0xE1,
                down: true
            },
            KeyChange {
                usage: 0x04,
                down: true
            }
        ]
    );
    assert_eq!(
        diff_keys(&shift_a, &none),
        vec![
            KeyChange {
                usage: 0x04,
                down: false
            },
            KeyChange {
                usage: 0xE1,
                down: false
            }
        ]
    );
    let b = KeyReport {
        modifiers: 0,
        keys: [0x05, 0, 0, 0, 0, 0],
    };
    assert_eq!(
        diff_keys(&shift_a, &b),
        vec![
            KeyChange {
                usage: 0x04,
                down: false
            },
            KeyChange {
                usage: 0xE1,
                down: false
            },
            KeyChange {
                usage: 0x05,
                down: true
            },
        ]
    );
    assert_eq!(diff_keys(&b, &b), vec![]);
}

#[test]
fn key_order_inside_the_report_does_not_matter() {
    let ab = KeyReport {
        modifiers: 0,
        keys: [0x04, 0x05, 0, 0, 0, 0],
    };
    let ba = KeyReport {
        modifiers: 0,
        keys: [0x05, 0x04, 0, 0, 0, 0],
    };
    assert_eq!(diff_keys(&ab, &ba), vec![]);
}

#[test]
fn rollover_error_codes_change_nothing() {
    // 0x01 means "too many keys"; the keys stay as they were.
    let a = KeyReport {
        modifiers: 0,
        keys: [0x04, 0, 0, 0, 0, 0],
    };
    let overflow = KeyReport {
        modifiers: 0,
        keys: [0x01; 6],
    };
    assert_eq!(diff_keys(&a, &overflow), vec![]);
}

#[test]
fn button_changes() {
    assert_eq!(
        diff_buttons(0, 1),
        vec![ButtonChange {
            button: 1,
            down: true
        }]
    );
    assert_eq!(
        diff_buttons(0b00011, 0b10100),
        vec![
            ButtonChange {
                button: 1,
                down: false
            },
            ButtonChange {
                button: 2,
                down: false
            },
            ButtonChange {
                button: 4,
                down: true
            },
            ButtonChange {
                button: 16,
                down: true
            },
        ]
    );
    // Bits the protocol does not define are ignored.
    assert_eq!(diff_buttons(0, 0b1110_0000), vec![]);
}

#[test]
fn mac_shortcuts_swap_ctrl_and_the_windows_key() {
    // Left Ctrl + C on the PC is Command + C on the Mac; the Windows key becomes Control.
    let ctrl_c = KeyReport {
        modifiers: 0b0000_0001,
        keys: [0x06, 0, 0, 0, 0, 0],
    };
    assert_eq!(mac_shortcuts(ctrl_c).modifiers, 0b0000_1000);
    assert_eq!(
        mac_shortcuts(KeyReport {
            modifiers: 0b0000_1000,
            ..ctrl_c
        })
        .modifiers,
        0b0000_0001
    );
    // Right side, and Shift and Alt untouched.
    assert_eq!(
        mac_shortcuts(KeyReport {
            modifiers: 0b0001_0110,
            ..ctrl_c
        })
        .modifiers,
        0b1000_0110
    );
    assert_eq!(mac_shortcuts(ctrl_c).keys, ctrl_c.keys);
}
