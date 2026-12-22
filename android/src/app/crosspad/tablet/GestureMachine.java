package app.crosspad.tablet;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

/**
 * Turns HID mouse and touchpad reports into stroke actions. The executor on the main
 * thread is the only part that talks to {@code dispatchGesture}.
 */
final class GestureMachine {
    static final int LEFT = 1;
    static final int RIGHT = 1 << 1;
    static final int BACK = 1 << 3;
    /** Same visual direction as a USB HID wheel: positive wheel content follows a downward swipe. */
    static final int WHEEL_SWIPE_PX = 80;
    static final int PAN_SWIPE_PX = 80;
    static final float TOUCHPAD_SCALE = 0.35f;
    static final int TAP_SLOP_PX = 8;
    /** Speed is measured over this window so a rest before lift is not a fling. */
    static final long FLING_WINDOW_NS = 50_000_000L;

    enum Kind {
        DOWN, MOVE, UP, LONG_PRESS, BACK, RESET
    }

    static final class Action {
        final Kind kind;
        final float x;
        final float y;
        final float vx;
        final float vy;
        final boolean fling;

        Action(Kind kind, float x, float y, float vx, float vy, boolean fling) {
            this.kind = kind;
            this.x = x;
            this.y = y;
            this.vx = vx;
            this.vy = vy;
            this.fling = fling;
        }

        static Action at(Kind kind, float x, float y) {
            return new Action(kind, x, y, 0, 0, false);
        }
    }

    private static final class Sample {
        final long nanos;
        final float dx;
        final float dy;

        Sample(long nanos, float dx, float dy) {
            this.nanos = nanos;
            this.dx = dx;
            this.dy = dy;
        }
    }

    private int buttons;
    private boolean fingerDown;
    private boolean scrolling;
    private boolean touchpadFinger;
    private float fingerX;
    private float fingerY;
    private float lastCentreX = Float.NaN;
    private float lastCentreY = Float.NaN;
    private final ArrayDeque<Sample> samples = new ArrayDeque<>();
    private int pendingWheel;
    private int pendingPan;
    private float pointerX;
    private float pointerY;
    private int width = 1;
    private int height = 1;
    private float downX;
    private float downY;

    void setBounds(int width, int height) {
        this.width = Math.max(1, width);
        this.height = Math.max(1, height);
    }

    List<Action> mouse(byte[] report, float x, float y, long nowNanos) {
        pointerX = x;
        pointerY = y;
        List<Action> actions = new ArrayList<>();
        int next = report[0] & 0xFF;
        int dx = report[1];
        int dy = report[2];
        int wheel = report[3];
        int pan = report[4];
        boolean leftWas = (buttons & LEFT) != 0;
        boolean leftNow = (next & LEFT) != 0;
        boolean rightWas = (buttons & RIGHT) != 0;
        boolean rightNow = (next & RIGHT) != 0;
        boolean backWas = (buttons & BACK) != 0;
        boolean backNow = (next & BACK) != 0;

        if ((leftNow && !leftWas) || (rightNow && !rightWas) || (backNow && !backWas)) {
            liftScroll(actions);
        }

        if (leftNow && !leftWas) {
            downX = pointerX;
            downY = pointerY;
            fingerDown = true;
            fingerX = pointerX;
            fingerY = pointerY;
            actions.add(Action.at(Kind.DOWN, fingerX, fingerY));
        } else if (leftNow && fingerDown && (dx != 0 || dy != 0)) {
            fingerX = pointerX;
            fingerY = pointerY;
            actions.add(Action.at(Kind.MOVE, fingerX, fingerY));
        }

        if (!leftNow && leftWas && fingerDown && !touchpadFinger) {
            fingerX = pointerX;
            fingerY = pointerY;
            boolean dragged = Math.hypot(fingerX - downX, fingerY - downY) > TAP_SLOP_PX;
            actions.add(new Action(Kind.UP, fingerX, fingerY, 0, 0, dragged));
            fingerDown = false;
        }

        if (rightNow && !rightWas) {
            actions.add(Action.at(Kind.LONG_PRESS, pointerX, pointerY));
        }

        if (backNow && !backWas) {
            actions.add(Action.at(Kind.BACK, pointerX, pointerY));
        }

        if (wheel != 0 || pan != 0) {
            pendingWheel += wheel;
            pendingPan += pan;
            emitJoinedScroll(actions);
        } else if (scrolling && pendingWheel == 0 && pendingPan == 0) {
            liftScroll(actions);
        }

        buttons = next;
        return actions;
    }

    List<Action> touchpad(byte[] report, float x, float y, long nowNanos) {
        pointerX = x;
        pointerY = y;
        List<Action> actions = new ArrayList<>();
        int count = report[15] & 0xFF;
        boolean tip0 = (report[1] & 0x02) != 0;
        boolean tip1 = (report[7] & 0x02) != 0;
        if (count == 0 || (!tip0 && !tip1)) {
            if (touchpadFinger) {
                float[] speed = velocity(nowNanos);
                boolean fling = speed[0] != 0f || speed[1] != 0f;
                actions.add(new Action(Kind.UP, fingerX, fingerY, speed[0], speed[1], fling));
                touchpadFinger = false;
                fingerDown = false;
            }
            lastCentreX = Float.NaN;
            lastCentreY = Float.NaN;
            samples.clear();
            return actions;
        }
        float[] centre = centre(report, tip0, tip1);
        if (!touchpadFinger) {
            liftScroll(actions);
            fingerX = pointerX;
            fingerY = pointerY;
            fingerDown = true;
            touchpadFinger = true;
            lastCentreX = centre[0];
            lastCentreY = centre[1];
            samples.clear();
            actions.add(Action.at(Kind.DOWN, fingerX, fingerY));
            return actions;
        }
        float dx = (centre[0] - lastCentreX) * TOUCHPAD_SCALE;
        float dy = (centre[1] - lastCentreY) * TOUCHPAD_SCALE;
        lastCentreX = centre[0];
        lastCentreY = centre[1];
        samples.add(new Sample(nowNanos, dx, dy));
        prune(nowNanos);
        float nextX = fingerX + dx;
        float nextY = fingerY + dy;
        if (nextX < 0 || nextY < 0 || nextX > width - 1 || nextY > height - 1) {
            float[] speed = velocity(nowNanos);
            boolean fling = speed[0] != 0f || speed[1] != 0f;
            actions.add(new Action(Kind.UP, clamp(fingerX, 0, width - 1), clamp(fingerY, 0, height - 1),
                    speed[0], speed[1], fling));
            fingerX = pointerX;
            fingerY = pointerY;
            actions.add(Action.at(Kind.DOWN, fingerX, fingerY));
            nextX = fingerX + dx;
            nextY = fingerY + dy;
        }
        fingerX = clamp(nextX, 0, width - 1);
        fingerY = clamp(nextY, 0, height - 1);
        actions.add(Action.at(Kind.MOVE, fingerX, fingerY));
        return actions;
    }

    /** Lifts a wheel finger that is still down after the last notch. */
    List<Action> endScroll() {
        List<Action> actions = new ArrayList<>();
        liftScroll(actions);
        return actions;
    }

    List<Action> releaseAll() {
        List<Action> actions = new ArrayList<>();
        if (fingerDown || scrolling || touchpadFinger) {
            actions.add(Action.at(Kind.UP, fingerX, fingerY));
        }
        fingerDown = false;
        scrolling = false;
        touchpadFinger = false;
        buttons = 0;
        pendingWheel = 0;
        pendingPan = 0;
        lastCentreX = Float.NaN;
        samples.clear();
        return actions;
    }

    List<Action> systemCancelled() {
        List<Action> actions = new ArrayList<>();
        actions.add(Action.at(Kind.RESET, pointerX, pointerY));
        fingerDown = false;
        scrolling = false;
        touchpadFinger = false;
        buttons = 0;
        pendingWheel = 0;
        pendingPan = 0;
        lastCentreX = Float.NaN;
        samples.clear();
        return actions;
    }

    boolean fingerDown() {
        return fingerDown;
    }

    private void emitJoinedScroll(List<Action> actions) {
        if (pendingWheel == 0 && pendingPan == 0) {
            return;
        }
        float swipeX = -pendingPan * PAN_SWIPE_PX;
        float swipeY = pendingWheel * WHEEL_SWIPE_PX;
        pendingWheel = 0;
        pendingPan = 0;
        if (!scrolling) {
            fingerX = pointerX;
            fingerY = pointerY;
            fingerDown = true;
            scrolling = true;
            actions.add(Action.at(Kind.DOWN, fingerX, fingerY));
        }
        float nextX = fingerX + swipeX;
        float nextY = fingerY + swipeY;
        if (nextX < 0 || nextY < 0 || nextX > width - 1 || nextY > height - 1) {
            actions.add(Action.at(Kind.UP, clamp(fingerX, 0, width - 1), clamp(fingerY, 0, height - 1)));
            fingerX = pointerX;
            fingerY = pointerY;
            actions.add(Action.at(Kind.DOWN, fingerX, fingerY));
            nextX = fingerX + swipeX;
            nextY = fingerY + swipeY;
        }
        fingerX = clamp(nextX, 0, width - 1);
        fingerY = clamp(nextY, 0, height - 1);
        actions.add(Action.at(Kind.MOVE, fingerX, fingerY));
    }

    private void liftScroll(List<Action> actions) {
        if (scrolling) {
            actions.add(Action.at(Kind.UP, fingerX, fingerY));
            scrolling = false;
            fingerDown = false;
        }
    }

    private float[] velocity(long nowNanos) {
        prune(nowNanos);
        if (samples.isEmpty()) {
            return new float[] {0f, 0f};
        }
        float dx = 0f;
        float dy = 0f;
        for (Sample sample : samples) {
            dx += sample.dx;
            dy += sample.dy;
        }
        long dt = Math.max(1L, nowNanos - samples.peekFirst().nanos);
        return new float[] {dx * 1_000_000_000f / dt, dy * 1_000_000_000f / dt};
    }

    private void prune(long nowNanos) {
        while (!samples.isEmpty() && nowNanos - samples.peekFirst().nanos > FLING_WINDOW_NS) {
            samples.removeFirst();
        }
    }

    private static float[] centre(byte[] report, boolean tip0, boolean tip1) {
        int n = 0;
        float x = 0;
        float y = 0;
        if (tip0) {
            x += u16(report, 3);
            y += u16(report, 5);
            n++;
        }
        if (tip1) {
            x += u16(report, 9);
            y += u16(report, 11);
            n++;
        }
        if (n == 0) {
            return new float[] {0, 0};
        }
        return new float[] {x / n, y / n};
    }

    private static int u16(byte[] report, int offset) {
        return (report[offset] & 0xFF) | ((report[offset + 1] & 0xFF) << 8);
    }

    private static float clamp(float value, float min, float max) {
        return Math.max(min, Math.min(max, value));
    }
}
