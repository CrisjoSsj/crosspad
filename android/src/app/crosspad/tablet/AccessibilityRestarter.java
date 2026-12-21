package app.crosspad.tablet;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.provider.Settings;
import android.util.Log;

/**
 * Turns Crosspad's accessibility service back on through secure settings. The permission is
 * granted only over adb; without it the caller falls back to the settings screen.
 */
final class AccessibilityRestarter {
    private static final String TAG = "CrosspadA11y";

    private AccessibilityRestarter() {
    }

    static boolean canWriteSecureSettings(Context context) {
        return context.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS)
                == PackageManager.PERMISSION_GRANTED;
    }

    /** True when the enabled list still names our component, including after a crash. */
    static boolean isOursListed(Context context) {
        String current = Settings.Secure.getString(
                context.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
        return AccessibilityServices.containsOurs(current);
    }

    /**
     * Removes our component and adds it again so the system binds a service it marked crashed.
     * Other enabled services are left exactly as they were.
     */
    static boolean enableOurs(Context context) {
        if (!canWriteSecureSettings(context)) {
            return false;
        }
        try {
            String current = Settings.Secure.getString(
                    context.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
            String without = AccessibilityServices.withoutOurs(current);
            Settings.Secure.putString(context.getContentResolver(),
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, without);
            String with = AccessibilityServices.withOurs(without, AccessibilityServices.FLATTENED);
            Settings.Secure.putString(context.getContentResolver(),
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, with);
            Settings.Secure.putInt(context.getContentResolver(),
                    Settings.Secure.ACCESSIBILITY_ENABLED, 1);
            return true;
        } catch (SecurityException e) {
            Log.w(TAG, "Could not write accessibility settings: " + e.getMessage());
            return false;
        }
    }
}
