//! Whether a connected network is marked as public. Windows' firewall prompt cannot be limited
//! to private networks, so Crosspad only listens on the network when none is public.

use windows::core::{implement, Interface, Result, GUID};
use windows::Win32::Foundation::{HANDLE, NO_ERROR};
use windows::Win32::NetworkManagement::IpHelper::{
    CancelMibChangeNotify2, NotifyUnicastIpAddressChange, MIB_NOTIFICATION_TYPE,
    MIB_UNICASTIPADDRESS_ROW,
};
use windows::Win32::Networking::NetworkListManager::{
    INetwork, INetworkEvents, INetworkEvents_Impl, INetworkListManager, NetworkListManager,
    NLM_CONNECTIVITY, NLM_ENUM_NETWORK_CONNECTED, NLM_NETWORK_CATEGORY_PUBLIC,
    NLM_NETWORK_PROPERTY_CHANGE,
};
use windows::Win32::Networking::WinSock::AF_UNSPEC;
use windows::Win32::System::Com::{
    CoCreateInstance, IConnectionPoint, IConnectionPointContainer, CLSCTX_ALL,
};

use crate::store::log;

/// `None` when Windows cannot say; the caller treats that like public, the safe answer.
pub fn any_public() -> Option<bool> {
    // SAFETY: COM is initialised on the calling (UI) thread before this is used.
    unsafe {
        let nlm: INetworkListManager =
            CoCreateInstance(&NetworkListManager, None, CLSCTX_ALL).ok()?;
        let networks = nlm.GetNetworks(NLM_ENUM_NETWORK_CONNECTED).ok()?;
        let mut public = false;
        loop {
            let mut one: [Option<INetwork>; 1] = [None];
            let mut fetched = 0u32;
            if networks.Next(&mut one, Some(&mut fetched)).is_err() || fetched == 0 {
                break;
            }
            if let Some(n) = &one[0] {
                public |= n.GetCategory().ok()? == NLM_NETWORK_CATEGORY_PUBLIC;
            }
        }
        Some(public)
    }
}

/// Runs `changed` on this thread's message loop when a network connects, disconnects or is marked
/// as public or private, and on a Windows thread when an address changes.
pub struct Watch {
    point: Option<(IConnectionPoint, u32)>,
    addresses: HANDLE,
}

#[implement(INetworkEvents)]
struct Sink {
    changed: fn(),
}

impl INetworkEvents_Impl for Sink_Impl {
    fn NetworkAdded(&self, _: &GUID) -> Result<()> {
        (self.changed)();
        Ok(())
    }
    fn NetworkDeleted(&self, _: &GUID) -> Result<()> {
        (self.changed)();
        Ok(())
    }
    fn NetworkConnectivityChanged(&self, _: &GUID, _: NLM_CONNECTIVITY) -> Result<()> {
        (self.changed)();
        Ok(())
    }
    fn NetworkPropertyChanged(&self, _: &GUID, _: NLM_NETWORK_PROPERTY_CHANGE) -> Result<()> {
        (self.changed)();
        Ok(())
    }
}

unsafe extern "system" fn address_changed(
    context: *const core::ffi::c_void,
    _: *const MIB_UNICASTIPADDRESS_ROW,
    _: MIB_NOTIFICATION_TYPE,
) {
    // SAFETY: `context` is the function pointer given in `start`, which never dangles.
    let changed: fn() = unsafe { std::mem::transmute(context) };
    changed();
}

impl Watch {
    pub fn start(changed: fn()) -> Watch {
        let mut addresses = HANDLE::default();
        // SAFETY: COM is initialised on this thread. The callback's context is a plain function
        // pointer, valid for the whole program.
        unsafe {
            let status = NotifyUnicastIpAddressChange(
                AF_UNSPEC,
                Some(address_changed),
                Some(changed as *const core::ffi::c_void),
                0,
                &mut addresses,
            );
            if status != NO_ERROR {
                log(&format!(
                    "address changes will not be noticed: {}",
                    status.0
                ));
            }
            let point = advise(changed)
                .map_err(|e| log(&format!("network changes will not be noticed: {e}")))
                .ok();
            Watch { point, addresses }
        }
    }
}

/// SAFETY: call with COM initialised on this thread.
unsafe fn advise(changed: fn()) -> Result<(IConnectionPoint, u32)> {
    unsafe {
        let nlm: INetworkListManager = CoCreateInstance(&NetworkListManager, None, CLSCTX_ALL)?;
        let point = nlm
            .cast::<IConnectionPointContainer>()?
            .FindConnectionPoint(&INetworkEvents::IID)?;
        let sink: INetworkEvents = Sink { changed }.into();
        let cookie = point.Advise(&sink)?;
        Ok((point, cookie))
    }
}

impl Drop for Watch {
    fn drop(&mut self) {
        // SAFETY: both were registered in `start`.
        unsafe {
            if let Some((point, cookie)) = self.point.take() {
                let _ = point.Unadvise(cookie);
            }
            if !self.addresses.is_invalid() {
                let _ = CancelMibChangeNotify2(self.addresses);
            }
        }
    }
}
