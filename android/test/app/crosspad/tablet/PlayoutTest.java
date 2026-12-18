package app.crosspad.tablet;

import java.util.ArrayList;
import java.util.List;

/** Plain-Java tests for {@link Playout}; run by {@code test.sh} on the Mac's JVM (no Android needed). */
public final class PlayoutTest {
    private static final long MS = 1_000_000L;
    private static int failures;

    public static void main(String[] args) {
        steadyStreamKeepsItsRhythm();
        jitterInsideTheBufferIsAbsorbed();
        aBurstAfterAStallIsSpreadOut();
        scheduleNeverGoesBackwards();
        oldFastSamplesAreForgotten();
        heartbeatsTeachTheDelayWithoutPlaying();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All Playout tests passed");
    }

    private static Playout playout() {
        return new Playout(8 * MS, 2 * MS, 2_000 * MS);
    }

    /** Frames sent every 8 ms with a constant 5 ms delay play every 8 ms, buffer ms after the fastest delay. */
    private static void steadyStreamKeepsItsRhythm() {
        Playout playout = playout();
        long clockOffset = 1_000_000 * MS;
        List<Long> played = new ArrayList<>();
        for (int i = 0; i < 10; i++) {
            long sent = i * 8 * MS;
            played.add(playout.schedule(sent, sent + clockOffset + 5 * MS));
        }
        for (int i = 0; i < 10; i++) {
            check("steady frame " + i, played.get(i), i * 8 * MS + clockOffset + 13 * MS);
        }
    }

    /** Arrivals 0..4 ms later than the fastest still play exactly 8 ms apart. */
    private static void jitterInsideTheBufferIsAbsorbed() {
        Playout playout = playout();
        long[] extraDelay = {0, 3, 1, 4, 0, 2};
        long previous = -1;
        for (int i = 0; i < extraDelay.length; i++) {
            long sent = i * 8 * MS;
            long at = playout.schedule(sent, sent + 5 * MS + extraDelay[i] * MS);
            if (previous >= 0) {
                check("jitter spacing " + i, at - previous, 8 * MS);
            }
            previous = at;
        }
    }

    /** Three frames stuck 90 ms and delivered together play 2 ms apart instead of all at once. */
    private static void aBurstAfterAStallIsSpreadOut() {
        Playout playout = playout();
        playout.schedule(0, 5 * MS);
        long burstArrival = 16 * MS + 5 * MS + 90 * MS;
        long a = playout.schedule(8 * MS, burstArrival);
        long b = playout.schedule(16 * MS, burstArrival);
        long c = playout.schedule(24 * MS, burstArrival);
        check("late frame plays on arrival", a, burstArrival);
        check("lateness of the last stuck frame (slot at 24 + 5 + 8 ms)", playout.lastLateness(), burstArrival - 37 * MS);
        check("burst spread 1", b - a, 2 * MS);
        check("burst spread 2", c - b, 2 * MS);
        long next = playout.schedule(200 * MS, 205 * MS);
        check("stream back on rhythm after the burst", next, 213 * MS);
        check("an on-time frame is not late", playout.lastLateness(), 0);
    }

    private static void scheduleNeverGoesBackwards() {
        Playout playout = playout();
        long first = playout.schedule(0, 50 * MS);
        long second = playout.schedule(8 * MS, 13 * MS);
        if (second < first) {
            fail("schedule went backwards: " + second + " < " + first);
        }
    }

    /** The fastest delay is taken from a sliding window, so a clock drift is followed. */
    private static void oldFastSamplesAreForgotten() {
        Playout playout = playout();
        playout.schedule(0, 1 * MS);
        long sent = 5_000 * MS;
        long at = playout.schedule(sent, sent + 20 * MS);
        check("old minimum forgotten", at, sent + 28 * MS);
    }

    /** A heartbeat records the delay, so the first move after a pause keeps the normal rhythm. */
    private static void heartbeatsTeachTheDelayWithoutPlaying() {
        Playout playout = playout();
        playout.observe(0, 5 * MS);
        long first = playout.schedule(500 * MS, 520 * MS);
        check("first move uses the heartbeat's faster delay, so it is late and plays on arrival", first, 520 * MS);
        Playout fresh = playout();
        fresh.observe(0, 5 * MS);
        long onTime = fresh.schedule(8 * MS, 13 * MS);
        check("heartbeat does not count as a played frame", onTime, 21 * MS);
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
