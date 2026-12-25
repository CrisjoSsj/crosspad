package app.crosspad.tablet;

import android.app.Application;
import android.os.Handler;
import android.os.Looper;

/**
 * Restores the accessibility service after a crash or a kill. It lives here because any
 * component can be the one that brings the process back: after a crash Android may bind
 * only the Quick Settings tile and never restart the foreground service.
 */
public final class CrosspadApp extends Application {
    /** Give the system a moment to bind a service it is already restarting. */
    private static final long RESTORE_DELAY_MS = 2000;

    @Override
    public void onCreate() {
        super.onCreate();
        // Once per process, so a failed bind cannot loop.
        new Handler(Looper.getMainLooper()).postDelayed(this::tryRestoreService, RESTORE_DELAY_MS);
    }

    private void tryRestoreService() {
        if (ServiceRecover.shouldRestore(
                Availability.isOn(this),
                EdgeService.isRunning(),
                AccessibilityRestarter.canWriteSecureSettings(this),
                AccessibilityRestarter.isOursListed(this),
                AccessibilityRestarter.wasInterrupted(this))
                && AccessibilityRestarter.enableOurs(this)) {
            CrosspadTileService.beginTurningOn(this);
        }
    }
}
