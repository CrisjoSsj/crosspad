package app.crosspad.tablet;

import android.content.Context;

/** Shared tap path for the Quick Settings tile and the home-screen switch. */
final class CrosspadToggle {
    interface Host {
        void unlockThen(Runnable action);

        void openAccessibilitySettings();

        void refresh();
    }

    private CrosspadToggle() {
    }

    static void onTap(Context context, Host host) {
        int action = TileTap.onTap(
                Availability.isOn(context), EdgeService.isRunning(), CrosspadTileService.isTurningOn());
        if (action == TileTap.TURN_OFF) {
            CrosspadTileService.clearTurningOn();
            Availability.setOn(context, false);
            host.refresh();
            return;
        }
        host.unlockThen(() -> {
            Availability.setOn(context, true);
            if (!EdgeService.isRunning()) {
                if (AccessibilityRestarter.enableOurs(context)) {
                    CrosspadTileService.beginTurningOn(context);
                } else {
                    host.openAccessibilitySettings();
                }
            }
            host.refresh();
        });
    }
}
