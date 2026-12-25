//! Crosspad for Windows: a tray app that lets a paired Mac share its keyboard and mouse with
//! this PC over the local network. The protocol lives in `crosspad-core`.

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod autostart;
mod desktop;
mod discovery;
mod dpapi;
mod hooks;
mod inject;
mod net;
mod netcheck;
mod store;
mod text;
mod ui;

use std::sync::Arc;

use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use rustls::ServerConfig;
use windows::core::HSTRING;
use windows::Win32::Foundation::{GetLastError, ERROR_ALREADY_EXISTS};
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::UI::HiDpi::{
    SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};

/// Debug builds only: `CROSSPAD_TEST_PORT` starts a second instance on another port, over
/// loopback, so it can be tested beside the one the person is using. `APPDATA` gives it its own
/// pairing.
pub fn test_port() -> Option<u16> {
    if cfg!(debug_assertions) {
        std::env::var("CROSSPAD_TEST_PORT").ok()?.parse().ok()
    } else {
        None
    }
}

fn tls_config(id: &store::Identity) -> Result<Arc<ServerConfig>, String> {
    // The plan chose ring. rustls marks it deprecated only because it has no post-quantum key
    // exchange; aws-lc-rs has one but needs CMake and NASM to build on Windows.
    #[allow(deprecated)]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let config = ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(|e| e.to_string())?
        .with_no_client_auth()
        .with_single_cert(
            vec![CertificateDer::from(id.cert_der.clone())],
            PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(id.key_der.clone())),
        )
        .map_err(|e| e.to_string())?;
    Ok(Arc::new(config))
}

fn main() {
    // SAFETY: called first, before any window exists. The manifest says the same; this covers
    // a build without it.
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
    // One instance only: two would fight over the port and the cursor.
    // SAFETY: the handle is kept for the life of the process on purpose.
    let name = match test_port() {
        Some(port) => format!("Local\\Crosspad-test-{port}"),
        None => "Local\\Crosspad-single-instance".into(),
    };
    let _single = unsafe { CreateMutexW(None, false, &HSTRING::from(name)) };
    if unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
        return;
    }
    store::log("starting");
    let result = store::load_or_create_identity().and_then(|id| {
        let tls = tls_config(&id)?;
        ui::run(
            id.fingerprint(),
            tls,
            store::load_pairing(),
            store::load_main(),
        )
    });
    if let Err(e) = result {
        store::log(&format!("startup failed: {e}"));
        ui::fail(&e);
    }
    store::log("stopped");
}
