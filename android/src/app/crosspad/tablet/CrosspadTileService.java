package app.crosspad.tablet;

import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.drawable.Icon;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import android.util.Log;

/**
 * Quick Settings switch for Crosspad. Turning the tablet on is refused until the device is
 * unlocked, so a locked tablet cannot be handed the Mac's input.
 */
public final class CrosspadTileService extends TileService {
    private static final String TAG = "CrosspadTile";
    /** If the service has not bound by then, the tile stops saying it is turning on. */
    private static final long TURNING_ON_TIMEOUT_MS = 5000;

    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private static volatile CrosspadTileService listening;
    /** True after a tap asked the system to bind the service and it has not come up yet. */
    private static volatile boolean turningOn;
    private static Context turningOnApp;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private static final Runnable TURNING_ON_TIMEOUT = () -> {
        if (!turningOn) {
            return;
        }
        if (EdgeService.isRunning()) {
            turningOn = false;
            return;
        }
        turningOn = false;
        if (turningOnApp != null) {
            refresh(turningOnApp);
        }
    };

    static void refresh(Context context) {
        KeepAliveService.refresh(context);
        MainActivity.refresh(context);
        CrosspadTileService current = listening;
        if (current != null) {
            current.mainHandler.post(current::publish);
        }
        try {
            requestListeningState(context.getApplicationContext(),
                    new ComponentName(context, CrosspadTileService.class));
        } catch (RuntimeException e) {
            // Active-tile updates can be refused before the user adds the tile; the next listen
            // still paints the current state.
            Log.w(TAG, "Could not refresh the Quick Settings tile: " + e.getMessage());
        }
    }

    static boolean isTurningOn() {
        return turningOn;
    }

    static void beginTurningOn(Context context) {
        turningOn = true;
        turningOnApp = context.getApplicationContext();
        MAIN.removeCallbacks(TURNING_ON_TIMEOUT);
        MAIN.postDelayed(TURNING_ON_TIMEOUT, TURNING_ON_TIMEOUT_MS);
        refresh(turningOnApp);
    }

    static void clearTurningOn() {
        turningOn = false;
        MAIN.removeCallbacks(TURNING_ON_TIMEOUT);
    }

    static void serviceCameUp() {
        clearTurningOn();
    }

    @Override
    public void onStartListening() {
        listening = this;
        AccessoryLink.reopenAttached(this);
        Availability.publish(this);
        KeepAliveService.sync(this);
        publish();
    }

    @Override
    public void onStopListening() {
        if (listening == this) {
            listening = null;
        }
    }

    @Override
    public void onClick() {
        AccessoryLink.reopenAttached(this);
        CrosspadToggle.onTap(this, new CrosspadToggle.Host() {
            @Override
            public void unlockThen(Runnable action) {
                // unlockAndRun closes the panel even when there is nothing to unlock.
                if (isLocked()) {
                    unlockAndRun(action);
                } else {
                    action.run();
                }
            }

            @Override
            public void openAccessibilitySettings() {
                CrosspadTileService.this.openAccessibilitySettings();
            }

            @Override
            public void refresh() {
                publish();
            }
        });
    }

    private void publish() {
        Tile tile = getQsTile();
        if (tile == null) {
            return;
        }
        tile.setLabel(getString(R.string.app_name));
        tile.setIcon(Icon.createWithResource(this, R.drawable.ic_crosspad_tile));
        if (!Availability.isOn(this)) {
            tile.setState(Tile.STATE_INACTIVE);
            tile.setSubtitle(getString(R.string.tile_off));
        } else if (!EdgeService.isRunning()) {
            tile.setState(Tile.STATE_INACTIVE);
            tile.setSubtitle(getString(turningOn
                    ? R.string.tile_turning_on
                    : R.string.tile_need_accessibility));
        } else if (AccessoryLink.isConnected() || EdgeService.isWifiMacConnected()) {
            tile.setState(Tile.STATE_ACTIVE);
            tile.setSubtitle(getString(R.string.tile_connected));
        } else {
            tile.setState(Tile.STATE_ACTIVE);
            tile.setSubtitle(getString(R.string.tile_waiting));
        }
        tile.setContentDescription(tile.getLabel());
        tile.updateTile();
    }

    private void openAccessibilitySettings() {
        Intent intent = new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS);
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        // Target SDK 36: the Intent overload throws on API 34+, so only older devices use it.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            PendingIntent pending = PendingIntent.getActivity(this, 0, intent,
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            startActivityAndCollapse(pending);
        } else {
            startActivityAndCollapseLegacy(intent);
        }
    }

    @SuppressWarnings("deprecation")
    private void startActivityAndCollapseLegacy(Intent intent) {
        startActivityAndCollapse(intent);
    }
}
