//! This PC's own mouse and keyboard while it is the main computer: low-level hooks on a thread
//! that exists only then. Windows removes a hook that answers slowly, so the thread only asks
//! `crosspad_core::capture` what to do and queues the result for the network thread.

use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, AtomicIsize, AtomicU8, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::thread::JoinHandle;

use crosspad_core::capture::{Capture, Seen, SysKey};
use crosspad_core::frame::Edge;
use crosspad_core::geometry::Point;
use crosspad_core::pc::Input;
use mio::Waker;
use windows::core::w;
use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::{
    GetCurrentThread, SetThreadPriority, THREAD_PRIORITY_HIGHEST,
};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    GetAsyncKeyState, MapVirtualKeyW, MAPVK_VK_TO_VSC_EX, VK_LBUTTON, VK_MBUTTON, VK_RBUTTON,
    VK_XBUTTON1, VK_XBUTTON2,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetMessageW,
    PostMessageW, PostQuitMessage, RegisterClassW, SetCursor, SetCursorPos,
    SetLayeredWindowAttributes, SetWindowPos, SetWindowsHookExW, ShowWindow, UnhookWindowsHookEx,
    HC_ACTION, HHOOK, HWND_TOPMOST, KBDLLHOOKSTRUCT, LLKHF_EXTENDED, LWA_ALPHA, MSG,
    MSLLHOOKSTRUCT, SWP_NOACTIVATE, SWP_SHOWWINDOW, SW_HIDE, WH_KEYBOARD_LL, WH_MOUSE_LL, WM_APP,
    WM_CLOSE, WM_DESTROY, WM_DISPLAYCHANGE, WM_KEYDOWN, WM_LBUTTONDOWN, WM_LBUTTONUP,
    WM_MBUTTONDOWN, WM_MBUTTONUP, WM_MOUSEHWHEEL, WM_MOUSEMOVE, WM_MOUSEWHEEL, WM_RBUTTONDOWN,
    WM_RBUTTONUP, WM_SETCURSOR, WM_SYSKEYDOWN, WM_XBUTTONDOWN, WM_XBUTTONUP, WNDCLASSW,
    WS_EX_LAYERED, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP,
};

use crate::inject::{self, OURS};

const WM_COVER: u32 = WM_APP + 1;
const WM_UNCOVER: u32 = WM_APP + 2;
/// The window that hides the cursor only has to be under it.
const COVER: i32 = 9;

/// Shared with the hook thread, which reads it on every event.
#[derive(Default)]
struct Control {
    remote: AtomicBool,
    /// 0 none, otherwise the `Edge` that faces the Mac.
    edge: AtomicU8,
    window: AtomicIsize,
}

struct State {
    capture: Capture,
    control: Arc<Control>,
    tx: Sender<Input>,
    waker: Arc<Waker>,
}

thread_local! {
    static STATE: RefCell<Option<State>> = const { RefCell::new(None) };
}

/// Runs `f` on the hook thread's state and queues what it reports. True: swallow the event.
fn decide(f: impl FnOnce(&mut Capture) -> Seen) -> bool {
    STATE.with(|s| {
        let Ok(mut s) = s.try_borrow_mut() else {
            return false;
        };
        let Some(s) = s.as_mut() else { return false };
        s.capture
            .set_remote(s.control.remote.load(Ordering::SeqCst));
        s.capture
            .set_edge(match s.control.edge.load(Ordering::SeqCst) {
                1 => Some(Edge::Left),
                2 => Some(Edge::Right),
                _ => None,
            });
        let was_remote = s.capture.is_remote();
        let seen = f(&mut s.capture);
        if was_remote && !s.capture.is_remote() {
            // The emergency shortcut works even if the network thread is stuck.
            s.control.remote.store(false, Ordering::SeqCst);
        }
        if !seen.inputs.is_empty() {
            for i in seen.inputs {
                let _ = s.tx.send(i);
            }
            let _ = s.waker.wake();
        }
        seen.swallow
    })
}

unsafe extern "system" fn mouse_hook(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        // SAFETY: Windows passes a valid structure for the length of the call.
        let e = unsafe { &*(l.0 as *const MSLLHOOKSTRUCT) };
        let high = (e.mouseData >> 16) as i16;
        let x_button = if high == 1 { 8 } else { 16 };
        let button = |bit, down| decide(|c| c.button(bit, down));
        let swallow = e.dwExtraInfo != OURS
            && match w.0 as u32 {
                WM_MOUSEMOVE => {
                    let to = Point::new(e.pt.x, e.pt.y);
                    decide(|c| c.moved(inject::cursor(), to, e.time))
                }
                WM_LBUTTONDOWN => button(1, true),
                WM_LBUTTONUP => button(1, false),
                WM_RBUTTONDOWN => button(2, true),
                WM_RBUTTONUP => button(2, false),
                WM_MBUTTONDOWN => button(4, true),
                WM_MBUTTONUP => button(4, false),
                WM_XBUTTONDOWN => button(x_button, true),
                WM_XBUTTONUP => button(x_button, false),
                WM_MOUSEWHEEL => decide(|c| c.wheel(high, 0)),
                WM_MOUSEHWHEEL => decide(|c| c.wheel(0, high)),
                _ => false,
            };
        if swallow {
            return LRESULT(1);
        }
    }
    // SAFETY: passes the same arguments on.
    unsafe { CallNextHookEx(None, code, w, l) }
}

unsafe extern "system" fn key_hook(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        // SAFETY: as above.
        let e = unsafe { &*(l.0 as *const KBDLLHOOKSTRUCT) };
        let mut key = SysKey {
            vk: e.vkCode,
            scan: e.scanCode,
            extended: e.flags.contains(LLKHF_EXTENDED),
        };
        if key.scan == 0 {
            // Some programs send only the virtual key; find where it is on the keyboard.
            // SAFETY: no preconditions.
            let found = unsafe { MapVirtualKeyW(key.vk, MAPVK_VK_TO_VSC_EX) };
            key.scan = found & 0xFF;
            key.extended |= found >> 8 == 0xE0;
        }
        let down = matches!(w.0 as u32, WM_KEYDOWN | WM_SYSKEYDOWN);
        if e.dwExtraInfo != OURS && decide(|c| c.key(key, down, e.time)) {
            return LRESULT(1);
        }
    }
    // SAFETY: passes the same arguments on.
    unsafe { CallNextHookEx(None, code, w, l) }
}

/// A window of a few almost invisible pixels under the still cursor that shows no cursor. It
/// belongs to this process, so if Crosspad dies the cursor is back by itself.
unsafe extern "system" fn cover_proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    // SAFETY: all calls act on this window, on its own thread.
    unsafe {
        match m {
            WM_COVER => {
                let p = inject::cursor();
                let _ = SetWindowPos(
                    h,
                    Some(HWND_TOPMOST),
                    p.x - COVER / 2,
                    p.y - COVER / 2,
                    COVER,
                    COVER,
                    SWP_NOACTIVATE | SWP_SHOWWINDOW,
                );
                // Makes Windows ask the new window which cursor to show.
                let _ = SetCursorPos(p.x, p.y);
                LRESULT(0)
            }
            WM_UNCOVER => {
                let _ = ShowWindow(h, SW_HIDE);
                LRESULT(0)
            }
            WM_SETCURSOR => {
                SetCursor(None);
                LRESULT(1)
            }
            WM_DISPLAYCHANGE => {
                let desktop = inject::desktop();
                STATE.with(|s| {
                    if let Ok(Some(s)) = s.try_borrow_mut().as_deref_mut() {
                        s.capture.set_desktop(desktop);
                    }
                });
                LRESULT(0)
            }
            WM_CLOSE => {
                let _ = DestroyWindow(h);
                LRESULT(0)
            }
            WM_DESTROY => {
                PostQuitMessage(0);
                LRESULT(0)
            }
            _ => DefWindowProcW(h, m, w, l),
        }
    }
}

fn buttons_held() -> u8 {
    [VK_LBUTTON, VK_RBUTTON, VK_MBUTTON, VK_XBUTTON1, VK_XBUTTON2]
        .iter()
        .enumerate()
        // SAFETY: no preconditions.
        .filter(|(_, vk)| unsafe { GetAsyncKeyState(vk.0.into()) } < 0)
        .fold(0, |held, (i, _)| held | 1 << i)
}

struct Hooks([HHOOK; 2]);

impl Drop for Hooks {
    fn drop(&mut self) {
        for h in self.0 {
            // SAFETY: installed by this thread.
            unsafe {
                let _ = UnhookWindowsHookEx(h);
            }
        }
    }
}

/// SAFETY: call on the thread that will run the message loop.
unsafe fn install() -> windows::core::Result<(HWND, Hooks)> {
    unsafe {
        let module = GetModuleHandleW(None)?;
        // Fails harmlessly when an earlier capture registered it.
        RegisterClassW(&WNDCLASSW {
            lpfnWndProc: Some(cover_proc),
            hInstance: module.into(),
            lpszClassName: w!("CrosspadCover"),
            ..Default::default()
        });
        let window = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
            w!("CrosspadCover"),
            w!("Crosspad"),
            WS_POPUP,
            0,
            0,
            COVER,
            COVER,
            None,
            None,
            Some(module.into()),
            None,
        )?;
        // Alpha 1, not 0: a fully transparent window does not receive the cursor.
        SetLayeredWindowAttributes(window, COLORREF(0), 1, LWA_ALPHA)?;
        let mouse = SetWindowsHookExW(WH_MOUSE_LL, Some(mouse_hook), Some(module.into()), 0)?;
        match SetWindowsHookExW(WH_KEYBOARD_LL, Some(key_hook), Some(module.into()), 0) {
            Ok(keys) => Ok((window, Hooks([mouse, keys]))),
            Err(e) => {
                let _ = UnhookWindowsHookEx(mouse);
                Err(e)
            }
        }
    }
}

/// The hooks while they are installed. Dropping it removes them and shows the cursor.
pub struct HookThread {
    control: Arc<Control>,
    rx: Receiver<Input>,
    thread: Option<JoinHandle<()>>,
}

impl HookThread {
    pub fn start(waker: Arc<Waker>) -> Result<HookThread, String> {
        let control = Arc::new(Control::default());
        let (tx, rx) = channel();
        let (ready, started) = channel();
        let shared = control.clone();
        let thread = std::thread::Builder::new()
            .name("crosspad-input".into())
            .spawn(move || {
                // SAFETY: the window and the hooks are made, used and removed on this thread.
                unsafe {
                    let _ = SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
                    STATE.with(|s| {
                        *s.borrow_mut() = Some(State {
                            capture: Capture::new(inject::desktop(), buttons_held()),
                            control: shared.clone(),
                            tx,
                            waker,
                        });
                    });
                    let _hooks = match install() {
                        Ok((window, hooks)) => {
                            shared.window.store(window.0 as isize, Ordering::SeqCst);
                            let _ = ready.send(Ok(()));
                            hooks
                        }
                        Err(e) => {
                            let _ = ready.send(Err(e.to_string()));
                            return;
                        }
                    };
                    let mut msg = MSG::default();
                    while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                        DispatchMessageW(&msg);
                    }
                }
            })
            .map_err(|e| e.to_string())?;
        started
            .recv()
            .map_err(|_| "the input thread ended".to_string())??;
        Ok(HookThread {
            control,
            rx,
            thread: Some(thread),
        })
    }

    fn post(&self, msg: u32) {
        let window = HWND(self.control.window.load(Ordering::SeqCst) as *mut _);
        // SAFETY: posting to a window that is gone only fails.
        unsafe {
            let _ = PostMessageW(Some(window), msg, WPARAM(0), LPARAM(0));
        }
    }

    pub fn next(&self) -> Option<Input> {
        self.rx.try_recv().ok()
    }

    pub fn set_edge(&self, edge: Option<Edge>) {
        self.control
            .edge
            .store(edge.map_or(0, |e| e as u8), Ordering::SeqCst);
    }

    /// The cursor went to the Mac: keep every event and hide it here.
    pub fn leave(&self) {
        self.control.remote.store(true, Ordering::SeqCst);
        self.post(WM_COVER);
    }

    pub fn come_back(&self) {
        self.control.remote.store(false, Ordering::SeqCst);
        self.post(WM_UNCOVER);
    }
}

impl Drop for HookThread {
    fn drop(&mut self) {
        self.come_back();
        self.post(WM_CLOSE);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}
