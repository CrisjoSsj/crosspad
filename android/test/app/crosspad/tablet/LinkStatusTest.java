package app.crosspad.tablet;

/** Plain-Java tests for the foreground-notification link status. */
public final class LinkStatusTest {
    private static int failures;

    public static void main(String[] args) {
        cableBeatsWifi();
        wifiWhenOnlyWifiIsUp();
        waitingWhenNeitherLinkIsUp();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All LinkStatus tests passed");
    }

    /** Decision table: USB wins when both links are up, matching the Mac's own preference. */
    private static void cableBeatsWifi() {
        check("usb only", LinkStatus.of(true, false), LinkStatus.CABLE);
        check("usb and wifi", LinkStatus.of(true, true), LinkStatus.CABLE);
    }

    private static void wifiWhenOnlyWifiIsUp() {
        check("wifi only", LinkStatus.of(false, true), LinkStatus.WIFI);
    }

    private static void waitingWhenNeitherLinkIsUp() {
        check("neither", LinkStatus.of(false, false), LinkStatus.WAITING);
    }

    private static void check(String name, long actual, long expected) {
        if (actual != expected) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void fail(String message) {
        failures++;
        System.out.println("FAIL " + message);
    }
}
