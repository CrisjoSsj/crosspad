//! What Crosspad keeps between runs, under `%APPDATA%\Crosspad`.
//!
//! The certificate key and the paired Mac's token hash are sealed with DPAPI. The log holds
//! states and errors only: never keys, codes or tokens.

use std::fs;
use std::io::Write;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::Instant;

use crosspad_core::frame::Main;
use crosspad_core::pairing::Bytes32;
use crosspad_core::pc::Choice;

use crate::dpapi;

const IDENTITY: &str = "identity.bin";
const PAIRING: &str = "pairing.bin";
const MAIN: &str = "main.txt";
const LOG: &str = "crosspad.log";
const LOG_LIMIT: u64 = 1 << 20;

pub fn dir() -> PathBuf {
    let base = std::env::var_os("APPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir);
    base.join("Crosspad")
}

fn path(name: &str) -> PathBuf {
    dir().join(name)
}

fn write(name: &str, bytes: &[u8]) -> std::io::Result<()> {
    fs::create_dir_all(dir())?;
    let tmp = path(&format!("{name}.tmp"));
    fs::write(&tmp, bytes)?;
    fs::rename(tmp, path(name))
}

/// The TLS certificate and its private key, made on first run.
pub struct Identity {
    pub cert_der: Vec<u8>,
    pub key_der: Vec<u8>,
}

impl Identity {
    pub fn fingerprint(&self) -> Bytes32 {
        let mut out = [0; 32];
        out.copy_from_slice(ring::digest::digest(&ring::digest::SHA256, &self.cert_der).as_ref());
        out
    }
}

pub fn load_or_create_identity() -> Result<Identity, String> {
    if let Ok(sealed) = fs::read(path(IDENTITY)) {
        match dpapi::unprotect(&sealed)
            .ok()
            .and_then(|plain| split_identity(&plain))
        {
            Some(id) => return Ok(id),
            // A new certificate means the Mac must pair again, so the old pairing goes too.
            None => {
                log("identity unreadable; making a new certificate and forgetting the pairing");
                let _ = fs::remove_file(path(PAIRING));
            }
        }
    }
    let made = rcgen::generate_simple_self_signed(vec!["crosspad.local".to_string()])
        .map_err(|e| format!("certificate: {e}"))?;
    let id = Identity {
        cert_der: made.cert.der().to_vec(),
        key_der: made.signing_key.serialize_der(),
    };
    let mut plain = Vec::with_capacity(4 + id.cert_der.len() + id.key_der.len());
    plain.extend_from_slice(&(id.cert_der.len() as u32).to_be_bytes());
    plain.extend_from_slice(&id.cert_der);
    plain.extend_from_slice(&id.key_der);
    let sealed = dpapi::protect(&plain).map_err(|e| format!("DPAPI: {e}"))?;
    write(IDENTITY, &sealed).map_err(|e| format!("saving the certificate: {e}"))?;
    log("new certificate made");
    Ok(id)
}

fn split_identity(plain: &[u8]) -> Option<Identity> {
    let len = u32::from_be_bytes(plain.get(..4)?.try_into().ok()?) as usize;
    let cert = plain.get(4..4 + len)?;
    let key = plain.get(4 + len..)?;
    (!key.is_empty()).then(|| Identity {
        cert_der: cert.to_vec(),
        key_der: key.to_vec(),
    })
}

pub fn load_pairing() -> Option<Bytes32> {
    let sealed = fs::read(path(PAIRING)).ok()?;
    dpapi::unprotect(&sealed).ok()?.try_into().ok()
}

pub fn save_pairing(hash: &Bytes32) {
    match dpapi::protect(hash) {
        Ok(sealed) => {
            if let Err(e) = write(PAIRING, &sealed) {
                log(&format!("saving the pairing failed: {e}"));
            }
        }
        Err(e) => log(&format!("sealing the pairing failed: {e}")),
    }
}

/// "change main", for example "3 mac". Anything unreadable starts again at change 0, the Mac.
pub fn load_main() -> Choice {
    let text = fs::read_to_string(path(MAIN)).unwrap_or_default();
    let mut parts = text.split_whitespace();
    let change = parts.next().and_then(|n| n.parse().ok());
    let main = match parts.next() {
        Some("pc") => Some(Main::Pc),
        Some("mac") => Some(Main::Mac),
        _ => None,
    };
    match (change, main) {
        (Some(change), Some(main)) => Choice { change, main },
        _ => Choice {
            change: 0,
            main: Main::Mac,
        },
    }
}

pub fn save_main(c: Choice) {
    let main = match c.main {
        Main::Mac => "mac",
        Main::Pc => "pc",
    };
    if let Err(e) = write(MAIN, format!("{} {main}\n", c.change).as_bytes()) {
        log(&format!("saving the main computer failed: {e}"));
    }
}

static LOG_FILE: Mutex<Option<(fs::File, Instant)>> = Mutex::new(None);

/// States and errors only. Each line starts with seconds since the app started.
pub fn log(line: &str) {
    let Ok(mut guard) = LOG_FILE.lock() else {
        return;
    };
    if guard.is_none() {
        let p = path(LOG);
        let _ = fs::create_dir_all(dir());
        if fs::metadata(&p).is_ok_and(|m| m.len() > LOG_LIMIT) {
            let _ = fs::remove_file(&p);
        }
        if let Ok(f) = fs::OpenOptions::new().create(true).append(true).open(&p) {
            *guard = Some((f, Instant::now()));
        }
    }
    if let Some((f, start)) = guard.as_mut() {
        let _ = writeln!(f, "{:>9.3} {line}", start.elapsed().as_secs_f64());
    }
}
