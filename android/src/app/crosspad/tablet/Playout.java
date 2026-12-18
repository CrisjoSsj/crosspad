package app.crosspad.tablet;

import java.util.ArrayDeque;

/**
 * Jitter buffer for input sent over Wi-Fi: decides when each frame is applied on the tablet.
 *
 * <p>Frames carry the Mac's send time. A frame normally plays at send time + the fastest delay seen
 * recently + a small buffer, so the motion keeps the rhythm it had on the Mac even when packets
 * arrive unevenly. Frames that arrive after that moment (a Wi-Fi stall) play on arrival, spaced
 * a little apart, so a burst glides instead of jumping. Times are in nanoseconds; the two clocks
 * need not match because only the difference (the delay) is used.
 */
final class Playout {
    private final long bufferNanos;
    private final long catchUpSpacingNanos;
    private final long windowNanos;
    /** Recent {arrival, delay} pairs, oldest first, to follow the fastest delay as clocks drift. */
    private final ArrayDeque<long[]> samples = new ArrayDeque<>();
    private long lastPlay = Long.MIN_VALUE;
    private long lastLateness;

    Playout(long bufferNanos, long catchUpSpacingNanos, long windowNanos) {
        this.bufferNanos = bufferNanos;
        this.catchUpSpacingNanos = catchUpSpacingNanos;
        this.windowNanos = windowNanos;
    }

    /** Records a heartbeat's delay without playing anything, so the delay stays known between moves. */
    void observe(long sentNanos, long arrivalNanos) {
        fastestDelayAfter(sentNanos, arrivalNanos);
    }

    /** Local time at which a frame sent at {@code sentNanos} and received at {@code arrivalNanos} plays. */
    long schedule(long sentNanos, long arrivalNanos) {
        long target = sentNanos + fastestDelayAfter(sentNanos, arrivalNanos) + bufferNanos;
        lastLateness = Math.max(0, arrivalNanos - target);
        long at;
        if (target >= arrivalNanos) {
            at = lastPlay == Long.MIN_VALUE ? target : Math.max(target, lastPlay);
        } else {
            at = lastPlay == Long.MIN_VALUE ? arrivalNanos : Math.max(arrivalNanos, lastPlay + catchUpSpacingNanos);
        }
        lastPlay = at;
        return at;
    }

    /** How far past its slot the last scheduled frame arrived (0 when the buffer covered it). */
    long lastLateness() {
        return lastLateness;
    }

    private long fastestDelayAfter(long sentNanos, long arrivalNanos) {
        samples.addLast(new long[] {arrivalNanos, arrivalNanos - sentNanos});
        while (samples.peekFirst()[0] < arrivalNanos - windowNanos) {
            samples.removeFirst();
        }
        long fastestDelay = Long.MAX_VALUE;
        for (long[] sample : samples) {
            fastestDelay = Math.min(fastestDelay, sample[1]);
        }
        return fastestDelay;
    }
}
