package app.crosspad.tablet;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.View;

/**
 * A 1-pixel strip along the bottom edge. When the mouse pointer rests on it, it asks for the
 * dock, like the Mac shows its Dock when the pointer reaches the bottom of the screen.
 */
final class DockStripView extends View {
    interface Listener {
        void onDockRequested(float rawX);
    }

    /** Long enough that passing over the edge does not open the dock. */
    private static final long DWELL_MS = 300;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Listener listener;
    private Runnable pending;

    DockStripView(Context context, Listener listener) {
        super(context);
        this.listener = listener;
    }

    @Override
    public boolean onHoverEvent(MotionEvent event) {
        if (!event.isFromSource(InputDevice.SOURCE_MOUSE)) {
            return false;
        }
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_HOVER_ENTER:
                float rawX = event.getRawX();
                cancelPending();
                pending = () -> {
                    pending = null;
                    listener.onDockRequested(rawX);
                };
                handler.postDelayed(pending, DWELL_MS);
                break;
            case MotionEvent.ACTION_HOVER_EXIT:
                cancelPending();
                break;
            default:
                break;
        }
        return true;
    }

    void cancelPending() {
        if (pending != null) {
            handler.removeCallbacks(pending);
            pending = null;
        }
    }
}
