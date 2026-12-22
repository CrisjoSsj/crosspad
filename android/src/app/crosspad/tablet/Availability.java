package app.crosspad.tablet;

import android.content.Context;
import android.content.SharedPreferences;

/**
 * Whether the tablet accepts the Mac's cursor. The Quick Settings tile and the home
 * switch write the same flag; the value sent on the wire also depends on the service.
 */
final class Availability {
    private static final String PREFS = "crosspad";
    private static final String KEY_ON = "available";

    private Availability() {
    }

    static boolean isOn(Context context) {
        return prefs(context).getBoolean(KEY_ON, true);
    }

    static int currentValue(Context context) {
        return AvailabilityValue.of(isOn(context), EdgeService.isRunning());
    }

    static byte[] greeting(Context context) {
        return EdgeEvents.greeting(currentValue(context));
    }

    static void setOn(Context context, boolean on) {
        Context app = context.getApplicationContext();
        if (isOn(app) == on) {
            publish(app);
            EdgeService.applySwitch();
            KeepAliveService.sync(app);
            return;
        }
        prefs(app).edit().putBoolean(KEY_ON, on).apply();
        publish(app);
        EdgeService.applySwitch();
        KeepAliveService.sync(app);
        CrosspadTileService.refresh(app);
    }

    /** Tells the Mac the combined switch-and-service value on the adb link and on Crosspad's own Wi-Fi link. */
    static void publish(Context context) {
        byte[] frame = EdgeEvents.encodeAvailability(currentValue(context));
        AccessoryLink.send(frame);
        EdgeService.sendOnHelperLinks(frame);
    }

    private static SharedPreferences prefs(Context context) {
        return context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }
}
