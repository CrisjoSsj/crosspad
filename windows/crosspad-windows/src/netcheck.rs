//! Whether a connected network is marked as public. Windows' firewall prompt cannot be limited
//! to private networks, so Crosspad only listens on the network when none is public.

use windows::Win32::Networking::NetworkListManager::{
    INetwork, INetworkListManager, NetworkListManager, NLM_ENUM_NETWORK_CONNECTED,
    NLM_NETWORK_CATEGORY_PUBLIC,
};
use windows::Win32::System::Com::{CoCreateInstance, CLSCTX_ALL};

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
