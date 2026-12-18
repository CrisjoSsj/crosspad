package app.crosspad.tablet;

import android.content.Context;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.PointerIcon;
import android.view.View;

/** A 1-pixel-wide strip at the screen edge that reports mouse hover enter, move and exit. */
final class EdgeLineView extends View {
    interface Listener {
        void onEdgeHover(byte type, float yFraction);
    }

    private final Listener listener;

    EdgeLineView(Context context, Listener listener) {
        super(context);
        this.listener = listener;
        // After the cursor returns to the Mac, the tablet pointer rests on this strip:
        // an empty icon hides it at once instead of after Android's inactivity timeout.
        setPointerIcon(PointerIcon.getSystemIcon(context, PointerIcon.TYPE_NULL));
    }

    @Override
    public boolean onHoverEvent(MotionEvent event) {
        if (!event.isFromSource(InputDevice.SOURCE_MOUSE)) {
            return false;
        }
        int height = getHeight();
        if (height <= 0) {
            return true;
        }
        float yFraction = event.getY() / height;
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_HOVER_ENTER:
                listener.onEdgeHover(EdgeEvents.ENTER, yFraction);
                break;
            case MotionEvent.ACTION_HOVER_MOVE:
                listener.onEdgeHover(EdgeEvents.MOVE, yFraction);
                break;
            case MotionEvent.ACTION_HOVER_EXIT:
                listener.onEdgeHover(EdgeEvents.EXIT, yFraction);
                break;
            default:
                break;
        }
        return true;
    }
}
