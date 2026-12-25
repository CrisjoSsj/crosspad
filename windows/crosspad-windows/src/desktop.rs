//! When Windows does not let this program control the screen: a secure desktop (lock screen,
//! administrator prompt) or a window that runs with more privileges than Crosspad.
//!
//! `SendInput` reports success over an administrator window and the hooks go blind, so nothing
//! else would tell. Two WinEvents say when to look again; nothing polls.

use windows::core::{Owned, PWSTR};
use windows::Win32::Foundation::{HANDLE, HWND};
use windows::Win32::Security::{
    GetSidSubAuthority, GetSidSubAuthorityCount, GetTokenInformation, TokenIntegrityLevel,
    TOKEN_MANDATORY_LABEL, TOKEN_QUERY,
};
use windows::Win32::System::StationsAndDesktops::{
    CloseDesktop, GetUserObjectInformationW, OpenInputDesktop, DESKTOP_CONTROL_FLAGS,
    DESKTOP_READOBJECTS, UOI_NAME,
};
use windows::Win32::System::Threading::{
    GetCurrentProcess, OpenProcess, OpenProcessToken, PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows::Win32::UI::Accessibility::{
    SetWinEventHook, UnhookWinEvent, HWINEVENTHOOK, WINEVENTPROC,
};
use windows::Win32::UI::WindowsAndMessaging::{
    GetForegroundWindow, GetWindowThreadProcessId, EVENT_SYSTEM_DESKTOPSWITCH,
    EVENT_SYSTEM_FOREGROUND, WINEVENT_OUTOFCONTEXT,
};

/// The desktop that receives input is not the person's own one.
pub fn is_secure() -> bool {
    // SAFETY: the handle is closed below; `name` is large enough for any desktop name and its
    // size is passed along.
    unsafe {
        let Ok(desk) = OpenInputDesktop(DESKTOP_CONTROL_FLAGS(0), false, DESKTOP_READOBJECTS)
        else {
            return true;
        };
        let mut name = [0u16; 64];
        let read = GetUserObjectInformationW(
            HANDLE(desk.0),
            UOI_NAME,
            Some(name.as_mut_ptr().cast()),
            size_of_val(&name) as u32,
            None,
        );
        let _ = CloseDesktop(desk);
        // SAFETY: the buffer is zeroed, so the string ends inside it.
        read.is_err() || PWSTR(name.as_mut_ptr()).to_string().ok().as_deref() != Some("Default")
    }
}

/// The mandatory integrity level of a process; `None` when Windows does not let us ask.
fn integrity(process: HANDLE) -> Option<u32> {
    // SAFETY: the token handle is owned and closed on return. The buffer is aligned for the
    // structure and its size is given; the SID pointer points inside the buffer.
    unsafe {
        let mut token = HANDLE::default();
        OpenProcessToken(process, TOKEN_QUERY, &mut token).ok()?;
        let token = Owned::new(token);
        let mut buf = [0u64; 16];
        let mut len = 0u32;
        GetTokenInformation(
            *token,
            TokenIntegrityLevel,
            Some(buf.as_mut_ptr().cast()),
            size_of_val(&buf) as u32,
            &mut len,
        )
        .ok()?;
        let label = &*(buf.as_ptr() as *const TOKEN_MANDATORY_LABEL);
        let last = u32::from(*GetSidSubAuthorityCount(label.Label.Sid)).checked_sub(1)?;
        Some(*GetSidSubAuthority(label.Label.Sid, last))
    }
}

/// Windows drops our input to a process above ours. One we may not even ask about counts too.
fn is_above_us(pid: u32) -> bool {
    // SAFETY: the pseudo handle needs no closing; the opened one is owned.
    unsafe {
        let Some(ours) = integrity(GetCurrentProcess()) else {
            return false;
        };
        let Ok(process) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else {
            return true;
        };
        let process = Owned::new(process);
        integrity(*process).is_none_or(|theirs| theirs > ours)
    }
}

/// Whether the window in front belongs to a process above ours. `None` while no window has the
/// focus, which happens for a moment on every change.
pub fn admin_window_in_front() -> Option<bool> {
    // SAFETY: no preconditions; a window that just closed gives pid 0.
    let (front, pid) = unsafe {
        let front: HWND = GetForegroundWindow();
        let mut pid = 0;
        GetWindowThreadProcessId(front, Some(&mut pid));
        (front, pid)
    };
    (!front.is_invalid() && pid != 0).then(|| is_above_us(pid))
}

/// Calls `on_event` on this thread's message loop when the focus or the desktop changes.
pub struct Watch(Vec<HWINEVENTHOOK>);

impl Watch {
    pub fn start(on_event: WINEVENTPROC) -> Watch {
        let hooks = [EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_DESKTOPSWITCH].map(|event| {
            // SAFETY: out of context: Windows calls back on this thread, never inside others.
            unsafe { SetWinEventHook(event, event, None, on_event, 0, 0, WINEVENT_OUTOFCONTEXT) }
        });
        Watch(hooks.into_iter().filter(|h| !h.is_invalid()).collect())
    }

    /// False when Windows refused one of them, so the app would miss a change.
    pub fn complete(&self) -> bool {
        self.0.len() == 2
    }
}

impl Drop for Watch {
    fn drop(&mut self) {
        for h in self.0.drain(..) {
            // SAFETY: hooks made by this thread.
            unsafe {
                let _ = UnhookWinEvent(h);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn this_process_is_not_above_itself() {
        assert!(!is_above_us(std::process::id()));
    }

    #[test]
    fn a_system_process_is_above_an_ordinary_one() {
        // SAFETY: pseudo handle.
        let ours = integrity(unsafe { GetCurrentProcess() }).expect("own integrity");
        const HIGH: u32 = 0x3000;
        if ours < HIGH {
            assert!(is_above_us(4), "the System process");
        }
    }
}
