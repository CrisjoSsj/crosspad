package app.crosspad.tablet;

import java.util.ArrayDeque;
import java.util.List;

/**
 * Runs gesture strokes in order. {@code dispatchGesture} cancels the stroke already in
 * flight, so the next one starts only after the dispatcher reports complete, cancel or refuse.
 */
final class GestureQueue {
    interface Dispatcher {
        /** @return false when the system refused the stroke */
        boolean accept(Stroke stroke);
    }

    enum Kind {
        DOWN, MOVE, LIFT, LONG_PRESS
    }

    static final class Stroke {
        final Kind kind;
        final float fromX;
        final float fromY;
        final float toX;
        final float toY;
        final boolean willContinue;
        final long durationMs;
        final float vx;
        final float vy;
        final boolean fling;

        Stroke(Kind kind, float fromX, float fromY, float toX, float toY, boolean willContinue,
                long durationMs, float vx, float vy, boolean fling) {
            this.kind = kind;
            this.fromX = fromX;
            this.fromY = fromY;
            this.toX = toX;
            this.toY = toY;
            this.willContinue = willContinue;
            this.durationMs = durationMs;
            this.vx = vx;
            this.vy = vy;
            this.fling = fling;
        }
    }

    static final long CLICK_MS = 40;
    static final long SEGMENT_MS = 16;
    static final long FLING_MS = 50;

    private final Dispatcher dispatcher;
    private final long longPressMs;
    private final ArrayDeque<GestureMachine.Action> pending = new ArrayDeque<>();

    private boolean inFlight;
    private boolean fingerDown;
    private float lastX;
    private float lastY;

    GestureQueue(Dispatcher dispatcher, long longPressMs) {
        this.dispatcher = dispatcher;
        this.longPressMs = longPressMs;
    }

    void submit(List<GestureMachine.Action> actions) {
        for (GestureMachine.Action action : actions) {
            enqueue(action);
        }
        pump();
    }

    void completed() {
        if (!inFlight) {
            return;
        }
        inFlight = false;
        pump();
    }

    void cancelled() {
        reset();
    }

    void refused() {
        reset();
    }

    /** Drops strokes that have not started and lifts a finger that is down. */
    void release() {
        pending.clear();
        if (fingerDown) {
            pending.add(GestureMachine.Action.at(GestureMachine.Kind.UP, lastX, lastY));
        }
        pump();
    }

    boolean fingerDown() {
        return fingerDown;
    }

    float lastX() {
        return lastX;
    }

    float lastY() {
        return lastY;
    }

    private void enqueue(GestureMachine.Action action) {
        if (action.kind == GestureMachine.Kind.MOVE && !pending.isEmpty()
                && pending.peekLast().kind == GestureMachine.Kind.MOVE) {
            pending.removeLast();
        }
        if (action.kind == GestureMachine.Kind.DOWN
                || action.kind == GestureMachine.Kind.MOVE
                || action.kind == GestureMachine.Kind.UP
                || action.kind == GestureMachine.Kind.LONG_PRESS) {
            pending.add(action);
        }
    }

    private void pump() {
        if (inFlight || pending.isEmpty()) {
            return;
        }
        GestureMachine.Action action = pending.removeFirst();
        Stroke stroke = strokeOf(action);
        inFlight = true;
        if (!dispatcher.accept(stroke)) {
            reset();
            return;
        }
        remember(stroke);
    }

    private Stroke strokeOf(GestureMachine.Action action) {
        switch (action.kind) {
            case DOWN:
                return new Stroke(Kind.DOWN, action.x, action.y, action.x, action.y, true,
                        CLICK_MS, 0, 0, false);
            case MOVE:
                return new Stroke(Kind.MOVE, lastX, lastY, action.x, action.y, true,
                        SEGMENT_MS, 0, 0, false);
            case UP:
                long duration = action.fling ? FLING_MS : CLICK_MS;
                float toX = action.x;
                float toY = action.y;
                if (action.fling) {
                    // The player draws this end; remember it so the next stroke starts there.
                    toX = Math.max(0f, action.x + action.vx * FLING_MS / 1000f);
                    toY = Math.max(0f, action.y + action.vy * FLING_MS / 1000f);
                }
                return new Stroke(Kind.LIFT, lastX, lastY, toX, toY, false,
                        duration, action.vx, action.vy, action.fling);
            case LONG_PRESS:
                return new Stroke(Kind.LONG_PRESS, action.x, action.y, action.x, action.y, false,
                        longPressMs, 0, 0, false);
            default:
                throw new IllegalStateException("Not a stroke");
        }
    }

    private void remember(Stroke stroke) {
        lastX = stroke.toX;
        lastY = stroke.toY;
        fingerDown = stroke.willContinue;
    }

    private void reset() {
        pending.clear();
        inFlight = false;
        fingerDown = false;
    }
}
