package app.crosspad.tablet;

/** Plain-Java tests for the tap rule shared by the tile and the home switch. */
public final class TileTapTest {
    private static int failures;

    public static void main(String[] args) {
        everyCombinationOfSwitchServiceAndTurningOn();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All TileTap tests passed");
    }

    /**
     * Decision table: active or turning-on switches off; inactive for any other reason
     * switches on and brings the service up.
     */
    private static void everyCombinationOfSwitchServiceAndTurningOn() {
        checkTap("off, service down, idle", false, false, false, TileTap.TURN_ON);
        checkTap("off, service down, turning on", false, false, true, TileTap.TURN_OFF);
        checkTap("off, service running, idle", false, true, false, TileTap.TURN_ON);
        checkTap("off, service running, turning on", false, true, true, TileTap.TURN_OFF);
        checkTap("on, service down, idle", true, false, false, TileTap.TURN_ON);
        checkTap("on, service down, turning on", true, false, true, TileTap.TURN_OFF);
        checkTap("on, service running, idle", true, true, false, TileTap.TURN_OFF);
        checkTap("on, service running, turning on", true, true, true, TileTap.TURN_OFF);
    }

    private static void checkTap(String name, boolean switchedOn, boolean serviceRunning,
            boolean turningOn, int expected) {
        check(name, TileTap.onTap(switchedOn, serviceRunning, turningOn), expected);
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
