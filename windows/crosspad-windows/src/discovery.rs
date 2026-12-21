//! `_crosspad._tcp` over mDNS, so the Mac finds this PC after its address changes.
//! Only a hint: trust comes from pairing and the pinned certificate.

use windows::core::{HSTRING, PCWSTR, PWSTR};
use windows::Win32::NetworkManagement::Dns::{
    DnsServiceConstructInstance, DnsServiceDeRegister, DnsServiceFreeInstance, DnsServiceRegister,
    DNS_SERVICE_INSTANCE, DNS_SERVICE_REGISTER_REQUEST,
};
use windows::Win32::System::SystemInformation::{ComputerNameDnsHostname, GetComputerNameExW};

use crate::store::log;

pub const PORT: u16 = 47811;
const DNS_QUERY_REQUEST_VERSION1: u32 = 1;
/// winerror.h: the request was accepted and completes through the callback.
const DNS_REQUEST_PENDING: u32 = 9506;

unsafe extern "system" fn registered(
    status: u32,
    _ctx: *const core::ffi::c_void,
    instance: *const DNS_SERVICE_INSTANCE,
) {
    if status == 0 {
        log("discovery registered");
    } else {
        log(&format!("discovery registration failed: {status}"));
    }
    if !instance.is_null() {
        // SAFETY: Windows hands over this copy of the instance for us to free.
        unsafe { DnsServiceFreeInstance(instance) };
    }
}

unsafe extern "system" fn deregistered(
    status: u32,
    _ctx: *const core::ffi::c_void,
    instance: *const DNS_SERVICE_INSTANCE,
) {
    if status != 0 {
        log(&format!("discovery removal failed: {status}"));
    }
    if !instance.is_null() {
        // SAFETY: as in `registered`.
        unsafe { DnsServiceFreeInstance(instance) };
    }
}

fn host_name() -> Option<String> {
    let mut len = 0u32;
    // SAFETY: the first call only reports the size; the second fills a buffer of that size.
    unsafe {
        let _ = GetComputerNameExW(ComputerNameDnsHostname, None, &mut len);
        let mut buf = vec![0u16; len as usize + 1];
        GetComputerNameExW(
            ComputerNameDnsHostname,
            Some(PWSTR(buf.as_mut_ptr())),
            &mut len,
        )
        .ok()?;
        Some(String::from_utf16_lossy(&buf[..len as usize]))
    }
}

/// Registered while it lives; dropping it removes the service.
pub struct Discovery {
    request: Box<DNS_SERVICE_REGISTER_REQUEST>,
    /// The instance points into these strings.
    strings: Vec<HSTRING>,
}

// SAFETY: the raw pointers inside are only used by the network thread that owns the value.
unsafe impl Send for Discovery {}

impl Discovery {
    pub fn register(fingerprint: &[u8; 32]) -> Option<Discovery> {
        let host = host_name()?;
        let id: String = fingerprint[..8]
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        let strings = vec![
            HSTRING::from(format!("{host}._crosspad._tcp.local")),
            HSTRING::from(format!("{host}.local")),
            HSTRING::from("v"),
            HSTRING::from("id"),
            HSTRING::from("1"),
            HSTRING::from(id),
        ];
        let keys = [PCWSTR(strings[2].as_ptr()), PCWSTR(strings[3].as_ptr())];
        let values = [PCWSTR(strings[4].as_ptr()), PCWSTR(strings[5].as_ptr())];
        // SAFETY: every pointer refers to `strings`, which the returned value keeps alive.
        unsafe {
            let instance = DnsServiceConstructInstance(
                &strings[0],
                &strings[1],
                None,
                None,
                PORT,
                0,
                0,
                2,
                keys.as_ptr(),
                values.as_ptr(),
            );
            if instance.is_null() {
                log("discovery: could not build the service record");
                return None;
            }
            let request = Box::new(DNS_SERVICE_REGISTER_REQUEST {
                Version: DNS_QUERY_REQUEST_VERSION1,
                pServiceInstance: instance,
                pRegisterCompletionCallback: Some(registered),
                ..Default::default()
            });
            let status = DnsServiceRegister(&*request, None);
            if status != DNS_REQUEST_PENDING {
                log(&format!("discovery: register refused: {status}"));
                DnsServiceFreeInstance(instance);
                return None;
            }
            Some(Discovery { request, strings })
        }
    }
}

impl Drop for Discovery {
    fn drop(&mut self) {
        // Removal finishes later on a Windows thread that may still read the request, the
        // instance and its strings, so they are leaked on purpose: a few hundred bytes each
        // time sharing stops.
        let request = Box::leak(std::mem::take(&mut self.request));
        std::mem::forget(std::mem::take(&mut self.strings));
        request.pRegisterCompletionCallback = Some(deregistered);
        // SAFETY: the request was registered in `register` and now lives for the whole run.
        let status = unsafe { DnsServiceDeRegister(request, None) };
        if status != DNS_REQUEST_PENDING {
            log(&format!("discovery: removal refused: {status}"));
        }
    }
}
