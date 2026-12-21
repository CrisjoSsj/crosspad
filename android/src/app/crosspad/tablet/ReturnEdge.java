package app.crosspad.tablet;

import android.content.Context;
import android.content.SharedPreferences;
import android.view.Gravity;

/**
 * Which physical edge holds the return strip. The Mac commands this when the tablet sits
 * on its left or right; the last command is kept even if the accessibility service is down,
 * so the strip is already on the correct edge when the service starts.
 */
final class ReturnEdge {
    private static final String PREFS = "crosspad";
    private static final String KEY_RIGHT = "return_strip_right";

    private ReturnEdge() {
    }

    static boolean isStripCommand(int command) {
        return command == EdgeEvents.COMMAND_STRIP_LEFT || command == EdgeEvents.COMMAND_STRIP_RIGHT;
    }

    static void applyCommand(Context context, int command) {
        if (!isStripCommand(command)) {
            return;
        }
        boolean right = command == EdgeEvents.COMMAND_STRIP_RIGHT;
        prefs(context).edit().putBoolean(KEY_RIGHT, right).apply();
        EdgeService.placeReturnStrip();
    }

    /** Absolute LEFT/RIGHT: START/END would flip the strip when the tablet UI is RTL. */
    static int gravity(Context context) {
        int edge = prefs(context).getBoolean(KEY_RIGHT, false) ? Gravity.RIGHT : Gravity.LEFT;
        return edge | Gravity.TOP;
    }

    private static SharedPreferences prefs(Context context) {
        return context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }
}
