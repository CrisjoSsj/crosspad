package app.crosspad.tablet;

import java.util.ArrayList;
import java.util.List;

/**
 * Software pointer for the Wi-Fi link. HID deltas are scaled by the display density; the
 * return strip is 1 px wide, matching {@code EdgeLineView}.
 */
final class WifiPointer {
    /** Starting factor: HID units times display density. Tune on the tablet if motion feels wrong. */
    static final float HID_DELTA_FACTOR = 1f;
    static final int STRIP_PX = 1;

    static final class Edge {
        final byte type;
        final float yFraction;

        Edge(byte type, float yFraction) {
            this.type = type;
            this.yFraction = yFraction;
        }
    }

    private int width;
    private int height;
    private float density;
    private boolean returnOnRight;
    private float x;
    private float y;
    private boolean onStrip;

    WifiPointer(int width, int height, float density, boolean returnOnRight) {
        setDisplay(width, height, density, returnOnRight);
        parkAtCentre();
    }

    void setDisplay(int width, int height, float density, boolean returnOnRight) {
        this.width = Math.max(1, width);
        this.height = Math.max(1, height);
        this.density = density <= 0f ? 1f : density;
        this.returnOnRight = returnOnRight;
        x = clamp(x, 0, this.width - 1);
        y = clamp(y, 0, this.height - 1);
        onStrip = onReturnStrip();
    }

    void parkAtCentre() {
        x = (width - 1) / 2f;
        y = (height - 1) / 2f;
        onStrip = onReturnStrip();
    }

    int x() {
        return Math.round(x);
    }

    int y() {
        return Math.round(y);
    }

    float xExact() {
        return x;
    }

    float yExact() {
        return y;
    }

    boolean atBottom() {
        return y >= height - STRIP_PX;
    }

    boolean onReturnStrip() {
        if (returnOnRight) {
            return x >= width - STRIP_PX;
        }
        return x < STRIP_PX;
    }

    List<Edge> move(int dx, int dy) {
        x = clamp(x + dx * density * HID_DELTA_FACTOR, 0, width - 1);
        y = clamp(y + dy * density * HID_DELTA_FACTOR, 0, height - 1);
        return edgeEvents();
    }

    /** Parking slams the pointer into the return edge, then steps just inside the screen. */
    List<Edge> park(int slamDx, int stepDx) {
        List<Edge> events = new ArrayList<>();
        events.addAll(move(slamDx, 0));
        events.addAll(move(stepDx, 0));
        return events;
    }

    private List<Edge> edgeEvents() {
        List<Edge> events = new ArrayList<>();
        boolean now = onReturnStrip();
        float fraction = height <= 1 ? 0f : y / (height - 1);
        if (now && !onStrip) {
            events.add(new Edge(EdgeEvents.ENTER, fraction));
        } else if (now) {
            events.add(new Edge(EdgeEvents.MOVE, fraction));
        } else if (onStrip) {
            events.add(new Edge(EdgeEvents.EXIT, fraction));
        }
        onStrip = now;
        return events;
    }

    private static float clamp(float value, float min, float max) {
        return Math.max(min, Math.min(max, value));
    }
}
