package app.crosspad.tablet;

/** Plain-Java tests for the availability value sent to the Mac. */
public final class AvailabilityValueTest {
    private static int failures;

    public static void main(String[] args) {
        decisionTableOfSwitchAndService();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All AvailabilityValue tests passed");
    }

    /** Decision table: off is 0; on with the service is 1; on without the service is 2. */
    private static void decisionTableOfSwitchAndService() {
        check("switched off, service running", AvailabilityValue.of(false, true), 0);
        check("switched off, service down", AvailabilityValue.of(false, false), 0);
        check("switched on, service running", AvailabilityValue.of(true, true), 1);
        check("switched on, service down", AvailabilityValue.of(true, false), 2);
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
