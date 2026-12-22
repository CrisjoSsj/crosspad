package app.crosspad.tablet;

/** Growing delay between Wi-Fi bind attempts, capped so a busy port is retried without spinning. */
final class WifiRetry {
    static final int START_MS = 1000;
    static final int MAX_MS = 30_000;

    private int delayMs = START_MS;

    int nextDelayMs() {
        int current = delayMs;
        delayMs = Math.min(MAX_MS, delayMs * 2);
        return current;
    }

    void reset() {
        delayMs = START_MS;
    }
}
