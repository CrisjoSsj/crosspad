package app.crosspad.tablet;

import android.content.Context;
import android.content.SharedPreferences;

/**
 * Whether the tablet accepts the Mac's cursor. The Quick Settings tile is the only writer;
 * the links read this on every greeting so a reconnect cannot advertise a stale switch.
 */
final class Availability {
    private static final String PREFS = "crosspad";
    private static final String KEY_ON = "available";

    private Availability() {
    }

    static boolean isOn(Context context) {
        return prefs(context).getBoolean(KEY_ON, true);
    }

    static byte[] greeting(Context context) {
        return EdgeEvents.greeting(isOn(context));
    }

    static void setOn(Context context, boolean on) {
        Context app = context.getApplicationContext();
        if (isOn(app) == on) {
            return;
        }
        prefs(app).edit().putBoolean(KEY_ON, on).apply();
        byte[] frame = EdgeEvents.encodeAvailability(on);
        AccessoryLink.send(frame);
        EdgeService.sendOnAdbLink(frame);
        CrosspadTileService.refresh(app);
    }

    private static SharedPreferences prefs(Context context) {
        return context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }
}
