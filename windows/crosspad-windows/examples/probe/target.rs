//! A small window of the probe's own that writes down the input it receives, so clicks and keys
//! under test never land in somebody's program.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use windows::core::w;
use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DispatchMessageW, GetForegroundWindow, GetMessageW,
    RegisterClassW, SetForegroundWindow, ShowWindow, TranslateMessage, CS_DBLCLKS, MSG, SC_KEYMENU,
    SW_SHOWNOACTIVATE, WM_CHAR, WM_KEYDOWN, WM_KEYUP, WM_LBUTTONDBLCLK, WM_LBUTTONDOWN,
    WM_LBUTTONUP, WM_MBUTTONDOWN, WM_MBUTTONUP, WM_MOUSEHWHEEL, WM_MOUSEMOVE, WM_MOUSEWHEEL,
    WM_RBUTTONDOWN, WM_RBUTTONUP, WM_SYSCOMMAND, WM_SYSKEYDOWN, WM_SYSKEYUP, WM_XBUTTONDOWN,
    WM_XBUTTONUP, WNDCLASSW, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Seen {
    /// The button's bit in BUTTONS and where it happened, in client pixels.
    Button {
        bit: u8,
        down: bool,
        x: i32,
        y: i32,
    },
    DoubleClick,
    Dragged {
        x: i32,
    },
    Wheel {
        vertical: i32,
        horizontal: i32,
    },
    Key {
        scan: u8,
        extended: bool,
        down: bool,
        repeat: bool,
    },
    /// One UTF-16 unit of what was typed.
    Char(u16),
}

static MENU: AtomicBool = AtomicBool::new(false);
static TX: OnceLock<Sender<Seen>> = OnceLock::new();

pub struct Target {
    hwnd: isize,
    before: isize,
    rx: Receiver<Seen>,
}

unsafe extern "system" fn proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    let (x, y) = (l.0 as i16 as i32, (l.0 >> 16) as i16 as i32);
    let high = (w.0 >> 16) as i16 as i32;
    let button = |bit, down| Some(Seen::Button { bit, down, x, y });
    let seen = match m {
        WM_LBUTTONDOWN => button(1, true),
        WM_LBUTTONUP => button(1, false),
        WM_RBUTTONDOWN => button(2, true),
        WM_RBUTTONUP => button(2, false),
        WM_MBUTTONDOWN => button(4, true),
        WM_MBUTTONUP => button(4, false),
        WM_XBUTTONDOWN => button(if high == 1 { 8 } else { 16 }, true),
        WM_XBUTTONUP => button(if high == 1 { 8 } else { 16 }, false),
        WM_LBUTTONDBLCLK => Some(Seen::DoubleClick),
        WM_MOUSEMOVE if w.0 & 1 != 0 => Some(Seen::Dragged { x }),
        WM_MOUSEWHEEL => Some(Seen::Wheel {
            vertical: high,
            horizontal: 0,
        }),
        WM_MOUSEHWHEEL => Some(Seen::Wheel {
            vertical: 0,
            horizontal: high,
        }),
        WM_KEYDOWN | WM_SYSKEYDOWN | WM_KEYUP | WM_SYSKEYUP => Some(Seen::Key {
            scan: (l.0 >> 16) as u8,
            extended: l.0 & (1 << 24) != 0,
            down: matches!(m, WM_KEYDOWN | WM_SYSKEYDOWN),
            repeat: l.0 & (1 << 30) != 0,
        }),
        WM_CHAR => Some(Seen::Char(w.0 as u16)),
        // What a lone Alt becomes: open the window's menu. This window has none, so note it.
        WM_SYSCOMMAND if w.0 & 0xFFF0 == SC_KEYMENU as usize => {
            MENU.store(true, Ordering::SeqCst);
            return LRESULT(0);
        }
        // SAFETY: default handling for everything the test does not look at.
        _ => return unsafe { DefWindowProcW(h, m, w, l) },
    };
    if let (Some(s), Some(tx)) = (seen, TX.get()) {
        let _ = tx.send(s);
    }
    // Windows decides about a lone Alt here.
    if matches!(m, WM_KEYUP | WM_SYSKEYUP | WM_KEYDOWN | WM_SYSKEYDOWN) {
        // SAFETY: default handling.
        return unsafe { DefWindowProcW(h, m, w, l) };
    }
    LRESULT(0)
}

impl Target {
    /// 400 × 400 px at the left edge, centred on `y`, above the other windows, without the focus.
    pub fn open(y: i32) -> Result<Target, String> {
        let (tx, rx) = channel();
        TX.set(tx).map_err(|_| "only one target window")?;
        let (ready, opened) = channel();
        // SAFETY: the window belongs to the thread that runs its message loop.
        let before = unsafe { GetForegroundWindow() }.0 as isize;
        std::thread::spawn(move || unsafe {
            let Ok(module) = GetModuleHandleW(None) else {
                return;
            };
            RegisterClassW(&WNDCLASSW {
                style: CS_DBLCLKS,
                lpfnWndProc: Some(proc),
                hInstance: module.into(),
                lpszClassName: w!("CrosspadProbeTarget"),
                ..Default::default()
            });
            let made = CreateWindowExW(
                WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
                w!("CrosspadProbeTarget"),
                w!("Crosspad probe"),
                WS_POPUP,
                0,
                y - 200,
                400,
                400,
                None,
                None,
                Some(module.into()),
                None,
            );
            let Ok(hwnd) = made else { return };
            let _ = ShowWindow(hwnd, SW_SHOWNOACTIVATE);
            let _ = ready.send(hwnd.0 as isize);
            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                let _ = TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        });
        let hwnd = opened
            .recv_timeout(Duration::from_secs(3))
            .map_err(|_| "the target window did not open")?;
        Ok(Target { hwnd, before, rx })
    }

    pub fn has_focus(&self) -> bool {
        // SAFETY: no preconditions.
        unsafe { GetForegroundWindow() }.0 as isize == self.hwnd
    }

    /// Whether a lone Alt asked for the menu bar since the last call.
    pub fn menu_opened(&self) -> bool {
        MENU.swap(false, Ordering::SeqCst)
    }

    /// What arrived within `wait`.
    pub fn take(&self, wait: Duration) -> Vec<Seen> {
        let until = Instant::now() + wait;
        let mut out = Vec::new();
        while let Ok(s) = self
            .rx
            .recv_timeout(until.saturating_duration_since(Instant::now()))
        {
            out.push(s);
        }
        out
    }
}

impl Drop for Target {
    /// Gives the focus back to whoever had it.
    fn drop(&mut self) {
        if self.has_focus() {
            // SAFETY: a window that is gone makes the call fail, nothing else.
            unsafe {
                let _ = SetForegroundWindow(HWND(self.before as *mut _));
            }
        }
    }
}
