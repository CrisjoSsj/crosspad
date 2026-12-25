//! What to do with each event the low-level hooks see while the PC is the main one: let it
//! through to Windows, or keep it and hand it to the core for the Mac. No Win32 here.
//!
//! A key or button belongs to the computer where it went down, until it goes up. Without that,
//! Windows would believe a Shift held while crossing is held for ever, and a letter held while
//! coming back would start typing here.

use crate::frame::{Edge, KeyReport};
use crate::geometry::{Desktop, Point};
use crate::keys::hid_from_hook;
use crate::pc::Input;

/// After a push, modifiers are reported this long even though the cursor is still here: the
/// core may be about to cross.
const CROSSING_MS: u32 = 1_000;
const ESC: u8 = 0x29;

/// A key as `KBDLLHOOKSTRUCT` describes it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SysKey {
    pub vk: u32,
    pub scan: u32,
    pub extended: bool,
}

impl SysKey {
    /// The same key down and up. The virtual key can change in between, with NumLock and Shift.
    fn is(&self, other: &SysKey) -> bool {
        if self.scan == 0 {
            self.vk == other.vk && other.scan == 0
        } else {
            (self.scan, self.extended) == (other.scan, other.extended)
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Seen {
    /// Windows and its programs must not get the event.
    pub swallow: bool,
    pub inputs: Vec<Input>,
}

struct Held {
    key: SysKey,
    usage: Option<u8>,
    /// Went down while the cursor was on the Mac.
    remote: bool,
}

pub struct Capture {
    desktop: Desktop,
    edge: Option<Edge>,
    remote: bool,
    keys: Vec<Held>,
    local_buttons: u8,
    remote_buttons: u8,
    pushed_at: Option<u32>,
}

impl Capture {
    /// `buttons` are the ones already held when the hooks are installed.
    pub fn new(desktop: Desktop, buttons: u8) -> Capture {
        Capture {
            desktop,
            edge: None,
            remote: false,
            keys: Vec::new(),
            local_buttons: buttons,
            remote_buttons: 0,
            pushed_at: None,
        }
    }

    pub fn set_desktop(&mut self, desktop: Desktop) {
        self.desktop = desktop;
    }

    /// The edge that faces the Mac.
    pub fn set_edge(&mut self, edge: Option<Edge>) {
        self.edge = edge;
    }

    pub fn set_remote(&mut self, remote: bool) {
        self.remote = remote;
    }

    pub fn is_remote(&self) -> bool {
        self.remote
    }

    /// `to` is where Windows would put the cursor, with its own acceleration; it may lie past
    /// the edge of the screen.
    pub fn moved(&mut self, from: Point, to: Point, now: u32) -> Seen {
        let short = |v: i32| v.clamp(i16::MIN.into(), i16::MAX.into()) as i16;
        let (dx, dy) = (
            short(to.x.saturating_sub(from.x)),
            short(to.y.saturating_sub(from.y)),
        );
        if self.remote {
            let inputs = if (dx, dy) == (0, 0) {
                vec![]
            } else {
                vec![Input::LocalMove { dx, dy }]
            };
            return Seen {
                swallow: true,
                inputs,
            };
        }
        let Some(edge) = self.edge else {
            return Seen::default();
        };
        if self.local_buttons | self.remote_buttons != 0 {
            return Seen::default();
        }
        let Some(height) = self.desktop.apply_move(from, dx, dy, edge).returned else {
            return Seen::default();
        };
        self.pushed_at = Some(now);
        let mut inputs = vec![Input::PushedOut { height }];
        let report = self.report();
        if report.modifiers != 0 {
            inputs.push(Input::LocalKeys(report));
        }
        Seen {
            swallow: false,
            inputs,
        }
    }

    pub fn button(&mut self, bit: u8, down: bool) -> Seen {
        let theirs = if down {
            self.remote
        } else {
            self.remote_buttons & bit != 0
        };
        let held = if theirs {
            &mut self.remote_buttons
        } else {
            &mut self.local_buttons
        };
        if down {
            *held |= bit;
        } else {
            *held &= !bit;
        }
        let inputs = if theirs && self.remote {
            vec![Input::LocalButtons(self.remote_buttons)]
        } else {
            vec![]
        };
        Seen {
            swallow: theirs,
            inputs,
        }
    }

    pub fn wheel(&mut self, vertical: i16, horizontal: i16) -> Seen {
        if !self.remote {
            return Seen::default();
        }
        Seen {
            swallow: true,
            inputs: vec![Input::LocalScroll {
                vertical,
                horizontal,
            }],
        }
    }

    pub fn key(&mut self, key: SysKey, down: bool, now: u32) -> Seen {
        let known = self.keys.iter().position(|h| h.key.is(&key));
        let before = self.report();
        let theirs = match (known, down) {
            // A repeat follows the first press.
            (Some(i), true) => {
                return Seen {
                    swallow: self.keys[i].remote,
                    inputs: vec![],
                }
            }
            (Some(i), false) => self.keys.remove(i).remote,
            // It went down before the hooks existed, so Windows is waiting for it.
            (None, false) => return Seen::default(),
            (None, true) => {
                let usage = hid_from_hook(key.vk, key.scan, key.extended);
                self.keys.push(Held {
                    key,
                    usage,
                    remote: self.remote,
                });
                if self.remote && usage == Some(ESC) && self.ctrl_and_alt() {
                    self.remote = false;
                    return Seen {
                        swallow: true,
                        inputs: vec![Input::Emergency],
                    };
                }
                self.remote
            }
        };
        let crossing = self
            .pushed_at
            .is_some_and(|at| now.wrapping_sub(at) < CROSSING_MS);
        let report = self.report();
        let inputs = if (self.remote || crossing) && report != before {
            vec![Input::LocalKeys(report)]
        } else {
            vec![]
        };
        Seen {
            swallow: theirs,
            inputs,
        }
    }

    fn ctrl_and_alt(&self) -> bool {
        let m = self.report().modifiers;
        m & 0b0001_0001 != 0 && m & 0b0100_0100 != 0
    }

    /// Every modifier held, wherever it went down, and the first six keys that belong to the Mac.
    fn report(&self) -> KeyReport {
        let mut r = KeyReport::default();
        let mut free = r.keys.iter_mut();
        for h in &self.keys {
            match h.usage {
                Some(u @ 0xE0..=0xE7) => r.modifiers |= 1 << (u - 0xE0),
                Some(u) if h.remote => {
                    if let Some(place) = free.next() {
                        *place = u;
                    }
                }
                _ => {}
            }
        }
        r
    }
}
