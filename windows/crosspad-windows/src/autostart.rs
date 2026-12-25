//! _Abrir al iniciar Windows_: the current user's `Run` key, off until the person turns it on.
//!
//! Task Manager keeps its own switch in `StartupApproved`. The menu shows what will really
//! happen, so both count.

use std::path::Path;

use windows::core::{w, HSTRING, PCWSTR};
use windows::Win32::Foundation::{ERROR_FILE_NOT_FOUND, ERROR_SUCCESS, WIN32_ERROR};
use windows::Win32::System::Registry::{
    RegDeleteKeyValueW, RegGetValueW, RegSetKeyValueW, HKEY_CURRENT_USER, REG_SZ,
    RRF_RT_REG_BINARY, RRF_RT_REG_SZ,
};

const VALUE: PCWSTR = w!("Crosspad");

pub struct Autostart {
    run: HSTRING,
    approved: HSTRING,
}

fn done(status: WIN32_ERROR) -> Result<(), String> {
    match status {
        // Deleting what is not there is what was asked for.
        ERROR_SUCCESS | ERROR_FILE_NOT_FOUND => Ok(()),
        e => Err(format!("registry error {}", e.0)),
    }
}

/// Quoted, because the path can have spaces.
fn command(exe: &Path) -> String {
    format!("\"{}\"", exe.display())
}

impl Autostart {
    pub fn windows() -> Autostart {
        Autostart::under(r"Software\Microsoft\Windows\CurrentVersion")
    }

    fn under(base: &str) -> Autostart {
        Autostart {
            run: format!(r"{base}\Run").into(),
            approved: format!(r"{base}\Explorer\StartupApproved\Run").into(),
        }
    }

    /// Whether Windows will open this very program. An entry for another copy does not count.
    pub fn is_on(&self, exe: &Path) -> bool {
        let mut text = [0u16; 1024];
        let mut size = size_of_val(&text) as u32;
        // SAFETY: the buffer and its size in bytes match; the call ends the string with a 0.
        let status = unsafe {
            RegGetValueW(
                HKEY_CURRENT_USER,
                &self.run,
                VALUE,
                RRF_RT_REG_SZ,
                None,
                Some(text.as_mut_ptr().cast()),
                Some(&mut size),
            )
        };
        let len = text.iter().position(|c| *c == 0).unwrap_or(0);
        status == ERROR_SUCCESS
            && String::from_utf16_lossy(&text[..len]).eq_ignore_ascii_case(&command(exe))
            && !self.is_disabled()
    }

    /// Task Manager writes 12 bytes; an odd first byte means the person disabled it there.
    fn is_disabled(&self) -> bool {
        let mut state = [0u8; 12];
        let mut size = state.len() as u32;
        // SAFETY: as above.
        let status = unsafe {
            RegGetValueW(
                HKEY_CURRENT_USER,
                &self.approved,
                VALUE,
                RRF_RT_REG_BINARY,
                None,
                Some(state.as_mut_ptr().cast()),
                Some(&mut size),
            )
        };
        status == ERROR_SUCCESS && state[0] & 1 == 1
    }

    pub fn set(&self, exe: &Path, on: bool) -> Result<(), String> {
        // SAFETY: the data pointer and its size in bytes describe `text`, ending 0 included.
        unsafe {
            if !on {
                return done(RegDeleteKeyValueW(HKEY_CURRENT_USER, &self.run, VALUE));
            }
            let text: Vec<u16> = command(exe).encode_utf16().chain([0]).collect();
            done(RegSetKeyValueW(
                HKEY_CURRENT_USER,
                &self.run,
                VALUE,
                REG_SZ.0,
                Some(text.as_ptr().cast()),
                size_of_val(&text[..]) as u32,
            ))?;
            // Turning it on here also undoes the switch in Task Manager.
            done(RegDeleteKeyValueW(HKEY_CURRENT_USER, &self.approved, VALUE))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::Win32::System::Registry::{RegDeleteTreeW, REG_BINARY};

    /// A key of the test's own: the person's startup programs are never touched.
    struct Scratch(String);

    impl Drop for Scratch {
        fn drop(&mut self) {
            // SAFETY: only the key this test created.
            unsafe {
                let _ = RegDeleteTreeW(HKEY_CURRENT_USER, &HSTRING::from(&self.0));
            }
        }
    }

    #[test]
    fn it_turns_on_and_off_and_respects_task_manager() {
        let scratch = Scratch(format!(r"Software\CrosspadTest-{}", std::process::id()));
        let a = Autostart::under(&scratch.0);
        let exe = Path::new(r"C:\Program Files\Crosspad\crosspad.exe");
        assert!(!a.is_on(exe), "off by default");
        a.set(exe, false).expect("turning off what is off");
        a.set(exe, true).expect("on");
        assert!(a.is_on(exe));
        assert!(!a.is_on(Path::new(r"C:\Other\crosspad.exe")));

        let disabled = [3u8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        // SAFETY: 12 valid bytes, in the test's own key.
        let status = unsafe {
            RegSetKeyValueW(
                HKEY_CURRENT_USER,
                &a.approved,
                VALUE,
                REG_BINARY.0,
                Some(disabled.as_ptr().cast()),
                12,
            )
        };
        assert_eq!(status, ERROR_SUCCESS);
        assert!(!a.is_on(exe), "Task Manager switched it off");
        a.set(exe, true).expect("on again");
        assert!(a.is_on(exe));
        a.set(exe, false).expect("off");
        assert!(!a.is_on(exe));
    }
}
