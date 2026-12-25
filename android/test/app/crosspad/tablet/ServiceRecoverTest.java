package app.crosspad.tablet;

/** Plain-Java tests for the accessibility restore after a process start. */
public final class ServiceRecoverTest {
    private static int failures;

    public static void main(String[] args) {
        restoresOnlyWhenTheCrashLeftOurComponentListed();
        respectsAPersonWhoTurnedTheServiceOff();
        finishesARestoreThatDiedHalfway();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All ServiceRecover tests passed");
    }

    private static void restoresOnlyWhenTheCrashLeftOurComponentListed() {
        check("ready", ServiceRecover.shouldRestore(true, false, true, true, false), true);
        check("switch off", ServiceRecover.shouldRestore(false, false, true, true, false), false);
        check("already running", ServiceRecover.shouldRestore(true, true, true, true, false), false);
        check("no permission", ServiceRecover.shouldRestore(true, false, false, true, false), false);
    }

    private static void respectsAPersonWhoTurnedTheServiceOff() {
        check("not listed", ServiceRecover.shouldRestore(true, false, true, false, false), false);
    }

    /** We took the component out ourselves, so its absence is not the person's choice. */
    private static void finishesARestoreThatDiedHalfway() {
        check("interrupted", ServiceRecover.shouldRestore(true, false, true, false, true), true);
        check("interrupted, switch off", ServiceRecover.shouldRestore(false, false, true, false, true), false);
        check("interrupted, running", ServiceRecover.shouldRestore(true, true, true, false, true), false);
        check("interrupted, no permission", ServiceRecover.shouldRestore(true, false, false, false, true), false);
    }

    private static void check(String name, boolean actual, boolean expected) {
        if (actual != expected) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void fail(String message) {
        failures++;
        System.out.println("FAIL " + message);
    }
}
