//! What the hooks do with each event: let it through here, or keep it for the Mac.

use crosspad_core::capture::{Capture, Seen, SysKey};
use crosspad_core::frame::{Edge, KeyReport};
use crosspad_core::geometry::{Desktop, Point, Rect};
use crosspad_core::pc::Input;

const Q: (u32, u32, bool) = (0x51, 0x10, false);
const A: (u32, u32, bool) = (0x41, 0x1E, false);
const SHIFT: (u32, u32, bool) = (0xA0, 0x2A, false);
const CTRL: (u32, u32, bool) = (0xA2, 0x1D, false);
const ALT: (u32, u32, bool) = (0xA4, 0x38, false);
const ALT_GR: (u32, u32, bool) = (0xA5, 0x38, true);
/// The left Ctrl nobody pressed, as Windows 11 reports it before AltGr.
const FALSE_CTRL: (u32, u32, bool) = (0xA2, 0x21D, false);
const ESC: (u32, u32, bool) = (0x1B, 0x01, false);

struct H {
    c: Capture,
    now: u32,
}

impl H {
    fn here() -> H {
        let mut c = Capture::new(Desktop::new(vec![Rect::new(0, 0, 1920, 1080)]), 0);
        c.set_edge(Some(Edge::Left));
        H { c, now: 10_000 }
    }
    fn on_the_mac() -> H {
        let mut h = H::here();
        h.c.set_remote(true);
        h
    }
    fn key(&mut self, k: (u32, u32, bool), down: bool) -> Seen {
        self.now += 5;
        let key = SysKey {
            vk: k.0,
            scan: k.1,
            extended: k.2,
        };
        self.c.key(key, down, self.now)
    }
    fn mv(&mut self, from: (i32, i32), to: (i32, i32)) -> Seen {
        self.now += 5;
        self.c
            .moved(Point::new(from.0, from.1), Point::new(to.0, to.1), self.now)
    }
}

fn through() -> Seen {
    Seen {
        swallow: false,
        inputs: vec![],
    }
}

fn kept(inputs: Vec<Input>) -> Seen {
    Seen {
        swallow: true,
        inputs,
    }
}

fn keys(modifiers: u8, held: &[u8]) -> Input {
    let mut keys = [0; 6];
    keys[..held.len()].copy_from_slice(held);
    Input::LocalKeys(KeyReport { modifiers, keys })
}

#[test]
fn at_home_everything_passes_and_nothing_is_reported() {
    let mut h = H::here();
    assert_eq!(h.mv((900, 500), (910, 500)), through());
    assert_eq!(h.key(A, true), through());
    assert_eq!(h.key(A, false), through());
    assert_eq!(h.c.button(1, true), through());
    assert_eq!(h.c.button(1, false), through());
    assert_eq!(h.c.wheel(120, 0), through());
}

#[test]
fn pushing_past_the_edge_that_faces_the_mac_leaves_at_that_height() {
    let mut h = H::here();
    let seen = h.mv((0, 0), (-3, 0));
    assert_eq!(seen.inputs, vec![Input::PushedOut { height: 0 }]);
    assert!(
        !seen.swallow,
        "the core decides; until then the cursor is here"
    );
    let mut h = H::here();
    assert_eq!(h.mv((1919, 500), (1925, 500)), through(), "the other edge");
    h.c.set_edge(None);
    assert_eq!(h.mv((0, 0), (-3, 0)), through(), "no PLACEMENT yet");
}

#[test]
fn a_drag_does_not_leave() {
    let mut h = H::here();
    h.c.button(1, true);
    assert_eq!(h.mv((0, 500), (-9, 500)), through());
    h.c.button(1, false);
    assert!(!h.mv((0, 500), (-9, 500)).inputs.is_empty());
    // A button that was already down when the hooks were installed counts too.
    let mut c = Capture::new(Desktop::new(vec![Rect::new(0, 0, 1920, 1080)]), 0b1);
    c.set_edge(Some(Edge::Left));
    assert!(c
        .moved(Point::new(0, 5), Point::new(-9, 5), 0)
        .inputs
        .is_empty());
}

#[test]
fn on_the_mac_moves_buttons_and_scrolling_are_kept_and_reported() {
    let mut h = H::on_the_mac();
    assert_eq!(
        h.mv((0, 500), (-40, 507)),
        kept(vec![Input::LocalMove { dx: -40, dy: 7 }])
    );
    assert_eq!(h.mv((0, 500), (0, 500)), kept(vec![]));
    assert_eq!(h.c.button(1, true), kept(vec![Input::LocalButtons(1)]));
    assert_eq!(h.c.button(2, true), kept(vec![Input::LocalButtons(3)]));
    assert_eq!(h.c.button(1, false), kept(vec![Input::LocalButtons(2)]));
    assert_eq!(
        h.c.wheel(-15, 30),
        kept(vec![Input::LocalScroll {
            vertical: -15,
            horizontal: 30
        }])
    );
}

#[test]
fn keys_are_reported_whole_and_repeats_are_skipped() {
    let mut h = H::on_the_mac();
    assert_eq!(h.key(SHIFT, true), kept(vec![keys(0b10, &[])]));
    assert_eq!(h.key(A, true), kept(vec![keys(0b10, &[0x04])]));
    assert_eq!(h.key(A, true), kept(vec![]), "Windows repeats a held key");
    assert_eq!(h.key(Q, true), kept(vec![keys(0b10, &[0x04, 0x14])]));
    assert_eq!(h.key(A, false), kept(vec![keys(0b10, &[0x14])]));
}

#[test]
fn a_seventh_key_waits_for_a_free_place() {
    let mut h = H::on_the_mac();
    for scan in 0x10..0x17 {
        h.key((0, scan, false), true);
    }
    let seen = h.key((0, 0x10, false), false);
    assert_eq!(
        seen,
        kept(vec![keys(0, &[0x1A, 0x08, 0x15, 0x17, 0x1C, 0x18])])
    );
}

#[test]
fn altgr_is_right_alt_alone_and_a_real_ctrl_still_counts() {
    let mut h = H::on_the_mac();
    assert_eq!(h.key(FALSE_CTRL, true), kept(vec![]));
    assert_eq!(h.key(ALT_GR, true), kept(vec![keys(0x40, &[])]));
    assert_eq!(h.key(Q, true), kept(vec![keys(0x40, &[0x14])]));
    assert_eq!(h.key(FALSE_CTRL, false), kept(vec![]));
    h.key(Q, false);
    assert_eq!(h.key(CTRL, true), kept(vec![keys(0x41, &[])]));
}

#[test]
fn a_key_that_went_down_here_goes_up_here() {
    let mut h = H::here();
    h.key(A, true);
    h.key(SHIFT, true);
    h.c.set_remote(true);
    let seen = h.key(A, false);
    assert!(!seen.swallow, "Windows would believe it is held for ever");
    // A held modifier also counts on the Mac; a letter that was typing here does not.
    assert_eq!(h.key(Q, true), kept(vec![keys(0b10, &[0x14])]));
    let seen = h.key(SHIFT, false);
    assert_eq!(
        seen,
        Seen {
            swallow: false,
            inputs: vec![keys(0, &[0x14])]
        }
    );
}

#[test]
fn a_key_or_button_that_went_down_on_the_mac_never_reaches_this_pc() {
    let mut h = H::on_the_mac();
    h.key(A, true);
    h.c.button(1, true);
    h.c.set_remote(false);
    assert_eq!(h.key(A, true), kept(vec![]), "its repeats would type here");
    assert_eq!(h.key(A, false), kept(vec![]));
    assert_eq!(h.c.button(1, false), kept(vec![]));
    assert_eq!(h.key(A, true), through(), "a new press is ours again");
}

#[test]
fn a_release_with_no_known_press_passes() {
    let mut h = H::on_the_mac();
    assert_eq!(h.key(A, false), through());
    assert_eq!(h.c.button(1, false), through());
}

#[test]
fn a_modifier_held_while_crossing_reaches_the_mac_and_so_does_its_release() {
    let mut h = H::here();
    h.key(SHIFT, true);
    let seen = h.mv((0, 0), (-3, 0));
    assert_eq!(
        seen.inputs,
        vec![Input::PushedOut { height: 0 }, keys(0b10, &[])]
    );
    // Released before the core answered: the Mac must still hear about it.
    let seen = h.key(SHIFT, false);
    assert_eq!(
        seen,
        Seen {
            swallow: false,
            inputs: vec![keys(0, &[])]
        }
    );
    h.now += 5_000;
    h.key(SHIFT, true);
    assert_eq!(h.key(SHIFT, false), through(), "the crossing is long over");
}

#[test]
fn the_emergency_shortcut_frees_the_cursor_at_once() {
    let mut h = H::on_the_mac();
    h.key(CTRL, true);
    h.key(ALT, true);
    assert_eq!(h.key(ESC, true), kept(vec![Input::Emergency]));
    assert!(!h.c.is_remote(), "without waiting for the network thread");
    assert_eq!(h.mv((0, 500), (5, 500)), through());
    for k in [ESC, ALT, CTRL] {
        assert_eq!(h.key(k, false), kept(vec![]));
    }
    // At home it belongs to Windows, and AltGr's false Ctrl does not trigger it.
    let mut h = H::here();
    h.key(CTRL, true);
    h.key(ALT, true);
    assert_eq!(h.key(ESC, true), through());
    let mut h = H::on_the_mac();
    h.key(FALSE_CTRL, true);
    h.key(ALT_GR, true);
    assert_eq!(h.key(ESC, true), kept(vec![keys(0x40, &[0x29])]));
}

#[test]
fn keys_windows_reports_oddly() {
    let usage = |k: (u32, u32, bool)| {
        let mut h = H::on_the_mac();
        match &h.key(k, true).inputs[..] {
            [Input::LocalKeys(r)] if r.modifiers != 0 => 0xE0 + r.modifiers.trailing_zeros() as u8,
            [Input::LocalKeys(r)] => r.keys[0],
            _ => 0,
        }
    };
    assert_eq!(
        usage((0xA1, 0x36, true)),
        0xE5,
        "right Shift comes marked as extended"
    );
    assert_eq!(usage((0x90, 0x45, true)), 0x53, "NumLock");
    assert_eq!(usage((0x90, 0x45, false)), 0x53);
    assert_eq!(
        usage((0x13, 0x45, false)),
        0x48,
        "Pause shares its scan code"
    );
    assert_eq!(usage((0x03, 0x46, true)), 0x48, "Ctrl+Pause");
    assert_eq!(usage((0x2C, 0x54, false)), 0x46, "Alt+Print Screen");
    assert_eq!(
        usage((0xA0, 0x22A, false)),
        0,
        "a Shift Windows made up for the keypad"
    );
    assert_eq!(
        usage((0xE7, 0x41, false)),
        0,
        "text from a virtual keyboard, not a key"
    );
}
