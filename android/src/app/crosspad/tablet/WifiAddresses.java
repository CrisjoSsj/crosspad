package app.crosspad.tablet;

import java.net.Inet4Address;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.util.ArrayList;
import java.util.List;

/**
 * Which of the Wi-Fi network's addresses the server listens on: the main one, and the link-local
 * IPv6 one. Some routers lose the broadcasts IPv4 needs to find a device, and only IPv6 gets through.
 */
final class WifiAddresses {
    private WifiAddresses() {
    }

    /** The main address first. Empty until the network has given the tablet one. */
    static List<InetAddress> choose(List<InetAddress> available) {
        InetAddress ipv4 = null;
        InetAddress ipv6 = null;
        InetAddress local = null;
        for (InetAddress address : available) {
            if (address.isLoopbackAddress() || address.isAnyLocalAddress()) {
                continue;
            }
            if (address.isLinkLocalAddress()) {
                if (local == null && address instanceof Inet6Address) {
                    local = address;
                }
            } else if (address instanceof Inet4Address) {
                if (ipv4 == null) {
                    ipv4 = address;
                }
            } else if (ipv6 == null) {
                ipv6 = address;
            }
        }
        List<InetAddress> chosen = new ArrayList<>();
        InetAddress main = ipv4 != null ? ipv4 : ipv6;
        if (main != null) {
            chosen.add(main);
            if (local != null) {
                chosen.add(local);
            }
        }
        return chosen;
    }
}
