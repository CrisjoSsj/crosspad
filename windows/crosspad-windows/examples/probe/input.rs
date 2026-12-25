//! Slice 4 on the real desktop: buttons, drag, scrolling, keys and repeat, sent like the Mac
//! sends them and read back from the probe's own window.

use std::time::Duration;

use crosspad_core::frame::{Edge, Frame, KeyReport};
use crosspad_core::keys::{scan_from_hid, Stroke};
use windows::Win32::UI::Input::KeyboardAndMouse::GetAsyncKeyState;

use crate::target::{Seen, Target};
use crate::{connect_as_main_mac, cursor, Link, Result};

const SETTLE: Duration = Duration::from_millis(60);
/// Print Screen opens the capture tool, and the lock keys would change the person's keyboard.
const NOT_SENT: [u8; 5] = [0x39, 0x46, 0x47, 0x48, 0x53];

pub struct Checks {
    failed: u32,
}

impl Checks {
    pub fn new() -> Checks {
        Checks { failed: 0 }
    }
    pub fn check(&mut self, what: &str, ok: bool, detail: String) {
        println!(
            "  {} {what}{}",
            if ok { "ok  " } else { "FAIL" },
            if ok {
                String::new()
            } else {
                format!(": {detail}")
            }
        );
        self.failed += u32::from(!ok);
    }
    pub fn result(self) -> Result<()> {
        match self.failed {
            0 => Ok(()),
            n => Err(format!("{n} checks failed")),
        }
    }
}

pub fn report(modifiers: u8, held: &[u8]) -> Frame {
    let mut keys = [0; 6];
    keys[..held.len()].copy_from_slice(held);
    Frame::Keys(KeyReport { modifiers, keys })
}

/// Anything Windows still believes is pressed: mouse buttons and every virtual key.
pub fn held_now() -> Vec<i32> {
    // SAFETY: no preconditions.
    (1..=254)
        .filter(|&vk| unsafe { GetAsyncKeyState(vk) } < 0)
        .collect()
}

/// Sends keys only while the probe's window has the focus: they must not reach another program.
fn type_keys(link: &mut Link, target: &Target, frames: &[Frame]) -> Result<Vec<Seen>> {
    for f in frames {
        if !target.has_focus() {
            link.send(report(0, &[]))?;
            return Err("the test window lost the focus; stopped typing".into());
        }
        link.send(f.clone())?;
        std::thread::sleep(Duration::from_millis(4));
    }
    Ok(target.take(SETTLE))
}

/// The text typed. Windows delivers an emoji as two UTF-16 units.
fn chars(seen: &[Seen]) -> String {
    let units: Vec<u16> = seen
        .iter()
        .filter_map(|s| {
            if let Seen::Char(c) = s {
                Some(*c)
            } else {
                None
            }
        })
        .collect();
    String::from_utf16_lossy(&units)
}

pub fn run(addr: &str) -> Result<()> {
    let mut c = Checks::new();
    let mut link = connect_as_main_mac(addr)?;
    link.send(Frame::Enter {
        edge: Edge::Left,
        height: 0x8000,
    })?;
    link.expect("ENTERED", Duration::from_millis(1500), |f| {
        matches!(f, Frame::Entered { .. }).then_some(())
    })?;
    let target = Target::open(cursor().1)?;
    link.send(Frame::Move { dx: 100, dy: 0 })?;
    std::thread::sleep(SETTLE);
    target.take(SETTLE);

    for (bit, name) in [
        (1u8, "left"),
        (2, "right"),
        (4, "middle"),
        (8, "back"),
        (16, "forward"),
    ] {
        link.send(Frame::Buttons(bit))?;
        link.send(Frame::Buttons(0))?;
        let seen: Vec<(u8, bool)> = target
            .take(SETTLE)
            .iter()
            .filter_map(|s| {
                if let Seen::Button { bit, down, .. } = s {
                    Some((*bit, *down))
                } else {
                    None
                }
            })
            .collect();
        c.check(
            &format!("{name} click"),
            seen == [(bit, true), (bit, false)],
            format!("{seen:?}"),
        );
    }

    std::thread::sleep(Duration::from_millis(600)); // past the double-click time of the first click
    for b in [1, 0, 1, 0] {
        link.send(Frame::Buttons(b))?;
    }
    let seen = target.take(SETTLE);
    c.check(
        "double click",
        seen.contains(&Seen::DoubleClick),
        format!("{seen:?}"),
    );

    std::thread::sleep(Duration::from_millis(600));
    link.send(Frame::Buttons(1))?;
    for _ in 0..10 {
        link.send(Frame::Move { dx: 10, dy: 0 })?;
    }
    link.send(Frame::Buttons(0))?;
    let seen = target.take(SETTLE);
    let moved = seen
        .iter()
        .any(|s| matches!(s, Seen::Dragged { x } if *x > 100 && *x <= 200));
    let up = seen.iter().any(|s| {
        matches!(
            s,
            Seen::Button {
                bit: 1,
                down: false,
                x: 200,
                ..
            }
        )
    });
    c.check(
        "drag of 100 px ends where it should",
        moved && up,
        format!("{seen:?}"),
    );

    link.send(Frame::Buttons(1))?;
    link.send(Frame::Move { dx: -400, dy: 0 })?;
    let early = link.next(Duration::from_millis(100))?;
    let returned = matches!(early, Some(Frame::Return { .. }));
    c.check(
        "a drag against the edge stays here",
        !returned && cursor().0 == 0,
        format!("{:?}", cursor()),
    );
    link.send(Frame::Buttons(0))?;
    link.send(Frame::Move { dx: 100, dy: 0 })?;
    target.take(SETTLE);

    for (vertical, horizontal) in [(120, 0), (7, 0), (-15, 0), (0, 30), (0, -3)] {
        link.send(Frame::Scroll {
            vertical,
            horizontal,
        })?;
        let seen: Vec<Seen> = target
            .take(SETTLE)
            .into_iter()
            .filter(|s| matches!(s, Seen::Wheel { .. }))
            .collect();
        let want = Seen::Wheel {
            vertical: vertical.into(),
            horizontal: horizontal.into(),
        };
        c.check(
            &format!("scroll {vertical}, {horizontal}"),
            seen == [want],
            format!("{seen:?}"),
        );
    }

    if !target.has_focus() {
        return Err("the click did not give the test window the focus; nothing typed".into());
    }
    let mut wrong = Vec::new();
    for usage in (0x04..=0x65u8).filter(|u| !NOT_SENT.contains(u)) {
        let seen = {
            link.send(report(0, &[usage]))?;
            type_keys(&mut link, &target, &[report(0, &[])])?
        };
        let keys: Vec<(u8, bool, bool)> = seen
            .iter()
            .filter_map(|s| {
                if let Seen::Key {
                    scan,
                    extended,
                    down,
                    ..
                } = s
                {
                    Some((*scan, *extended, *down))
                } else {
                    None
                }
            })
            .collect();
        let Some(Stroke::Scan { code, extended }) = scan_from_hid(usage) else {
            continue;
        };
        if keys != [(code, extended, true), (code, extended, false)] {
            wrong.push((usage, keys));
        }
        link.keep_alive()?;
    }
    c.check(
        "every key from A to Application arrives as itself",
        wrong.is_empty(),
        format!("{wrong:02x?}"),
    );

    let seen = type_keys(
        &mut link,
        &target,
        &[
            report(0, &[0x04]),
            report(0, &[]),
            report(0b10, &[0x04]),
            report(0, &[]),
        ],
    )?;
    c.check("a, then Shift+A", chars(&seen) == "aA", chars(&seen));
    let seen = type_keys(
        &mut link,
        &target,
        &[report(0x40, &[]), report(0x40, &[0x14]), report(0, &[])],
    )?;
    println!(
        "  info AltGr+Q types {:?} with this keyboard layout",
        chars(&seen)
    );
    let seen = type_keys(&mut link, &target, &[report(1, &[0x06]), report(0, &[])])?;
    c.check("Ctrl+C", chars(&seen) == "\u{3}", format!("{seen:?}"));

    let mut downs = type_keys(&mut link, &target, &[report(0, &[0x05])])?;
    for _ in 0..15 {
        link.keep_alive()?;
        downs.extend(target.take(Duration::from_millis(100)));
    }
    link.send(report(0, &[]))?;
    downs.extend(target.take(SETTLE));
    let presses = downs
        .iter()
        .filter(|s| matches!(s, Seen::Key { down: true, .. }))
        .count();
    let repeats = downs
        .iter()
        .filter(|s| {
            matches!(
                s,
                Seen::Key {
                    down: true,
                    repeat: true,
                    ..
                }
            )
        })
        .count();
    c.check(
        "a held key repeats, marked as a repeat",
        repeats > 10 && repeats == presses - 1,
        format!("{repeats} of {presses}"),
    );
    println!("  info {repeats} repeats in 1.6 s");
    let quiet = target.take(Duration::from_millis(300));
    c.check(
        "and stops when released",
        quiet.is_empty(),
        format!("{quiet:?}"),
    );

    c.check(
        "nothing stays pressed",
        held_now().is_empty(),
        format!("{:?}", held_now()),
    );
    link.send(Frame::Move { dx: -400, dy: 0 })?;
    link.expect("RETURN", Duration::from_secs(1), |f| {
        matches!(f, Frame::Return { .. }).then_some(())
    })?;
    link.send(Frame::MacGoodbye)?;
    c.result()
}

/// TEXT on the real desktop: symbols, accents and emoji, with modifiers held.
pub fn text(addr: &str) -> Result<()> {
    let mut c = Checks::new();
    let mut link = connect_as_main_mac(addr)?;
    link.send(Frame::Enter {
        edge: Edge::Left,
        height: 0x8000,
    })?;
    link.expect("ENTERED", Duration::from_millis(1500), |f| {
        matches!(f, Frame::Entered { .. }).then_some(())
    })?;
    let target = Target::open(cursor().1)?;
    link.send(Frame::Move { dx: 100, dy: 0 })?;
    link.send(Frame::Buttons(1))?;
    link.send(Frame::Buttons(0))?;
    std::thread::sleep(SETTLE);
    target.take(SETTLE);
    let say = |s: &str| Frame::Text(s.into());
    let none = report(0, &[]);
    let alt = report(0b100, &[]);
    for (name, frames, want) in [
        (
            "symbols of another layout",
            vec![say("()[]{}@#\\|~€ñ¿")],
            "()[]{}@#\\|~€ñ¿",
        ),
        (
            "( with Shift down",
            vec![report(0b10, &[]), say("("), none.clone()],
            "(",
        ),
        (
            "é with Alt down, twice",
            vec![alt.clone(), say("é"), alt.clone(), say("é"), none.clone()],
            "éé",
        ),
        (
            "ñ with Ctrl down",
            vec![report(1, &[]), say("ñ"), none.clone()],
            "ñ",
        ),
        (
            "ñ with the Windows key down",
            vec![report(0b1000, &[]), say("ñ"), none.clone()],
            "ñ",
        ),
        ("an emoji of two units", vec![say("👍")], "👍"),
        (
            "a letter after text",
            vec![say("¡"), report(0, &[0x04]), none.clone()],
            "¡a",
        ),
    ] {
        let seen = type_keys(&mut link, &target, &frames)?;
        c.check(name, chars(&seen) == want, chars(&seen));
        c.check(
            "  and the menu stays closed",
            !target.menu_opened(),
            String::new(),
        );
        c.check(
            "  and nothing stays pressed",
            held_now().is_empty(),
            format!("{:?}", held_now()),
        );
    }
    let seen = type_keys(&mut link, &target, &[alt, none])?;
    let _ = seen;
    println!(
        "  info a lone Alt opens the menu here: {}",
        target.menu_opened()
    );
    link.send(Frame::MacGoodbye)?;
    c.result()
}

/// Slice 5: something is held when the link ends one way or another. The laptop must release it.
pub fn hold(addr: &str, freeze: bool) -> Result<()> {
    let mut link = connect_as_main_mac(addr)?;
    link.send(Frame::Enter {
        edge: Edge::Left,
        height: 0x8000,
    })?;
    link.expect("ENTERED", Duration::from_millis(1500), |f| {
        matches!(f, Frame::Entered { .. }).then_some(())
    })?;
    let target = Target::open(cursor().1)?;
    link.send(Frame::Move { dx: 100, dy: 0 })?;
    link.send(Frame::Buttons(1))?;
    std::thread::sleep(SETTLE);
    if !target.has_focus() {
        link.send(Frame::Buttons(0))?;
        return Err("the test window did not get the focus; nothing typed".into());
    }
    link.send(report(0b10, &[0x05]))?;
    std::thread::sleep(SETTLE);
    println!("holding {:?}", held_now());
    if freeze {
        std::thread::sleep(Duration::from_secs(5));
        return Ok(());
    }
    loop {
        match link.next(Duration::from_secs(1)) {
            Ok(Some(Frame::Pong) | None) => {}
            Ok(Some(f)) => println!("got {}", crate::name(&f)),
            Err(e) => {
                println!("ended: {e}");
                return Ok(());
            }
        }
    }
}
