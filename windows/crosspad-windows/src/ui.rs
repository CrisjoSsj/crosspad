//! The UI thread: a tray icon with its menu, the pairing dialogs, and the Windows events that
//! make the desktop unavailable (lock, sleep). There is no main window.

use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;

use crosspad_core::frame::Main;
use crosspad_core::pairing::Bytes32;
use crosspad_core::pc::{Choice, Input, Pc, Status};
use mio::Waker;
use rustls::ServerConfig;
use windows::core::{w, BOOL, HRESULT, HSTRING, PCWSTR};
use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, S_FALSE, S_OK, WPARAM};
use windows::Win32::Graphics::Gdi::{
    CreateBitmap, CreateDIBSection, DeleteObject, BITMAPINFO, BITMAPINFOHEADER, BI_RGB,
    DIB_RGB_COLORS, HGDIOBJ,
};
use windows::Win32::System::Com::{CoInitializeEx, COINIT_APARTMENTTHREADED};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::RemoteDesktop::{
    WTSRegisterSessionNotification, NOTIFY_FOR_THIS_SESSION,
};
use windows::Win32::UI::Accessibility::HWINEVENTHOOK;
use windows::Win32::UI::Controls::{
    TaskDialogIndirect, TASKDIALOGCONFIG, TASKDIALOG_BUTTON, TASKDIALOG_COMMON_BUTTON_FLAGS,
    TDCBF_CANCEL_BUTTON, TDCBF_CLOSE_BUTTON, TDE_CONTENT, TDF_ALLOW_DIALOG_CANCELLATION,
    TDM_CLICK_BUTTON, TDM_ENABLE_BUTTON, TDM_SET_ELEMENT_TEXT, TDN_BUTTON_CLICKED, TDN_CREATED,
    TDN_DESTROYED,
};
use windows::Win32::UI::Shell::{
    ShellExecuteW, Shell_NotifyIconW, NIF_ICON, NIF_INFO, NIF_MESSAGE, NIF_SHOWTIP, NIF_TIP,
    NIIF_INFO, NIM_ADD, NIM_DELETE, NIM_MODIFY, NIM_SETVERSION, NIN_SELECT, NOTIFYICONDATAW,
    NOTIFYICON_VERSION_4,
};
use windows::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, CreateIconIndirect, CreatePopupMenu, CreateWindowExW, DefWindowProcW, DestroyMenu,
    DestroyWindow, DispatchMessageW, GetMessageW, KillTimer, MessageBoxW, PostMessageW,
    PostQuitMessage, RegisterClassW, RegisterWindowMessageW, SendMessageW, SetForegroundWindow,
    SetTimer, TrackPopupMenu, TranslateMessage, HICON, HMENU, ICONINFO, IDCANCEL, MB_ICONERROR,
    MB_OK, MF_CHECKED, MF_GRAYED, MF_POPUP, MF_SEPARATOR, MF_STRING, MSG, SW_SHOWNORMAL,
    TPM_BOTTOMALIGN, TPM_NONOTIFY, TPM_RETURNCMD, TPM_RIGHTBUTTON, WINDOW_EX_STYLE, WM_APP,
    WM_CONTEXTMENU, WM_DESTROY, WM_ENDSESSION, WM_NULL, WM_POWERBROADCAST, WM_TIMER,
    WM_WTSSESSION_CHANGE, WNDCLASSW, WS_OVERLAPPED,
};

use crate::autostart::Autostart;
use crate::desktop;
use crate::net::{self, Command, Exposure, Net, Shared};
use crate::netcheck;
use crate::store::log;
use crate::text::{lang, Text};

pub const WM_TRAY: u32 = WM_APP + 1;
pub const WM_STATUS: u32 = WM_APP + 2;
pub const WM_SHOWCODE: u32 = WM_APP + 3;
pub const WM_HIDECODE: u32 = WM_APP + 4;
pub const WM_NETDIED: u32 = WM_APP + 5;
const WM_DESKTOP: u32 = WM_APP + 6;
const WM_NETWORK: u32 = WM_APP + 7;

const ID_SHARE: usize = 1;
const ID_MAIN_PC: usize = 2;
const ID_MAIN_MAC: usize = 3;
const ID_PAIR: usize = 4;
const ID_PRIVATE: usize = 5;
const ID_QUIT: usize = 6;
const ID_AUTOSTART: usize = 7;

const BUTTON_MATCH: i32 = 100;
const BUTTON_CONTINUE: i32 = 101;
const BUTTON_SETTINGS: i32 = 102;

const NIN_KEYSELECT: u32 = NIN_SELECT | 1;
const WTS_SESSION_LOCK: usize = 7;
const WTS_SESSION_UNLOCK: usize = 8;
const PBT_APMSUSPEND: usize = 4;
const PBT_APMRESUMESUSPEND: usize = 7;
const PBT_APMRESUMEAUTOMATIC: usize = 0x12;

const TIMER_DESKTOP: usize = 1;
const TIMER_NETWORK: usize = 2;
/// A switch of desktop is announced while it happens; look once more when it is over.
const DESKTOP_SETTLES_MS: u32 = 400;
/// Joining a network fires several events; answer them once.
const NETWORK_SETTLES_MS: u32 = 1_500;

/// A window handle the network thread can post to.
#[derive(Clone, Copy)]
pub struct UiPost(isize);

impl UiPost {
    pub fn post(&self, msg: u32) {
        // SAFETY: posting to a window that may already be gone is harmless.
        unsafe {
            let _ = PostMessageW(Some(HWND(self.0 as *mut _)), msg, WPARAM(0), LPARAM(0));
        }
    }
}

struct App {
    hwnd: HWND,
    tx: Sender<Command>,
    waker: Arc<Waker>,
    shared: Arc<Mutex<Shared>>,
    text: Text,
    icon_on: HICON,
    icon_off: HICON,
    net: Option<JoinHandle<()>>,
    taskbar_created: u32,
    locked: bool,
    asleep: bool,
    /// The lock screen or an administrator prompt has the screen.
    secure: bool,
    /// An administrator window has the focus.
    admin: bool,
    public: bool,
    stopped: bool,
    code_dialog: bool,
}

thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

/// The open code dialog, so the network thread's "hide" can close it.
static DIALOG: AtomicIsize = AtomicIsize::new(0);
/// Where the callbacks that carry no context post to.
static WINDOW: AtomicIsize = AtomicIsize::new(0);
static CLOSING_BY_PROGRAM: AtomicBool = AtomicBool::new(false);

/// Short borrows only: modal loops (menus, dialogs) re-enter the window procedure.
fn with_app<R>(f: impl FnOnce(&mut App) -> R) -> Option<R> {
    APP.with(|a| a.try_borrow_mut().ok().and_then(|mut a| a.as_mut().map(f)))
}

fn send(cmd: Command) {
    with_app(|a| {
        if a.tx.send(cmd).is_ok() {
            let _ = a.waker.wake();
        }
    });
}

/// Copies `s` into a fixed Win32 buffer, cut to fit, always ending in a 0.
fn wide_into(dst: &mut [u16], s: &str) {
    let room = dst.len() - 1;
    let mut n = 0;
    for (d, c) in dst.iter_mut().zip(s.encode_utf16().take(room)) {
        *d = c;
        n += 1;
    }
    dst[n] = 0;
}

// ---- icon ----------------------------------------------------------------------------------

/// A pointer on a rounded square: blue while sharing, grey when switched off.
fn make_icon(on: bool) -> HICON {
    const S: i32 = 32;
    let arrow = [
        (10.0, 7.0),
        (10.0, 24.0),
        (14.5, 19.5),
        (17.5, 26.0),
        (20.5, 24.5),
        (17.5, 18.5),
        (23.0, 18.5),
    ];
    let inside_arrow = |x: f64, y: f64| {
        let mut c = false;
        let mut j = arrow.len() - 1;
        for i in 0..arrow.len() {
            let (xi, yi) = arrow[i];
            let (xj, yj) = arrow[j];
            if (yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi {
                c = !c;
            }
            j = i;
        }
        c
    };
    let (r, g, b) = if on {
        (37u8, 99u8, 235u8)
    } else {
        (120u8, 120u8, 120u8)
    };
    let bmi = BITMAPINFO {
        bmiHeader: BITMAPINFOHEADER {
            biSize: size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: S,
            biHeight: -S,
            biPlanes: 1,
            biBitCount: 32,
            biCompression: BI_RGB.0,
            ..Default::default()
        },
        ..Default::default()
    };
    // SAFETY: the DIB section is S × S × 4 bytes; every write stays inside it.
    unsafe {
        let mut bits: *mut core::ffi::c_void = std::ptr::null_mut();
        let Ok(color) = CreateDIBSection(None, &bmi, DIB_RGB_COLORS, &mut bits, None, 0) else {
            return HICON::default();
        };
        let px = std::slice::from_raw_parts_mut(bits as *mut u32, (S * S) as usize);
        for y in 0..S {
            for x in 0..S {
                let (fx, fy) = (f64::from(x) + 0.5, f64::from(y) + 0.5);
                // Rounded square with a 7 px corner radius.
                let dx = (fx - 16.0).abs() - 8.5;
                let dy = (fy - 16.0).abs() - 8.5;
                let outside = (dx.max(0.0).powi(2) + dy.max(0.0).powi(2)).sqrt() - 7.0;
                let alpha = (0.5 - outside).clamp(0.0, 1.0);
                let (pr, pg, pb) = if inside_arrow(fx, fy) {
                    (255u8, 255u8, 255u8)
                } else {
                    (r, g, b)
                };
                let a = (alpha * 255.0) as u32;
                px[(y * S + x) as usize] =
                    (a << 24) | (u32::from(pr) << 16) | (u32::from(pg) << 8) | u32::from(pb);
            }
        }
        let mask = CreateBitmap(S, S, 1, 1, None);
        let info = ICONINFO {
            fIcon: BOOL(1),
            xHotspot: 0,
            yHotspot: 0,
            hbmMask: mask,
            hbmColor: color,
        };
        let icon = CreateIconIndirect(&info).unwrap_or_default();
        let _ = DeleteObject(HGDIOBJ(mask.0));
        let _ = DeleteObject(HGDIOBJ(color.0));
        icon
    }
}

// ---- tray ----------------------------------------------------------------------------------

fn tray_data(hwnd: HWND) -> NOTIFYICONDATAW {
    NOTIFYICONDATAW {
        cbSize: size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: hwnd,
        uID: 1,
        ..Default::default()
    }
}

fn status_line(a: &App) -> (String, bool) {
    if a.stopped {
        return (a.text.stopped().to_string(), false);
    }
    let Ok(s) = a.shared.lock() else {
        return (a.text.stopped().to_string(), false);
    };
    (
        a.text.status(&s, a.admin, a.public),
        s.status != Status::Off,
    )
}

fn tray_add(a: &App) {
    let (line, on) = status_line(a);
    let mut nid = tray_data(a.hwnd);
    nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
    nid.uCallbackMessage = WM_TRAY;
    nid.hIcon = if on { a.icon_on } else { a.icon_off };
    wide_into(&mut nid.szTip, &format!("Crosspad: {line}"));
    // SAFETY: `nid` is fully initialised for this call.
    unsafe {
        let _ = Shell_NotifyIconW(NIM_ADD, &nid);
        nid.Anonymous.uVersion = NOTIFYICON_VERSION_4;
        let _ = Shell_NotifyIconW(NIM_SETVERSION, &nid);
    }
}

fn tray_refresh(a: &App) {
    let (line, on) = status_line(a);
    let mut nid = tray_data(a.hwnd);
    nid.uFlags = NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    nid.hIcon = if on { a.icon_on } else { a.icon_off };
    wide_into(&mut nid.szTip, &format!("Crosspad: {line}"));
    // SAFETY: as above.
    unsafe {
        let _ = Shell_NotifyIconW(NIM_MODIFY, &nid);
    }
}

fn balloon(title: &str, body: &str) {
    with_app(|a| {
        let mut nid = tray_data(a.hwnd);
        nid.uFlags = NIF_INFO;
        nid.dwInfoFlags = NIIF_INFO;
        wide_into(&mut nid.szInfoTitle, title);
        wide_into(&mut nid.szInfo, body);
        // SAFETY: as above.
        unsafe {
            let _ = Shell_NotifyIconW(NIM_MODIFY, &nid);
        }
    });
}

// ---- dialogs -------------------------------------------------------------------------------

/// A native task dialog: keyboard and Narrator work as in any Windows dialog.
fn ask(
    title: &str,
    body: &str,
    buttons: &[(i32, &str)],
    common: TASKDIALOG_COMMON_BUTTON_FLAGS,
) -> i32 {
    let hwnd = with_app(|a| a.hwnd).unwrap_or_default();
    let labels: Vec<HSTRING> = buttons.iter().map(|(_, t)| HSTRING::from(*t)).collect();
    let list: Vec<TASKDIALOG_BUTTON> = buttons
        .iter()
        .zip(&labels)
        .map(|((id, _), l)| TASKDIALOG_BUTTON {
            nButtonID: *id,
            pszButtonText: PCWSTR(l.as_ptr()),
        })
        .collect();
    let title = HSTRING::from(title);
    let body = HSTRING::from(body);
    let config = TASKDIALOGCONFIG {
        cbSize: size_of::<TASKDIALOGCONFIG>() as u32,
        hwndParent: hwnd,
        dwFlags: TDF_ALLOW_DIALOG_CANCELLATION,
        dwCommonButtons: common,
        pszWindowTitle: w!("Crosspad"),
        pszMainInstruction: PCWSTR(title.as_ptr()),
        pszContent: PCWSTR(body.as_ptr()),
        cButtons: list.len() as u32,
        pButtons: list.as_ptr(),
        nDefaultButton: buttons.first().map(|b| b.0).unwrap_or(0),
        ..Default::default()
    };
    let mut pressed = IDCANCEL.0;
    // SAFETY: every pointer in `config` refers to locals that outlive the modal call.
    unsafe {
        if TaskDialogIndirect(&config, Some(&mut pressed), None, None).is_err() {
            return IDCANCEL.0;
        }
    }
    pressed
}

unsafe extern "system" fn code_callback(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    _: LPARAM,
    _: isize,
) -> HRESULT {
    if msg == TDN_CREATED.0 as u32 {
        DIALOG.store(hwnd.0 as isize, Ordering::SeqCst);
    } else if msg == TDN_DESTROYED.0 as u32 {
        DIALOG.store(0, Ordering::SeqCst);
    } else if msg == TDN_BUTTON_CLICKED.0 as u32 {
        if wparam.0 as i32 == BUTTON_MATCH {
            send(Command::Core(Input::ConfirmCode));
            let waiting = with_app(|a| HSTRING::from(a.text.code_waiting())).unwrap_or_default();
            // SAFETY: `hwnd` is this dialog; the string lives until the call returns.
            unsafe {
                SendMessageW(
                    hwnd,
                    TDM_ENABLE_BUTTON.0 as u32,
                    Some(WPARAM(BUTTON_MATCH as usize)),
                    Some(LPARAM(0)),
                );
                SendMessageW(
                    hwnd,
                    TDM_SET_ELEMENT_TEXT.0 as u32,
                    Some(WPARAM(TDE_CONTENT.0 as usize)),
                    Some(LPARAM(waiting.as_ptr() as isize)),
                );
            }
            // Stay open until the Mac answers or the attempt ends.
            return S_FALSE;
        }
        if !CLOSING_BY_PROGRAM.load(Ordering::SeqCst) {
            send(Command::Core(Input::CancelPairing));
        }
    }
    S_OK
}

fn show_code() {
    if DIALOG.load(Ordering::SeqCst) != 0 {
        return;
    }
    let Some((Some(title), body, matches, hwnd)) = with_app(|a| {
        let code = a.shared.lock().ok().and_then(|s| s.code.clone());
        a.code_dialog = true;
        (
            code.map(|c| a.text.code_title(&c)),
            a.text.code_body(),
            a.text.matches(),
            a.hwnd,
        )
    }) else {
        return;
    };
    let title = HSTRING::from(title);
    let body = HSTRING::from(body);
    let label = HSTRING::from(matches);
    let buttons = [TASKDIALOG_BUTTON {
        nButtonID: BUTTON_MATCH,
        pszButtonText: PCWSTR(label.as_ptr()),
    }];
    let config = TASKDIALOGCONFIG {
        cbSize: size_of::<TASKDIALOGCONFIG>() as u32,
        hwndParent: hwnd,
        dwFlags: TDF_ALLOW_DIALOG_CANCELLATION,
        dwCommonButtons: TDCBF_CANCEL_BUTTON,
        pszWindowTitle: w!("Crosspad"),
        pszMainInstruction: PCWSTR(title.as_ptr()),
        pszContent: PCWSTR(body.as_ptr()),
        cButtons: 1,
        pButtons: buttons.as_ptr(),
        nDefaultButton: BUTTON_MATCH,
        pfCallback: Some(code_callback),
        ..Default::default()
    };
    CLOSING_BY_PROGRAM.store(false, Ordering::SeqCst);
    // SAFETY: all pointers refer to locals that outlive the modal call.
    unsafe {
        let _ = SetForegroundWindow(hwnd);
        let _ = TaskDialogIndirect(&config, None, None, None);
    }
    after_code_dialog();
}

fn after_code_dialog() {
    let Some((saved, t)) = with_app(|a| {
        a.code_dialog = false;
        let saved = a
            .shared
            .lock()
            .ok()
            .and_then(|mut s| s.pairing_saved.take());
        (saved, a.text.lang)
    }) else {
        return;
    };
    let t = Text { lang: t };
    match saved {
        Some(true) => balloon(t.paired_title(), t.paired_body()),
        // A dialog, not a notification: Windows can silence those, and the person has to act.
        Some(false) => {
            ask(
                t.not_saved_title(),
                t.not_saved_body(),
                &[],
                TDCBF_CLOSE_BUTTON,
            );
        }
        None => balloon(t.not_paired_title(), t.not_paired_body()),
    }
}

fn hide_code() {
    let dialog = DIALOG.load(Ordering::SeqCst);
    if dialog != 0 {
        CLOSING_BY_PROGRAM.store(true, Ordering::SeqCst);
        // SAFETY: the dialog belongs to this thread and is still open.
        unsafe {
            SendMessageW(
                HWND(dialog as *mut _),
                TDM_CLICK_BUTTON.0 as u32,
                Some(WPARAM(IDCANCEL.0 as usize)),
                Some(LPARAM(0)),
            );
        }
    }
}

fn open_network_settings() {
    // SAFETY: opens the Settings app; no pointers outlive the call.
    unsafe {
        ShellExecuteW(
            None,
            w!("open"),
            w!("ms-settings:network-status"),
            None,
            None,
            SW_SHOWNORMAL,
        );
    }
}

/// Explain the firewall question first, then listen on the network only if it is private.
fn start_pairing() {
    let Some(t) = with_app(|a| {
        (
            a.text.firewall_title(),
            a.text.firewall_body(),
            a.text.continue_label(),
            a.text.public_title(),
            a.text.public_body(),
            a.text.open_settings(),
        )
    }) else {
        return;
    };
    if ask(t.0, t.1, &[(BUTTON_CONTINUE, t.2)], TDCBF_CANCEL_BUTTON) != BUTTON_CONTINUE {
        return;
    }
    let public = network_is_public();
    with_app(|a| a.public = public);
    if public {
        if ask(t.3, t.4, &[(BUTTON_SETTINGS, t.5)], TDCBF_CLOSE_BUTTON) == BUTTON_SETTINGS {
            open_network_settings();
        }
        with_app(|a| tray_refresh(a));
        return;
    }
    send(Command::Expose(Exposure::Network));
    send(Command::Core(Input::OpenPairing));
}

// ---- menu ----------------------------------------------------------------------------------

/// `true` when Windows cannot say, and for a test instance, which must stay on loopback.
fn network_is_public() -> bool {
    crate::test_port().is_some() || netcheck::any_public().unwrap_or(true)
}

fn recheck_network() {
    let public = network_is_public();
    let Some(exposure) = with_app(|a| {
        a.public = public;
        let (paired, pairing) = a
            .shared
            .lock()
            .map(|s| (s.paired, matches!(s.status, Status::Pairing { .. })))
            .unwrap_or_default();
        net::exposure_for(public, paired, pairing)
    }) else {
        return;
    };
    send(Command::Expose(exposure));
}

fn show_menu(x: i32, y: i32) {
    recheck_network();
    let Some((hwnd, items)) = with_app(|a| {
        let (line, on) = status_line(a);
        let main = a.shared.lock().map(|s| s.main).unwrap_or(Main::Mac);
        (
            a.hwnd,
            (
                line,
                on,
                main,
                a.public,
                a.text.share(),
                a.text.main_computer(),
                a.text.this_laptop(),
                a.text.the_mac(),
                a.text.pair(),
                a.text.make_private(),
                a.text.autostart(),
                a.text.quit(),
            ),
        )
    }) else {
        return;
    };
    let (
        line,
        on,
        main,
        public,
        share,
        main_label,
        laptop,
        mac,
        pair,
        private,
        autostart,
        quit_label,
    ) = items;
    let opens_at_start = starts_with_windows();
    // SAFETY: menus are created, shown modally and destroyed on this thread.
    let chosen = unsafe {
        let Ok(menu) = CreatePopupMenu() else { return };
        let Ok(sub) = CreatePopupMenu() else { return };
        let add = |m: HMENU, flags, id: usize, s: &str| {
            let s = HSTRING::from(s);
            let _ = AppendMenuW(m, flags, id, &s);
        };
        add(menu, MF_STRING | MF_GRAYED, 0, &line);
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null());
        add(
            menu,
            MF_STRING | if on { MF_CHECKED } else { MF_STRING },
            ID_SHARE,
            share,
        );
        let choice = |which| {
            let mark = if main == which { MF_CHECKED } else { MF_STRING };
            mark | if on { MF_STRING } else { MF_GRAYED }
        };
        add(sub, choice(Main::Pc), ID_MAIN_PC, laptop);
        add(sub, choice(Main::Mac), ID_MAIN_MAC, mac);
        add(menu, MF_POPUP, sub.0 as usize, main_label);
        add(
            menu,
            MF_STRING | if on { MF_STRING } else { MF_GRAYED },
            ID_PAIR,
            pair,
        );
        if public {
            add(menu, MF_STRING, ID_PRIVATE, private);
        }
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null());
        let mark = if opens_at_start {
            MF_CHECKED
        } else {
            MF_STRING
        };
        add(menu, mark, ID_AUTOSTART, autostart);
        add(menu, MF_STRING, ID_QUIT, quit_label);
        let _ = SetForegroundWindow(hwnd);
        let id = TrackPopupMenu(
            menu,
            TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN,
            x,
            y,
            None,
            hwnd,
            None,
        );
        let _ = PostMessageW(Some(hwnd), WM_NULL, WPARAM(0), LPARAM(0));
        let _ = DestroyMenu(menu);
        id.0 as usize
    };
    match chosen {
        ID_SHARE => send(Command::Core(if on {
            Input::SwitchOff
        } else {
            Input::SwitchOn
        })),
        ID_MAIN_PC => send(Command::Core(Input::ChooseMain(Main::Pc))),
        ID_MAIN_MAC => send(Command::Core(Input::ChooseMain(Main::Mac))),
        ID_PAIR => start_pairing(),
        ID_PRIVATE => open_network_settings(),
        ID_AUTOSTART => toggle_autostart(),
        ID_QUIT => quit(),
        _ => {}
    }
}

fn starts_with_windows() -> bool {
    std::env::current_exe().is_ok_and(|exe| Autostart::windows().is_on(&exe))
}

fn toggle_autostart() {
    let result = std::env::current_exe()
        .map_err(|e| e.to_string())
        .and_then(|exe| {
            let a = Autostart::windows();
            a.set(&exe, !a.is_on(&exe))
        });
    if let Err(e) = result {
        log(&format!("changing the automatic start failed: {e}"));
        let t = Text { lang: lang() };
        ask(
            t.autostart_failed_title(),
            t.autostart_failed_body(),
            &[],
            TDCBF_CLOSE_BUTTON,
        );
    }
}

fn quit() {
    send(Command::Core(Input::Quit));
    let (hwnd, net) = with_app(|a| (a.hwnd, a.net.take())).unwrap_or_default();
    if let Some(net) = net {
        // The network thread returns the cursor, says goodbye and releases input first.
        let _ = net.join();
    }
    // SAFETY: removing our own icon and window.
    unsafe {
        let _ = Shell_NotifyIconW(NIM_DELETE, &tray_data(hwnd));
        let _ = DestroyWindow(hwnd);
    }
}

fn set_blocked() {
    let blocked = with_app(|a| {
        tray_refresh(a);
        a.locked || a.asleep || a.secure || a.admin
    })
    .unwrap_or(false);
    send(Command::Core(Input::Blocked(blocked)));
}

/// Who has the screen now: the person's desktop, a secure one, or an administrator window.
fn look_at_desktop() {
    let secure = desktop::is_secure();
    let admin = desktop::admin_window_in_front();
    let changed = with_app(|a| {
        let was = (a.secure, a.admin);
        a.secure = secure;
        a.admin = admin.unwrap_or(a.admin);
        was != (a.secure, a.admin)
    });
    if changed == Some(true) {
        log(&format!(
            "secure desktop {secure}, administrator window {admin:?}"
        ));
        set_blocked();
    }
}

fn post_to_window(msg: u32) {
    UiPost(WINDOW.load(Ordering::SeqCst)).post(msg);
}

unsafe extern "system" fn desktop_event(
    _: HWINEVENTHOOK,
    _: u32,
    _: HWND,
    _: i32,
    _: i32,
    _: u32,
    _: u32,
) {
    post_to_window(WM_DESKTOP);
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match msg {
        WM_TRAY => {
            let event = (lparam.0 & 0xFFFF) as u32;
            if event == WM_CONTEXTMENU || event == NIN_SELECT || event == NIN_KEYSELECT {
                let x = (wparam.0 & 0xFFFF) as i16 as i32;
                let y = ((wparam.0 >> 16) & 0xFFFF) as i16 as i32;
                show_menu(x, y);
            }
            LRESULT(0)
        }
        WM_STATUS => {
            with_app(|a| tray_refresh(a));
            LRESULT(0)
        }
        WM_SHOWCODE => {
            show_code();
            LRESULT(0)
        }
        WM_HIDECODE => {
            hide_code();
            LRESULT(0)
        }
        WM_NETDIED => {
            let quitting = with_app(|a| {
                let quitting = a.net.is_none();
                a.stopped = !quitting;
                tray_refresh(a);
                quitting
            });
            if quitting == Some(false) {
                log("the network thread ended unexpectedly");
            }
            LRESULT(0)
        }
        WM_WTSSESSION_CHANGE => {
            match wparam.0 {
                WTS_SESSION_LOCK => with_app(|a| a.locked = true),
                // Somebody is there, so it is awake even if the resume message was lost.
                WTS_SESSION_UNLOCK => with_app(|a| (a.locked, a.asleep) = (false, false)),
                _ => return LRESULT(0),
            };
            set_blocked();
            LRESULT(0)
        }
        WM_POWERBROADCAST => {
            match wparam.0 {
                PBT_APMSUSPEND => {
                    with_app(|a| a.asleep = true);
                    set_blocked();
                }
                PBT_APMRESUMEAUTOMATIC | PBT_APMRESUMESUSPEND => {
                    with_app(|a| a.asleep = false);
                    send(Command::Core(Input::Woke));
                    set_blocked();
                    // The laptop may wake up somewhere else.
                    post_to_window(WM_NETWORK);
                }
                _ => {}
            }
            LRESULT(1)
        }
        WM_DESKTOP => {
            look_at_desktop();
            // SAFETY: a timer of our own window; setting it again only restarts it.
            unsafe { SetTimer(Some(hwnd), TIMER_DESKTOP, DESKTOP_SETTLES_MS, None) };
            LRESULT(0)
        }
        WM_NETWORK => {
            // SAFETY: as above.
            unsafe { SetTimer(Some(hwnd), TIMER_NETWORK, NETWORK_SETTLES_MS, None) };
            LRESULT(0)
        }
        WM_TIMER => {
            // SAFETY: each timer runs once.
            unsafe {
                let _ = KillTimer(Some(hwnd), wparam.0);
            }
            match wparam.0 {
                TIMER_DESKTOP => look_at_desktop(),
                TIMER_NETWORK => {
                    recheck_network();
                    send(Command::NetworkChanged);
                    with_app(|a| tray_refresh(a));
                }
                _ => {}
            }
            LRESULT(0)
        }
        // Signing out or shutting down: give the cursor back and release everything first.
        WM_ENDSESSION if wparam.0 != 0 => {
            quit();
            LRESULT(0)
        }
        WM_DESTROY => {
            // SAFETY: ends this thread's message loop.
            unsafe { PostQuitMessage(0) };
            LRESULT(0)
        }
        _ => {
            if with_app(|a| a.taskbar_created == msg) == Some(true) {
                // Explorer restarted: the icon must be added again.
                with_app(|a| tray_add(a));
                return LRESULT(0);
            }
            // SAFETY: default handling for everything else.
            unsafe { DefWindowProcW(hwnd, msg, wparam, lparam) }
        }
    }
}

pub fn fail(message: &str) {
    let text = Text { lang: lang() };
    let body = HSTRING::from(message);
    let title = HSTRING::from(text.startup_failed());
    // SAFETY: plain modal message box.
    unsafe {
        MessageBoxW(None, &body, &title, MB_OK | MB_ICONERROR);
    }
}

pub fn run(
    fingerprint: Bytes32,
    tls: Arc<ServerConfig>,
    paired: Option<Bytes32>,
    choice: Choice,
) -> Result<(), String> {
    // SAFETY: the window, class and tray all belong to this thread for its whole life.
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let instance = GetModuleHandleW(None).map_err(|e| e.to_string())?;
        let class = WNDCLASSW {
            lpfnWndProc: Some(wndproc),
            hInstance: instance.into(),
            lpszClassName: w!("CrosspadTray"),
            ..Default::default()
        };
        if RegisterClassW(&class) == 0 {
            return Err("RegisterClassW failed".into());
        }
        let hwnd = CreateWindowExW(
            WINDOW_EX_STYLE(0),
            w!("CrosspadTray"),
            w!("Crosspad"),
            WS_OVERLAPPED,
            0,
            0,
            0,
            0,
            None,
            None,
            Some(instance.into()),
            None,
        )
        .map_err(|e| e.to_string())?;
        if let Err(e) = WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION) {
            log(&format!("lock notifications unavailable: {e}"));
        }

        let public = network_is_public();
        let exposure = net::exposure_for(public, paired.is_some(), false);
        let shared = Arc::new(Mutex::new(Shared {
            status: Status::Off,
            paired: paired.is_some(),
            main: choice.main,
            toward: None,
            mac_accepts: true,
            hooks_failed: false,
            exposure,
            listen_failed: false,
            code: None,
            pairing_saved: None,
        }));
        let (poll, waker) = net::poll_and_waker().map_err(|e| e.to_string())?;
        let (tx, rx) = channel();
        let pc = Pc::new(fingerprint, paired, choice);
        let net = Net::new(
            poll,
            waker.clone(),
            rx,
            pc,
            tls,
            fingerprint,
            exposure,
            shared.clone(),
            UiPost(hwnd.0 as isize),
        );
        let handle = std::thread::Builder::new()
            .name("crosspad-net".into())
            .spawn(move || net.run())
            .map_err(|e| e.to_string())?;

        let app = App {
            hwnd,
            tx,
            waker,
            shared,
            text: Text { lang: lang() },
            icon_on: make_icon(true),
            icon_off: make_icon(false),
            net: Some(handle),
            taskbar_created: RegisterWindowMessageW(w!("TaskbarCreated")),
            locked: false,
            asleep: false,
            secure: false,
            admin: false,
            public,
            stopped: false,
            code_dialog: false,
        };
        tray_add(&app);
        APP.with(|a| *a.borrow_mut() = Some(app));
        WINDOW.store(hwnd.0 as isize, Ordering::SeqCst);
        let desktop_watch = desktop::Watch::start(Some(desktop_event));
        if !desktop_watch.complete() {
            log("administrator windows will not be noticed");
        }
        let _network_watch = netcheck::Watch::start(|| post_to_window(WM_NETWORK));
        look_at_desktop();
        log(&format!("started; exposure {exposure:?}"));
        // Debug builds only: pair the probe over loopback, which never leaves this PC, so the
        // walking skeleton can be tested without touching the network or the firewall.
        #[cfg(debug_assertions)]
        if std::env::args().any(|a| a == "--test-pairing") {
            log("test pairing over loopback");
            send(Command::Core(Input::OpenPairing));
        }

        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    Ok(())
}
