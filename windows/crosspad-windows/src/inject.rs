//! Input from the Mac applied to this PC with `SendInput`, plus the screen facts the core needs.
//!
//! The process is per-monitor DPI aware, so every coordinate here is a physical pixel.

use crosspad_core::geometry::{Desktop, Point, Rect};
use crosspad_core::keys::{scan_from_hid, ButtonChange, KeyChange, Stroke};
use crosspad_core::pc::KeyRepeat;
use windows::core::BOOL;
use windows::Win32::Foundation::{LPARAM, POINT, RECT};
use windows::Win32::Graphics::Gdi::{
    EnumDisplayMonitors, GetMonitorInfoW, HDC, HMONITOR, MONITORINFO,
};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYBD_EVENT_FLAGS,
    KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_SCANCODE, KEYEVENTF_UNICODE,
    MOUSEEVENTF_ABSOLUTE, MOUSEEVENTF_HWHEEL, MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP,
    MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP, MOUSEEVENTF_MOVE, MOUSEEVENTF_RIGHTDOWN,
    MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_VIRTUALDESK, MOUSEEVENTF_WHEEL, MOUSEEVENTF_XDOWN,
    MOUSEEVENTF_XUP, MOUSEINPUT, MOUSE_EVENT_FLAGS, VIRTUAL_KEY, VK_PAUSE,
};
use windows::Win32::UI::WindowsAndMessaging::{
    GetCursorPos, GetSystemMetrics, SystemParametersInfoW, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN,
    SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN, SPI_GETKEYBOARDDELAY, SPI_GETKEYBOARDSPEED,
    SYSTEM_PARAMETERS_INFO_ACTION, XBUTTON1, XBUTTON2,
};

/// Marks what this program injects, so its own hooks let it pass.
pub const OURS: usize = 0x4350_5031;

pub fn cursor() -> Point {
    let mut p = POINT::default();
    // SAFETY: plain out-parameter. Fails only on a secure desktop; the origin is then harmless.
    let _ = unsafe { GetCursorPos(&mut p) };
    Point::new(p.x, p.y)
}

unsafe extern "system" fn add_monitor(m: HMONITOR, _: HDC, _: *mut RECT, data: LPARAM) -> BOOL {
    // SAFETY: `data` is the `Vec<Rect>` passed by `desktop` below, alive for the whole call.
    let list = unsafe { &mut *(data.0 as *mut Vec<Rect>) };
    let mut info = MONITORINFO {
        cbSize: size_of::<MONITORINFO>() as u32,
        ..Default::default()
    };
    if unsafe { GetMonitorInfoW(m, &mut info) }.as_bool() {
        let r = info.rcMonitor;
        list.push(Rect::new(r.left, r.top, r.right, r.bottom));
    }
    BOOL(1)
}

pub fn desktop() -> Desktop {
    let mut list: Vec<Rect> = Vec::new();
    // SAFETY: the callback only touches `list`, which outlives the call.
    unsafe {
        let _ = EnumDisplayMonitors(
            None,
            None,
            Some(add_monitor),
            LPARAM(&mut list as *mut _ as isize),
        );
    }
    Desktop::new(list)
}

/// The delay and speed the person chose in Windows' keyboard settings.
pub fn key_repeat() -> KeyRepeat {
    let read = |what: SYSTEM_PARAMETERS_INFO_ACTION, default: u32| {
        let mut v = default;
        // SAFETY: both settings write one 32-bit value into `v`.
        let _ = unsafe {
            SystemParametersInfoW(
                what,
                0,
                Some(&mut v as *mut u32 as *mut _),
                Default::default(),
            )
        };
        v
    };
    KeyRepeat::from_windows(
        read(SPI_GETKEYBOARDDELAY, 1),
        read(SPI_GETKEYBOARDSPEED, 31),
    )
}

fn mouse(dx: i32, dy: i32, data: i32, flags: MOUSE_EVENT_FLAGS) -> INPUT {
    INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 {
            mi: MOUSEINPUT {
                dx,
                dy,
                mouseData: data as u32,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: OURS,
            },
        },
    }
}

fn keyboard(vk: VIRTUAL_KEY, scan: u16, flags: KEYBD_EVENT_FLAGS) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: vk,
                wScan: scan,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: OURS,
            },
        },
    }
}

fn send(inputs: &[INPUT]) -> bool {
    // SAFETY: `inputs` is a valid slice of initialised INPUT structures.
    let sent = unsafe { SendInput(inputs, size_of::<INPUT>() as i32) };
    sent as usize == inputs.len()
}

/// Remembers what it pressed so that everything is released if this side stops, even on panic.
#[derive(Default)]
pub struct Injector {
    buttons: u8,
    keys: Vec<u8>,
}

impl Injector {
    /// An absolute move over the virtual desktop: relative moves would be accelerated again.
    pub fn move_to(&mut self, p: Point) -> bool {
        // SAFETY: GetSystemMetrics has no preconditions.
        let (vx, vy, vw, vh) = unsafe {
            (
                GetSystemMetrics(SM_XVIRTUALSCREEN),
                GetSystemMetrics(SM_YVIRTUALSCREEN),
                GetSystemMetrics(SM_CXVIRTUALSCREEN).max(1),
                GetSystemMetrics(SM_CYVIRTUALSCREEN).max(1),
            )
        };
        // The inverse of Windows' floor(n * size / 65536), measured exact in the spike.
        let norm = |v: i32, origin: i32, size: i32| -> i32 {
            ((i64::from(v - origin) * 65_536 + i64::from(size) - 1) / i64::from(size))
                .clamp(0, 65_535) as i32
        };
        send(&[mouse(
            norm(p.x, vx, vw),
            norm(p.y, vy, vh),
            0,
            MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK,
        )])
    }

    pub fn button(&mut self, c: ButtonChange) -> bool {
        let (flags, data) = match (c.button, c.down) {
            (1, true) => (MOUSEEVENTF_LEFTDOWN, 0),
            (1, false) => (MOUSEEVENTF_LEFTUP, 0),
            (2, true) => (MOUSEEVENTF_RIGHTDOWN, 0),
            (2, false) => (MOUSEEVENTF_RIGHTUP, 0),
            (4, true) => (MOUSEEVENTF_MIDDLEDOWN, 0),
            (4, false) => (MOUSEEVENTF_MIDDLEUP, 0),
            (8, true) => (MOUSEEVENTF_XDOWN, XBUTTON1),
            (8, false) => (MOUSEEVENTF_XUP, XBUTTON1),
            (16, true) => (MOUSEEVENTF_XDOWN, XBUTTON2),
            (16, false) => (MOUSEEVENTF_XUP, XBUTTON2),
            _ => return false,
        };
        if c.down {
            self.buttons |= c.button;
        } else {
            self.buttons &= !c.button;
        }
        send(&[mouse(0, 0, i32::from(data), flags)])
    }

    pub fn key(&mut self, k: KeyChange) -> bool {
        let up = if k.down {
            KEYBD_EVENT_FLAGS(0)
        } else {
            KEYEVENTF_KEYUP
        };
        let input = match scan_from_hid(k.usage) {
            Some(Stroke::Scan { code, extended }) => {
                let extended = if extended {
                    KEYEVENTF_EXTENDEDKEY
                } else {
                    KEYBD_EVENT_FLAGS(0)
                };
                let flags = KEYEVENTF_SCANCODE | extended | up;
                keyboard(VIRTUAL_KEY(0), u16::from(code), flags)
            }
            Some(Stroke::Pause) => keyboard(VK_PAUSE, 0, up),
            None => return false,
        };
        if k.down {
            if !self.keys.contains(&k.usage) {
                self.keys.push(k.usage);
            }
        } else {
            self.keys.retain(|&u| u != k.usage);
        }
        send(&[input])
    }

    /// Characters whatever the keyboard layout is. Each UTF-16 unit goes down and up, so an emoji
    /// is two presses and nothing stays held.
    pub fn text(&mut self, text: &str) -> bool {
        let inputs: Vec<INPUT> = text
            .encode_utf16()
            .flat_map(|unit| {
                [KEYBD_EVENT_FLAGS(0), KEYEVENTF_KEYUP]
                    .map(|up| keyboard(VIRTUAL_KEY(0), unit, KEYEVENTF_UNICODE | up))
            })
            .collect();
        send(&inputs)
    }

    /// Between Alt down and Alt up, so that Windows does not take it for a lone Alt.
    pub fn mask_modifiers(&mut self) -> bool {
        /// No keyboard has it and no program uses it.
        const UNASSIGNED: VIRTUAL_KEY = VIRTUAL_KEY(0xE8);
        send(&[
            keyboard(UNASSIGNED, 0, KEYBD_EVENT_FLAGS(0)),
            keyboard(UNASSIGNED, 0, KEYEVENTF_KEYUP),
        ])
    }

    /// Values are in 1/120 of a notch; smaller ones scroll smoothly.
    pub fn scroll(&mut self, vertical: i16, horizontal: i16) -> bool {
        let mut inputs = Vec::with_capacity(2);
        if vertical != 0 {
            inputs.push(mouse(0, 0, i32::from(vertical), MOUSEEVENTF_WHEEL));
        }
        if horizontal != 0 {
            inputs.push(mouse(0, 0, i32::from(horizontal), MOUSEEVENTF_HWHEEL));
        }
        inputs.is_empty() || send(&inputs)
    }

    pub fn release_all(&mut self) {
        for usage in std::mem::take(&mut self.keys).into_iter().rev() {
            self.key(KeyChange { usage, down: false });
        }
        for bit in 0..5 {
            let b = 1u8 << bit;
            if self.buttons & b != 0 {
                self.button(ButtonChange {
                    button: b,
                    down: false,
                });
            }
        }
    }
}

impl Drop for Injector {
    fn drop(&mut self) {
        self.release_all();
    }
}
