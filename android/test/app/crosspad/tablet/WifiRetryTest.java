package app.crosspad.tablet;

/** Boundary values for the Wi-Fi bind retry delay. */
public final class WifiRetryTest {
    private static int failures;

    public static void main(String[] args) {
        delayGrowsAndStopsAtThirtySeconds();
        resetStartsAgainAtOneSecond();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All WifiRetry tests passed");
    }

    private static void delayGrowsAndStopsAtThirtySeconds() {
        WifiRetry retry = new WifiRetry();
        check("first", retry.nextDelayMs(), 1000);
        check("second", retry.nextDelayMs(), 2000);
        check("third", retry.nextDelayMs(), 4000);
        check("fourth", retry.nextDelayMs(), 8000);
        check("fifth", retry.nextDelayMs(), 16000);
        check("cap", retry.nextDelayMs(), 30000);
        check("stays capped", retry.nextDelayMs(), 30000);
    }

    private static void resetStartsAgainAtOneSecond() {
        WifiRetry retry = new WifiRetry();
        retry.nextDelayMs();
        retry.nextDelayMs();
        retry.reset();
        check("after reset", retry.nextDelayMs(), 1000);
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
