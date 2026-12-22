package app.crosspad.tablet;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.GestureDescription;
import android.graphics.Path;
import android.os.Handler;
import android.util.Log;
import android.view.ViewConfiguration;

import java.util.List;

/**
 * Sends {@link GestureMachine} actions with {@code dispatchGesture} and {@code continueStroke}.
 * {@link GestureQueue} keeps one stroke in flight so a new click cannot cancel the previous one.
 */
final class GesturePlayer {
    private static final String TAG = "CrosspadGesture";
    private final AccessibilityService service;
    private final Handler main;
    private final GestureMachine machine;
    private final Runnable onReset;
    private final GestureQueue queue;

    private GestureDescription.StrokeDescription stroke;

    GesturePlayer(AccessibilityService service, Handler main, GestureMachine machine, Runnable onReset) {
        this.service = service;
        this.main = main;
        this.machine = machine;
        this.onReset = onReset;
        long hold = ViewConfiguration.getLongPressTimeout() + 80L;
        this.queue = new GestureQueue(this::dispatch, hold);
    }

    void play(List<GestureMachine.Action> actions) {
        for (GestureMachine.Action action : actions) {
            switch (action.kind) {
                case BACK:
                    if (!service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)) {
                        Log.w(TAG, "The system refused back");
                    }
                    break;
                case RESET:
                    reset();
                    break;
                default:
                    queue.submit(List.of(action));
                    break;
            }
        }
    }

    void release() {
        play(machine.releaseAll());
        queue.release();
    }

    private boolean dispatch(GestureQueue.Stroke next) {
        try {
            stroke = description(next);
        } catch (RuntimeException e) {
            reset();
            onReset.run();
            return false;
        }
        GestureDescription gesture = new GestureDescription.Builder().addStroke(stroke).build();
        boolean accepted = service.dispatchGesture(gesture, new AccessibilityService.GestureResultCallback() {
            @Override
            public void onCompleted(GestureDescription gestureDescription) {
                main.post(queue::completed);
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
            reset();
            onReset.run();
        }
        return accepted;
    }

    private GestureDescription.StrokeDescription description(GestureQueue.Stroke next) {
        Path path = new Path();
        path.moveTo(next.fromX, next.fromY);
        // A path with only moveTo is a touch that does not move; a lineTo offset would
        // make the next continued stroke start somewhere else.
        if (next.fromX != next.toX || next.fromY != next.toY) {
            path.lineTo(next.toX, next.toY);
        }
        if (next.kind == GestureQueue.Kind.DOWN || next.kind == GestureQueue.Kind.LONG_PRESS || stroke == null) {
            return new GestureDescription.StrokeDescription(path, 0, next.durationMs, next.willContinue);
        }
        return stroke.continueStroke(path, 0, next.durationMs, next.willContinue);
    }

    private void reset() {
        queue.cancelled();
        stroke = null;
        machine.systemCancelled();
    }
}
