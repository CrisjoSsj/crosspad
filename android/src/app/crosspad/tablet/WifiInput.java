package app.crosspad.tablet;

import android.accessibilityservice.AccessibilityService;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.os.Handler;
import android.view.Gravity;
import android.view.WindowManager;

import java.util.List;

/**
 * Main-thread side of the Wi-Fi link: pointer overlay, gestures, keyboard, clipboard.
 * USB and adb keep using the real HID pointer; this class runs only for Crosspad's own link.
 */
final class WifiInput {
    private static final long DOCK_DWELL_MS = 300;
    /** A wheel swipe ends if no further notch arrives, so the finger cannot stay down. */
    static final long WHEEL_IDLE_MS = 80;

    interface Host {
        void sendToMac(byte[] frame);

        void showDock(float rawX);

        boolean switchedOn();
    }

    private final AccessibilityService service;
    private final Handler main;
    private final Host host;
    private final GestureMachine gestures = new GestureMachine();
    private final GesturePlayer player;
    private final KeyboardPlayer keyboard;

    private WifiPointer pointer;
    private PointerView pointerView;
    private boolean tabletHasCursor;
    private boolean pointerAdded;
    private final KeyboardMode keyboardMode;
    private Runnable pendingDock;
    private final DockVisit dockVisit = new DockVisit();
    private final Runnable endWheel = this::endWheelSwipe;

    WifiInput(AccessibilityService service, Handler main, Host host) {
        this.service = service;
        this.main = main;
        this.host = host;
        this.player = new GesturePlayer(service, main, gestures, this::releaseAll);
        this.keyboard = new KeyboardPlayer(service, main);
        this.keyboardMode = new KeyboardMode(new KeyboardMode.Control() {
            @Override
            public int getShowMode() {
                return service.getSoftKeyboardController().getShowMode();
            }

            @Override
            public boolean setShowMode(int mode) {
                return service.getSoftKeyboardController().setShowMode(mode);
            }
        });
        rebuildPointer();
    }

    boolean tabletHasCursor() {
        return tabletHasCursor;
    }

    void onDisplayChanged() {
        rebuildPointer();
        if (pointerView != null) {
            pointerView.moveTo(pointer.xExact(), pointer.yExact());
        }
    }

    void onMouse(byte[] report) {
        if (!host.switchedOn() || !tabletHasCursor) {
            return;
        }
        List<WifiPointer.Edge> edges = pointer.move(report[1], report[2]);
        for (WifiPointer.Edge edge : edges) {
            host.sendToMac(EdgeEvents.encode(edge.type, edge.yFraction));
        }
        if (pointerView != null) {
            pointerView.moveTo(pointer.xExact(), pointer.yExact());
        }
        player.play(gestures.mouse(report, pointer.xExact(), pointer.yExact(), System.nanoTime()));
        if (report[3] != 0 || report[4] != 0) {
            main.removeCallbacks(endWheel);
            main.postDelayed(endWheel, WHEEL_IDLE_MS);
        } else {
            main.removeCallbacks(endWheel);
        }
        dockIfNeeded();
    }

    void onTouchpad(byte[] report) {
        if (!host.switchedOn() || !tabletHasCursor) {
            return;
        }
        player.play(gestures.touchpad(report, pointer.xExact(), pointer.yExact(), System.nanoTime()));
    }

    void onKeyboard(byte[] report) {
        if (!host.switchedOn() || !tabletHasCursor) {
            return;
        }
        keyboard.report(report);
    }

    void onText(String text) {
        if (!host.switchedOn() || !tabletHasCursor) {
            return;
        }
        keyboard.commit(text);
    }

    void onClipboard(String text) {
        if (!host.switchedOn()) {
            return;
        }
        ClipboardManager clipboard = service.getSystemService(ClipboardManager.class);
        if (clipboard != null) {
            clipboard.setPrimaryClip(ClipData.newPlainText("", text));
        }
    }

    void onCursor(boolean hasCursor) {
        if (hasCursor && host.switchedOn()) {
            takeCursor();
        } else {
            giveCursorBack();
        }
    }

    void onAvailabilityChanged() {
        if (!host.switchedOn()) {
            giveCursorBack();
        }
    }

    void onLinkLost() {
        giveCursorBack();
    }

    private void endWheelSwipe() {
        player.play(gestures.endScroll());
    }

    void releaseAll() {
        main.removeCallbacks(endWheel);
        player.release();
        keyboard.releaseAll();
        cancelDock();
        dockVisit.move(false);
    }

    private void takeCursor() {
        tabletHasCursor = true;
        rebuildPointer();
        attachPointer();
        hideKeyboard(true);
    }

    private void giveCursorBack() {
        tabletHasCursor = false;
        releaseAll();
        detachPointer();
        hideKeyboard(false);
    }

    private void hideKeyboard(boolean hide) {
        if (hide) {
            keyboardMode.hide();
        } else {
            keyboardMode.restore();
        }
    }

    private void dockIfNeeded() {
        boolean atBottom = pointer.atBottom();
        if (!dockVisit.move(atBottom)) {
            if (!atBottom) {
                cancelDock();
            }
            return;
        }
        float x = pointer.xExact();
        pendingDock = () -> {
            pendingDock = null;
            if (tabletHasCursor && host.switchedOn() && pointer.atBottom()) {
                host.showDock(x);
            }
        };
        main.postDelayed(pendingDock, DOCK_DWELL_MS);
    }

    private void cancelDock() {
        if (pendingDock != null) {
            main.removeCallbacks(pendingDock);
            pendingDock = null;
        }
    }

    private void rebuildPointer() {
        Rect bounds = service.getSystemService(WindowManager.class).getCurrentWindowMetrics().getBounds();
        float density = service.getResources().getDisplayMetrics().density;
        boolean right = (ReturnEdge.gravity(service) & Gravity.RIGHT) == Gravity.RIGHT;
        if (pointer == null) {
            pointer = new WifiPointer(bounds.width(), bounds.height(), density, right);
        } else {
            pointer.setDisplay(bounds.width(), bounds.height(), density, right);
        }
        gestures.setBounds(bounds.width(), bounds.height());
    }

    private void attachPointer() {
        if (pointerView != null) {
            pointerView.moveTo(pointer.xExact(), pointer.yExact());
            return;
        }
        pointerView = new PointerView(service);
        WindowManager.LayoutParams params = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                        | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT);
        params.gravity = Gravity.TOP | Gravity.LEFT;
        params.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
        params.setFitInsetsTypes(0);
        params.setTitle("CrosspadPointer");
        service.getSystemService(WindowManager.class).addView(pointerView, params);
        pointerAdded = true;
        pointerView.moveTo(pointer.xExact(), pointer.yExact());
    }

    private void detachPointer() {
        // isAttachedToWindow stays false until the first frame; a view that addView accepted
        // must still be removed or the overlay stays on screen.
        if (pointerView != null && pointerAdded) {
            try {
                service.getSystemService(WindowManager.class).removeView(pointerView);
            } catch (RuntimeException ignored) {
                // The window manager already dropped it.
            }
        }
        pointerAdded = false;
        pointerView = null;
    }
}
