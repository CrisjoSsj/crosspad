//! Slice 6 on the real desktop: the laptop is the main one. The probe is the Mac on its left,
//! and also the person: it injects mouse and keys that the app's hooks take for the laptop's own.

use std::time::{Duration, Instant};

use crosspad_core::frame::{Edge, Frame, KeyReport, Main};
use windows::Win32::Foundation::POINT;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYBD_EVENT_FLAGS,
    KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_SCANCODE, MOUSEEVENTF_LEFTDOWN,
    MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MOVE, MOUSEEVENTF_WHEEL, MOUSEINPUT, MOUSE_EVENT_FLAGS,
};
use windows::Win32::UI::WindowsAndMessaging::{GetCursorInfo, SetCursorPos, CURSORINFO};

use crate::input::{held_now, Checks};
use crate::{authenticate, cursor, Link, Result};

const SOON: Duration = Duration::from_millis(80);
const SHIFT: (u16, bool) = (0x2A, false);
const CTRL: (u16, bool) = (0x1D, false);
const ALT: (u16, bool) = (0x38, false);
const ALT_GR: (u16, bool) = (0x38, true);
const WIN: (u16, bool) = (0x5B, true);
const C: (u16, bool) = (0x2E, false);
const Q: (u16, bool) = (0x10, false);
const ESC: (u16, bool) = (0x01, false);

fn inject(i: INPUT) {
    // SAFETY: one initialised structure.
    unsafe { SendInput(&[i], size_of::<INPUT>() as i32) };
}

fn mouse(dx: i32, dy: i32, data: i32, flags: MOUSE_EVENT_FLAGS) {
    let mi = MOUSEINPUT {
        dx,
        dy,
        mouseData: data as u32,
        dwFlags: flags,
        ..Default::default()
    };
    inject(INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 { mi },
    });
}

fn key((scan, extended): (u16, bool), down: bool) {
    let mut flags = KEYEVENTF_SCANCODE;
    if extended {
        flags |= KEYEVENTF_EXTENDEDKEY;
    }
    flags |= if down {
        KEYBD_EVENT_FLAGS(0)
    } else {
        KEYEVENTF_KEYUP
    };
    let ki = KEYBDINPUT {
        wScan: scan,
        dwFlags: flags,
        ..Default::default()
    };
    inject(INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 { ki },
    });
}

fn cursor_shown() -> bool {
    let mut i = CURSORINFO {
        cbSize: size_of::<CURSORINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: the size is set, as the call asks.
    let _ = unsafe { GetCursorInfo(&mut i) };
    i.flags.0 != 0 && !i.hCursor.is_invalid()
}

fn put(x: i32, y: i32) {
    // SAFETY: no preconditions.
    let _ = unsafe { SetCursorPos(x, y) };
}

/// Every frame that arrives while `act` settles, without the chatter.
fn after(link: &mut Link, act: impl FnOnce()) -> Result<Vec<Frame>> {
    act();
    let until = Instant::now() + SOON;
    let mut out = Vec::new();
    while Instant::now() < until {
        match link.next(Duration::from_millis(10))? {
            Some(Frame::Pong) | None => {}
            Some(f) => out.push(f),
        }
    }
    Ok(out)
}

fn keys(modifiers: u8, held: &[u8]) -> Frame {
    let mut keys = [0; 6];
    keys[..held.len()].copy_from_slice(held);
    Frame::Keys(KeyReport { modifiers, keys })
}

/// The person pushes the cursor out through the left edge.
fn push_out(link: &mut Link) -> Result<Frame> {
    put(40, 540);
    let seen = after(link, || {
        for _ in 0..6 {
            mouse(-30, 0, 0, MOUSEEVENTF_MOVE);
        }
    })?;
    match seen.iter().find(|f| matches!(f, Frame::Enter { .. })) {
        Some(f) => Ok(f.clone()),
        None => Err(format!("no ENTER after pushing against the edge: {seen:?}")),
    }
}

/// The PC's mouse moves the PC's cursor, and the cursor can be seen.
fn cursor_is_back() -> bool {
    std::thread::sleep(SOON);
    let x = cursor().0;
    // Towards the middle: at the far edge there is no room to move further out.
    let step = if x > 200 { -30 } else { 30 };
    mouse(step, 0, 0, MOUSEEVENTF_MOVE);
    std::thread::sleep(SOON);
    (cursor().0 - x).signum() == step.signum() && cursor_shown()
}

pub fn run(addr: &str, freeze: bool) -> Result<()> {
    let mut before = POINT::default();
    (before.x, before.y) = cursor();
    let mut link = authenticate(addr, Main::Pc)?;
    link.send(Frame::Placement(Edge::Left))?;
    std::thread::sleep(SOON);
    let result = if freeze {
        hang(&mut link)
    } else {
        all(&mut link)
    };
    for k in [ESC, C, Q, SHIFT, CTRL, ALT, ALT_GR, WIN] {
        if !held_now().is_empty() {
            key(k, false);
        }
    }
    put(before.x, before.y);
    result
}

/// Stops answering with the cursor here, like a Mac app that hung.
fn hang(link: &mut Link) -> Result<()> {
    push_out(link)?;
    link.send(Frame::Entered { width: 1440 })?;
    after(link, || {})?;
    let started = Instant::now();
    while started.elapsed() < Duration::from_secs(5) {
        if cursor_is_back() {
            println!(
                "  ok   cursor back {:.1} s after the Mac stopped answering",
                started.elapsed().as_secs_f32()
            );
            return Ok(());
        }
    }
    Err("the cursor did not come back within 5 s".into())
}

fn all(link: &mut Link) -> Result<()> {
    let mut c = Checks::new();
    let enter = push_out(link)?;
    let facing = matches!(enter, Frame::Enter { edge: Edge::Right, height } if (32_000..33_600).contains(&height));
    c.check(
        "pushing left enters the Mac through its right edge",
        facing,
        format!("{enter:?}"),
    );
    link.send(Frame::Entered { width: 1440 })?;
    after(link, || {})?;
    let still = cursor();
    c.check("the cursor is hidden here", !cursor_shown(), String::new());

    // Before typing anything: a key that does nothing by itself must not reach Windows.
    let seen = after(link, || key(SHIFT, true))?;
    if held_now().contains(&0x10) {
        key(SHIFT, false);
        return Err("the hooks let a key through; stopped before typing".into());
    }
    c.check(
        "Shift goes to the Mac",
        seen == [keys(0b10, &[])],
        format!("{seen:?}"),
    );
    after(link, || key(SHIFT, false))?;

    let seen = after(link, || mouse(40, 25, 0, MOUSEEVENTF_MOVE))?;
    let moved = matches!(seen[..], [Frame::Move { dx, dy }] if dx > 0 && dy > 0);
    c.check(
        "moves go to the Mac and the cursor stays still",
        moved && cursor() == still,
        format!("{seen:?} {:?}", cursor()),
    );
    let seen = after(link, || {
        mouse(0, 0, 0, MOUSEEVENTF_LEFTDOWN);
        mouse(0, 0, 0, MOUSEEVENTF_LEFTUP);
    })?;
    c.check(
        "a click",
        seen == [Frame::Buttons(1), Frame::Buttons(0)],
        format!("{seen:?}"),
    );
    let seen = after(link, || mouse(0, 0, -15, MOUSEEVENTF_WHEEL))?;
    c.check(
        "fine scrolling",
        seen == [Frame::Scroll {
            vertical: -15,
            horizontal: 0,
        }],
        format!("{seen:?}"),
    );

    let chord = |ks: &[(u16, bool)]| {
        for k in ks {
            key(*k, true);
        }
        for k in ks.iter().rev() {
            key(*k, false);
        }
    };
    let seen = after(link, || chord(&[CTRL, C]))?;
    let want = [
        keys(0b1000, &[]),
        keys(0b1000, &[0x06]),
        keys(0b1000, &[]),
        keys(0, &[]),
    ];
    c.check(
        "Ctrl+C arrives as Command+C",
        seen == want,
        format!("{seen:?}"),
    );
    let seen = after(link, || chord(&[ALT_GR, Q]))?;
    let want = [
        keys(0x40, &[]),
        keys(0x40, &[0x14]),
        keys(0x40, &[]),
        keys(0, &[]),
    ];
    c.check(
        "AltGr+Q is right Option alone, without Command",
        seen == want,
        format!("{seen:?}"),
    );
    let seen = after(link, || chord(&[WIN]))?;
    c.check(
        "the Windows key arrives as Control",
        seen == [keys(1, &[]), keys(0, &[])],
        format!("{seen:?}"),
    );
    c.check(
        "nothing reached Windows",
        held_now().is_empty(),
        format!("{:?}", held_now()),
    );

    link.send(Frame::Return { height: 0x4000 })?;
    after(link, || {})?;
    let at = cursor();
    c.check(
        "RETURN brings it back at the same height",
        at.0 == 0 && (at.1 - 270).abs() <= 1,
        format!("{at:?}"),
    );
    c.check(
        "and it moves and shows",
        cursor_is_back(),
        format!("{:?}", cursor()),
    );

    push_out(link)?;
    link.send(Frame::Entered { width: 1440 })?;
    let seen = after(link, || {
        mouse(0, 0, 0, MOUSEEVENTF_LEFTDOWN);
        chord(&[CTRL, ALT, ESC]);
    })?;
    let left = seen.iter().position(|f| *f == Frame::Leave);
    let released = left.is_some_and(|i| {
        seen[..i].contains(&Frame::Buttons(0)) && seen[..i].contains(&keys(0, &[]))
    });
    c.check(
        "Ctrl+Alt+Esc releases on the Mac and leaves",
        released,
        format!("{seen:?}"),
    );
    mouse(0, 0, 0, MOUSEEVENTF_LEFTUP);
    c.check(
        "cursor back after it",
        cursor_is_back() && held_now().is_empty(),
        format!("{:?}", held_now()),
    );

    push_out(link)?;
    link.send(Frame::Entered { width: 1440 })?;
    let seen = after(link, || {
        for _ in 0..60 {
            mouse(100, 0, 0, MOUSEEVENTF_MOVE);
        }
    })?;
    c.check(
        "a long push home leaves without the Mac",
        seen.contains(&Frame::Leave),
        format!("{} frames", seen.len()),
    );
    c.check(
        "cursor back after it",
        cursor_is_back(),
        format!("{:?}", cursor()),
    );

    push_out(link)?;
    std::thread::sleep(Duration::from_millis(1_500));
    link.keep_alive()?;
    c.check(
        "no ENTERED in 1.5 s: cursor back",
        cursor_is_back(),
        String::new(),
    );
    after(link, || {})?;

    push_out(link)?;
    link.send(Frame::Entered { width: 1440 })?;
    link.send(Frame::Availability(false))?;
    after(link, || {})?;
    c.check(
        "the Mac locks: cursor back",
        cursor_is_back(),
        String::new(),
    );
    link.send(Frame::Availability(true))?;

    push_out(link)?;
    link.send(Frame::Entered { width: 1440 })?;
    after(link, || {})?;
    let change = link.change + 1;
    link.send(Frame::Main {
        change,
        main: Main::Mac,
    })?;
    let seen = after(link, || {})?;
    let answered =
        seen.contains(&Frame::MainOk { change }) && seen.last() == Some(&Frame::Availability(true));
    c.check(
        "the Mac becomes the main one with the cursor away",
        answered,
        format!("{seen:?}"),
    );
    c.check("cursor back, hooks gone", cursor_is_back(), String::new());
    link.send(Frame::MacGoodbye)?;
    c.result()
}
