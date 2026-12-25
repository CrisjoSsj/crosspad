package app.crosspad.tablet;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.GestureDescription;
import android.content.Intent;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityEvent;

import java.io.IOException;

/**
 * Owns the edge strips. Accessibility overlays are used because HyperOS keeps accessibility
 * services alive and does not hide their windows over system screens.
 */
public final class EdgeService extends AccessibilityService {
    private static final String TAG = "CrosspadEdgeService";

    /** A short, slow swipe up from the bottom shows the HyperOS dock; a long or fast one goes home. */
    private static final int DOCK_SWIPE_START_ABOVE_EDGE_PX = 3;
    private static final int DOCK_SWIPE_DISTANCE_PX = 160;
    private static final long DOCK_SWIPE_DURATION_MS = 250;
    /** A sideways swipe on the gesture handle switches to the previous or next app. */
    private static final int SWITCH_SWIPE_ABOVE_EDGE_PX = 12;
    private static final float SWITCH_SWIPE_FROM = 0.3f;
    private static final float SWITCH_SWIPE_TO = 0.7f;
    private static final long SWITCH_SWIPE_DURATION_MS = 150;

    /** The running service, so commands arriving over USB reach it. */
    private static volatile EdgeService running;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private EdgeLink link;
    private WifiLink wifiLink;
    private WifiInput wifiInput;
    private EdgeLineView line;
    private WindowManager.LayoutParams lineParams;
    private DockStripView dockStrip;
    private boolean lineAdded;
    private boolean dockAdded;

    static boolean isRunning() {
        return running != null;
    }

    static boolean isAdbLinkConnected() {
        EdgeService service = running;
        return service != null && service.link != null && service.link.isConnected();
    }

    static boolean isOwnWifiLinkConnected() {
        EdgeService service = running;
        return service != null && service.wifiLink != null && service.wifiLink.isConnected();
    }

    /** The home screen and the tile call either helper link Wi-Fi. */
    static boolean isWifiMacConnected() {
        return isAdbLinkConnected() || isOwnWifiLinkConnected();
    }

    static void sendOnAdbLink(byte[] frame) {
        EdgeService service = running;
        if (service != null && service.link != null) {
            service.link.send(frame);
        }
    }

    static void sendOnOwnWifiLink(byte[] frame) {
        EdgeService service = running;
        if (service != null && service.wifiLink != null) {
            service.wifiLink.send(frame);
        }
    }

    static void sendOnHelperLinks(byte[] frame) {
        sendOnAdbLink(frame);
        sendOnOwnWifiLink(frame);
    }

    /** Moves the return strip on the main thread; a no-op when the service is down or already there. */
    static void placeReturnStrip() {
        EdgeService service = running;
        if (service != null) {
            service.mainHandler.post(service::moveReturnStripIfNeeded);
        }
    }

    /** Adds or removes the overlays to match the tile, without unbinding the accessibility service. */
    static void applySwitch() {
        EdgeService service = running;
        if (service != null) {
            service.mainHandler.post(service::syncOverlays);
        }
    }

    @Override
    protected void onServiceConnected() {
        // USB commands and the tile can arrive while the overlays are still being attached.
        running = this;
        AccessibilityRestarter.serviceCameUp(this);
        // A previous process may have died while the on-screen keyboard was hidden.
        getSoftKeyboardController().setShowMode(SHOW_MODE_AUTO);
        AccessoryLink.reopenAttached(this);
        link = new EdgeLink(this, command -> mainHandler.post(() -> onCommand(command)));
        try {
            link.start();
        } catch (IOException e) {
            // The adb socket is only for developer Wi-Fi; USB and Crosspad's own Wi-Fi still work.
            Log.e(TAG, "Could not open the adb edge socket", e);
            link = null;
        }
        startOwnWifiLink();
        syncOverlays();
        Availability.publish(this);
        KeepAliveService.sync(this);
        CrosspadTileService.serviceCameUp();
        CrosspadTileService.refresh(this);
        Log.i(TAG, "Edge strip ready");
    }

    /** Commands from the USB accessory link, run on the service's main thread. */
    static void deliverCommand(int command) {
        EdgeService service = running;
        if (service != null) {
            service.mainHandler.post(() -> service.onCommand(command));
        }
    }

    private void sendToMac(byte[] frame) {
        if (!Availability.isOn(this)) {
            return;
        }
        sendOnAdbLink(frame);
        sendOnOwnWifiLink(frame);
        AccessoryLink.send(frame);
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
        // No events are needed: the overlays receive hover input directly.
    }

    @Override
    public void onInterrupt() {
        // Nothing to interrupt: the service gives no spoken or haptic feedback.
    }

    @Override
    public boolean onUnbind(Intent intent) {
        releaseReturnStrip();
        return super.onUnbind(intent);
    }

    @Override
    public void onDestroy() {
        releaseReturnStrip();
        super.onDestroy();
    }

    /** Unbind and destroy both drop the strip; the Mac must hear value 2 if the tile is still on. */
    private void releaseReturnStrip() {
        if (running != this) {
            return;
        }
        running = null;
        detachOverlays();
        if (link != null) {
            link.stop();
            link = null;
        }
        if (wifiLink != null) {
            wifiLink.stop();
            wifiLink = null;
        }
        if (wifiInput != null) {
            wifiInput.onLinkLost();
            wifiInput = null;
        }
        Availability.publish(this);
        CrosspadTileService.refresh(this);
    }

    private void syncOverlays() {
        if (Availability.isOn(this)) {
            attachOverlays();
        } else {
            detachOverlays();
        }
        if (wifiInput != null) {
            wifiInput.onAvailabilityChanged();
        }
    }

    private void attachOverlays() {
        if (line != null) {
            return;
        }
        WindowManager windowManager = getSystemService(WindowManager.class);
        line = new EdgeLineView(this, (type, yFraction) -> {
            // Our own overlay pointer reports the strip; a stray hover must not double-fire.
            if (wifiInput != null && wifiInput.tabletHasCursor()) {
                return;
            }
            sendToMac(EdgeEvents.encode(type, yFraction));
        });
        lineParams = stripLayout(1, WindowManager.LayoutParams.MATCH_PARENT,
                ReturnEdge.gravity(this), "CrosspadEdge");
        windowManager.addView(line, lineParams);
        lineAdded = true;
        dockStrip = new DockStripView(this, rawX -> {
            if (wifiInput != null && wifiInput.tabletHasCursor()) {
                return;
            }
            showDock(rawX);
        });
        windowManager.addView(dockStrip, stripLayout(WindowManager.LayoutParams.MATCH_PARENT, 1,
                Gravity.LEFT | Gravity.BOTTOM, "CrosspadDock"));
        dockAdded = true;
    }

    private void detachOverlays() {
        if (dockStrip != null) {
            dockStrip.cancelPending();
        }
        removeIfAdded(dockStrip, dockAdded);
        removeIfAdded(line, lineAdded);
        dockAdded = false;
        lineAdded = false;
        dockStrip = null;
        line = null;
        lineParams = null;
    }

    private void onCommand(int command) {
        if (!Availability.isOn(this)
                && command != EdgeEvents.COMMAND_STRIP_LEFT
                && command != EdgeEvents.COMMAND_STRIP_RIGHT
                && command != EdgeEvents.COMMAND_GOODBYE) {
            // Off means no input: ignore app-switch and recents, but remember the return edge.
            return;
        }
        switch (command) {
            case EdgeEvents.COMMAND_SWITCH_NEXT_APP:
                switchApp(true);
                break;
            case EdgeEvents.COMMAND_SWITCH_PREVIOUS_APP:
                switchApp(false);
                break;
            case EdgeEvents.COMMAND_TOGGLE_RECENTS:
                // The recents action toggles: a second swipe closes the overview again.
                if (!performGlobalAction(GLOBAL_ACTION_RECENTS)) {
                    Log.w(TAG, "The system refused to show recent apps");
                }
                break;
            case EdgeEvents.COMMAND_HOME:
                if (!performGlobalAction(GLOBAL_ACTION_HOME)) {
                    Log.w(TAG, "The system refused to go to the home screen");
                }
                break;
            case EdgeEvents.COMMAND_STRIP_LEFT:
            case EdgeEvents.COMMAND_STRIP_RIGHT:
                ReturnEdge.applyCommand(this, command);
                if (wifiInput != null) {
                    wifiInput.onDisplayChanged();
                }
                break;
            case EdgeEvents.COMMAND_GOODBYE:
                // USB goodbye is handled on the accessory link; ignore a stray copy here.
                break;
            default:
                Log.w(TAG, "Unknown command from the Mac: " + command);
                break;
        }
    }

    @Override
    public void onConfigurationChanged(android.content.res.Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        if (wifiInput != null) {
            wifiInput.onDisplayChanged();
        }
        moveReturnStripIfNeeded();
    }

    private void startOwnWifiLink() {
        try {
            wifiInput = new WifiInput(this, mainHandler, new WifiInput.Host() {
                @Override
                public void sendToMac(byte[] frame) {
                    EdgeService.this.sendToMac(frame);
                }

                @Override
                public void showDock(float rawX) {
                    EdgeService.this.showDock(rawX);
                }

                @Override
                public boolean switchedOn() {
                    return Availability.isOn(EdgeService.this);
                }
            });
            wifiLink = new WifiLink(this, mainHandler, wifiInput, new WifiLink.Host() {
                @Override
                public void onCommand(int command) {
                    mainHandler.post(() -> EdgeService.this.onCommand(command));
                }

                @Override
                public byte[] greeting() {
                    return Availability.greeting(EdgeService.this);
                }
            });
            wifiLink.start();
        } catch (RuntimeException e) {
            // USB and adb must keep working if the Wi-Fi link cannot start.
            Log.e(TAG, "Could not start Crosspad's Wi-Fi link", e);
            wifiLink = null;
            wifiInput = null;
        }
    }

    private void moveReturnStripIfNeeded() {
        if (line == null || lineParams == null || !line.isAttachedToWindow()) {
            return;
        }
        int gravity = ReturnEdge.gravity(this);
        if (lineParams.gravity == gravity) {
            return;
        }
        lineParams.gravity = gravity;
        getSystemService(WindowManager.class).updateViewLayout(line, lineParams);
    }

    /** Next app: swipe right to left along the handle; previous app: left to right. */
    private void switchApp(boolean next) {
        Rect bounds = getSystemService(WindowManager.class).getCurrentWindowMetrics().getBounds();
        float y = bounds.bottom - SWITCH_SWIPE_ABOVE_EDGE_PX;
        float from = bounds.width() * (next ? SWITCH_SWIPE_TO : SWITCH_SWIPE_FROM);
        float to = bounds.width() * (next ? SWITCH_SWIPE_FROM : SWITCH_SWIPE_TO);
        dispatchSwipe(from, y, to, y, SWITCH_SWIPE_DURATION_MS);
    }

    private void showDock(float rawX) {
        if (!Availability.isOn(this)) {
            return;
        }
        Rect bounds = getSystemService(WindowManager.class).getCurrentWindowMetrics().getBounds();
        float startY = bounds.bottom - DOCK_SWIPE_START_ABOVE_EDGE_PX;
        dispatchSwipe(rawX, startY, rawX, startY - DOCK_SWIPE_DISTANCE_PX, DOCK_SWIPE_DURATION_MS);
    }

    private void dispatchSwipe(float fromX, float fromY, float toX, float toY, long durationMs) {
        if (!Availability.isOn(this)) {
            return;
        }
        Path swipe = new Path();
        swipe.moveTo(fromX, fromY);
        swipe.lineTo(toX, toY);
        GestureDescription gesture = new GestureDescription.Builder()
                .addStroke(new GestureDescription.StrokeDescription(swipe, 0, durationMs))
                .build();
        if (!dispatchGesture(gesture, null, null)) {
            Log.w(TAG, "The system refused a gesture");
        }
    }

    private void removeIfAdded(View view, boolean added) {
        if (view != null && added) {
            try {
                getSystemService(WindowManager.class).removeView(view);
            } catch (RuntimeException ignored) {
                // The window manager already dropped it.
            }
        }
    }

    private static WindowManager.LayoutParams stripLayout(int width, int height, int gravity, String title) {
        WindowManager.LayoutParams params = new WindowManager.LayoutParams(
                width,
                height,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                        | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT);
        params.gravity = gravity;
        params.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
        params.setFitInsetsTypes(0);
        params.setTitle(title);
        return params;
    }
}
