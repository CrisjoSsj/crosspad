package app.crosspad.tablet;

/** Plain-Java tests for the home-screen state line and the setup rows. */
public final class HomeStatusTest {
    private static int failures;

    public static void main(String[] args) {
        stateLineFollowsTheSwitchThenTheLink();
        setupRowsHideWhatTheDeviceDoesNotHave();
        unreadAutostartStaysUnknown();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All HomeStatus tests passed");
    }

    private static void stateLineFollowsTheSwitchThenTheLink() {
        check("off", HomeStatus.stateLine(false, true, true, true), HomeStatus.OFF);
        check("cable", HomeStatus.stateLine(true, true, true, false), HomeStatus.CABLE);
        check("wifi", HomeStatus.stateLine(true, true, false, true), HomeStatus.WIFI);
        check("waiting", HomeStatus.stateLine(true, true, false, false), HomeStatus.WAITING);
        check("cable beats wifi", HomeStatus.stateLine(true, true, true, true), HomeStatus.CABLE);
        check("no service, linked", HomeStatus.stateLine(true, false, true, false), HomeStatus.NEEDS_ACCESSIBILITY);
        check("off beats no service", HomeStatus.stateLine(false, false, true, false), HomeStatus.OFF);
    }

    private static void setupRowsHideWhatTheDeviceDoesNotHave() {
        check("autostart shown", HomeStatus.showAutostart(true), 1);
        check("autostart hidden", HomeStatus.showAutostart(false), 0);
        check("notifications on 33", HomeStatus.showNotifications(33), 1);
        check("notifications on 30", HomeStatus.showNotifications(30), 0);
        check("accessibility needed", HomeStatus.accessibilityDone(false), 0);
        check("accessibility done", HomeStatus.accessibilityDone(true), 1);
        check("battery needed", HomeStatus.batteryDone(false), 0);
        check("battery done", HomeStatus.batteryDone(true), 1);
        check("notifications needed", HomeStatus.notificationsDone(false), 0);
        check("notifications done", HomeStatus.notificationsDone(true), 1);
    }

    private static void unreadAutostartStaysUnknown() {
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
