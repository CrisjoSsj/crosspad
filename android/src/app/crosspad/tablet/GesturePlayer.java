package app.crosspad.tablet;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.GestureDescription;
import android.graphics.Path;
import android.os.Handler;
import android.util.Log;
import android.view.ViewConfiguration;

import java.util.ArrayList;
import java.util.List;

/**
 * Sends {@link GestureMachine} actions with {@code dispatchGesture} and {@code continueStroke}.
 * Each segment starts where the previous ended; moves that arrive meanwhile are joined.
 */
final class GesturePlayer {
    private static final String TAG = "CrosspadGesture";
    private static final long SEGMENT_MS = 16;
    private static final long CLICK_MS = 40;
    private static final long FLING_MS = 24;

    private final AccessibilityService service;
    private final Handler main;
    private final GestureMachine machine;
    private final Runnable onReset;

    private GestureDescription.StrokeDescription stroke;
    private boolean inFlight;
    private boolean pendingLift;
    private boolean pendingFling;
    private float liftX;
    private float liftY;
    private float liftVx;
    private float liftVy;
    private final List<float[]> pendingMoves = new ArrayList<>();
    private float lastX;
    private float lastY;
    private boolean fingerDown;

    GesturePlayer(AccessibilityService service, Handler main, GestureMachine machine, Runnable onReset) {
        this.service = service;
        this.main = main;
        this.machine = machine;
        this.onReset = onReset;
    }

    void play(List<GestureMachine.Action> actions) {
        for (GestureMachine.Action action : actions) {
            switch (action.kind) {
                case DOWN:
                    down(action.x, action.y);
                    break;
                case MOVE:
                    move(action.x, action.y);
                    break;
                case UP:
                    lift(action.x, action.y, action.vx, action.vy, action.fling);
                    break;
                case LONG_PRESS:
                    longPress(action.x, action.y);
                    break;
                case BACK:
                    if (!service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)) {
                        Log.w(TAG, "The system refused back");
                    }
                    break;
                case RESET:
                    reset();
                    break;
                default:
                    break;
            }
        }
    }

    void release() {
        play(machine.releaseAll());
        if (fingerDown) {
            lift(lastX, lastY, 0, 0, false);
        }
    }

    private void down(float x, float y) {
        if (fingerDown) {
            lift(lastX, lastY, 0, 0, false);
        }
        lastX = x;
        lastY = y;
        fingerDown = true;
        Path path = point(x, y);
        stroke = new GestureDescription.StrokeDescription(path, 0, CLICK_MS, true);
        dispatch(stroke);
    }

    private void move(float x, float y) {
        if (!fingerDown) {
            down(x, y);
            return;
        }
        if (inFlight) {
            pendingMoves.add(new float[] {x, y});
            return;
        }
        continueTo(x, y, SEGMENT_MS, true);
    }

    private void lift(float x, float y, float vx, float vy, boolean fling) {
        pendingLift = true;
        pendingFling = fling;
        liftX = x;
        liftY = y;
        liftVx = vx;
        liftVy = vy;
        if (!inFlight) {
            finishLift();
        }
    }

    private void finishLift() {
        pendingLift = false;
        if (!fingerDown || stroke == null) {
            fingerDown = false;
            return;
        }
        float x = liftX;
        float y = liftY;
        if (pendingFling) {
            x = clamp(liftX + Math.signum(liftVx) * 12f);
            y = clampY(liftY + Math.signum(liftVy) * 12f);
        }
        continueTo(x, y, pendingFling ? FLING_MS : CLICK_MS, false);
        fingerDown = false;
        pendingMoves.clear();
    }

    private void longPress(float x, float y) {
        if (fingerDown) {
            lift(lastX, lastY, 0, 0, false);
        }
        lastX = x;
        lastY = y;
        fingerDown = true;
        Path path = point(x, y);
        long hold = ViewConfiguration.getLongPressTimeout() + 80L;
        stroke = new GestureDescription.StrokeDescription(path, 0, hold, false);
        dispatch(stroke);
        fingerDown = false;
    }

    private void continueTo(float x, float y, long duration, boolean willContinue) {
        if (stroke == null) {
            down(x, y);
            return;
        }
        Path path = new Path();
        path.moveTo(lastX, lastY);
        if (lastX == x && lastY == y) {
            path.lineTo(x + 0.1f, y);
        } else {
            path.lineTo(x, y);
        }
        lastX = x;
        lastY = y;
        try {
            stroke = stroke.continueStroke(path, 0, duration, willContinue);
        } catch (RuntimeException e) {
            reset();
            return;
        }
        dispatch(stroke);
    }

    private void dispatch(GestureDescription.StrokeDescription description) {
        GestureDescription gesture = new GestureDescription.Builder().addStroke(description).build();
        inFlight = true;
        boolean accepted = service.dispatchGesture(gesture, new AccessibilityService.GestureResultCallback() {
            @Override
            public void onCompleted(GestureDescription gestureDescription) {
                main.post(GesturePlayer.this::segmentDone);
            }

            @Override
            public void onCancelled(GestureDescription gestureDescription) {
                main.post(() -> {
                    reset();
                    onReset.run();
                });
            }
        }, main);
        if (!accepted) {
            inFlight = false;
            reset();
            onReset.run();
        }
    }

    private void segmentDone() {
        inFlight = false;
        if (pendingLift) {
            finishLift();
            return;
        }
        if (!pendingMoves.isEmpty()) {
            Path path = new Path();
            path.moveTo(lastX, lastY);
            for (float[] point : pendingMoves) {
                path.lineTo(point[0], point[1]);
                lastX = point[0];
                lastY = point[1];
            }
            pendingMoves.clear();
            try {
                stroke = stroke.continueStroke(path, 0, SEGMENT_MS, true);
            } catch (RuntimeException e) {
                reset();
                return;
            }
            dispatch(stroke);
        }
    }

    private void reset() {
        inFlight = false;
        fingerDown = false;
        pendingLift = false;
        pendingMoves.clear();
        stroke = null;
        machine.systemCancelled();
    }

    private static Path point(float x, float y) {
        Path path = new Path();
        path.moveTo(x, y);
        return path;
    }

    private static float clamp(float x) {
        return Math.max(0f, x);
    }

    private static float clampY(float y) {
        return Math.max(0f, y);
    }
}
