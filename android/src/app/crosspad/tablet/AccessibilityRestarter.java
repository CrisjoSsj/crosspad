package app.crosspad.tablet;

import android.Manifest;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;

/**
 * Turns Crosspad's accessibility service back on through secure settings. The permission is
 * granted only over adb; without it the caller falls back to the settings screen.
 */
final class AccessibilityRestarter {
    private static final String TAG = "CrosspadA11y";
    private static final String PREFS = "accessibility-restore";
    private static final String KEY_RESTORING = "restoring";
    /**
     * The system reads the list some time after each write. Without a pause it only sees the
     * final list, equal to the old one, and keeps the service marked as crashed.
     */
    private static final long REMOVAL_SEEN_MS = 500;

    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    /** Main thread only: our component is out of the list and about to go back in. */
    private static boolean addPending;

    private AccessibilityRestarter() {
    }

    static boolean canWriteSecureSettings(Context context) {
        return context.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS)
                == PackageManager.PERMISSION_GRANTED;
    }

    /** True when the enabled list still names our component, including after a crash. */
    static boolean isOursListed(Context context) {
        return AccessibilityServices.containsOurs(enabledServices(context));
    }

    /** True when a restore removed our component and the process died before adding it back. */
    static boolean wasInterrupted(Context context) {
        return prefs(context).getBoolean(KEY_RESTORING, false);
    }

    static void serviceCameUp(Context context) {
        if (wasInterrupted(context)) {
            prefs(context).edit().remove(KEY_RESTORING).apply();
        }
    }

    /**
     * Removes our component and adds it again so the system binds a service it marked crashed.
     * Other enabled services are left exactly as they were. Returns false when the caller must
     * send the person to the settings screen instead.
     */
    static boolean enableOurs(Context context) {
        if (!canWriteSecureSettings(context)) {
            return false;
        }
        Context app = context.getApplicationContext();
        if (addPending) {
            return true;
        }
        String current = enabledServices(app);
        if (!AccessibilityServices.containsOurs(current)) {
            return addOurs(app);
        }
        // On disk before the removal: if the process dies now, the next one must finish the job.
        if (!prefs(app).edit().putBoolean(KEY_RESTORING, true).commit()) {
            Log.w(TAG, "Could not record the restore; leaving accessibility as it is");
            return false;
        }
        if (!write(app, AccessibilityServices.withoutOurs(current))) {
            return false;
        }
        addPending = true;
        MAIN.postDelayed(() -> {
            addPending = false;
            addOurs(app);
        }, REMOVAL_SEEN_MS);
        return true;
    }

    private static boolean addOurs(Context app) {
        // Read again: another service may have been switched on or off during the pause.
        String with = AccessibilityServices.withOurs(
                enabledServices(app), AccessibilityServices.FLATTENED);
        if (!write(app, with)) {
            return false;
        }
        prefs(app).edit().remove(KEY_RESTORING).apply();
        return true;
    }

    private static boolean write(Context app, String services) {
        try {
            Settings.Secure.putString(app.getContentResolver(),
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, services);
            if (!services.isEmpty()) {
                Settings.Secure.putInt(app.getContentResolver(),
                        Settings.Secure.ACCESSIBILITY_ENABLED, 1);
            }
            return true;
        } catch (SecurityException e) {
            Log.w(TAG, "Could not write accessibility settings: " + e.getMessage());
            return false;
        }
    }

    private static String enabledServices(Context context) {
        return Settings.Secure.getString(
                context.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
    }

    private static SharedPreferences prefs(Context context) {
        return context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }
}
