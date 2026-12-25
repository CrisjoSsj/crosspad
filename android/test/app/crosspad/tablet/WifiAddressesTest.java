package app.crosspad.tablet;

import java.net.InetAddress;
import java.util.ArrayList;
import java.util.List;

/** Which of the Wi-Fi network's addresses the server listens on. */
public final class WifiAddressesTest {
    private static int failures;

    public static void main(String[] args) throws Exception {
        check("IPv4 and the local IPv6", "192.168.1.6 fe80::1", "fe80::1", "192.168.1.6");
        check("IPv4 wins over a global IPv6", "192.168.1.6 fe80::1", "2001:db8::6", "fe80::1", "192.168.1.6");
        check("global IPv6 without IPv4", "2001:db8::6 fe80::1", "fe80::1", "2001:db8::6");
        check("IPv4 alone", "192.168.1.6", "192.168.1.6");
        check("not connected yet", "", "fe80::1");
        check("IPv4 without a lease", "", "169.254.3.4", "fe80::1");
        check("only the first local IPv6", "192.168.1.6 fe80::1", "192.168.1.6", "fe80::1", "fe80::2");
        check("never loopback or any", "", "127.0.0.1", "::1", "0.0.0.0", "::");
        check("nothing", "");
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All WifiAddresses tests passed");
    }

    private static void check(String name, String expected, String... available) throws Exception {
        List<InetAddress> addresses = new ArrayList<>();
        for (String address : available) {
            addresses.add(InetAddress.getByName(address));
        }
        List<InetAddress> wanted = new ArrayList<>();
        for (String address : expected.isEmpty() ? new String[0] : expected.split(" ")) {
            wanted.add(InetAddress.getByName(address));
        }
        List<InetAddress> chosen = WifiAddresses.choose(addresses);
        if (!chosen.equals(wanted)) {
            failures++;
            System.out.println("FAIL " + name + ": expected " + wanted + " but was " + chosen);
        }
    }
}
