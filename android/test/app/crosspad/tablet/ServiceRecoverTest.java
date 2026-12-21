package app.crosspad.tablet;

/** Plain-Java tests for the one-shot accessibility restore after a process start. */
public final class ServiceRecoverTest {
    private static int failures;

    public static void main(String[] args) {
        restoresOnlyWhenTheCrashLeftOurComponentListed();
        neverRetriesInTheSameProcess();
        respectsAPersonWhoTurnedTheServiceOff();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All ServiceRecover tests passed");
    }

    private static void restoresOnlyWhenTheCrashLeftOurComponentListed() {
        check("ready", ServiceRecover.shouldRestore(true, false, true, true, false), 1);
        check("switch off", ServiceRecover.shouldRestore(false, false, true, true, false), 0);
        check("already running", ServiceRecover.shouldRestore(true, true, true, true, false), 0);
        check("no permission", ServiceRecover.shouldRestore(true, false, false, true, false), 0);
    }

    private static void neverRetriesInTheSameProcess() {
        check("already attempted", ServiceRecover.shouldRestore(true, false, true, true, true), 0);
    }

    private static void respectsAPersonWhoTurnedTheServiceOff() {
        check("not listed", ServiceRecover.shouldRestore(true, false, true, false, false), 0);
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
