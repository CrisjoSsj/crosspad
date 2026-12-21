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

    private static volatile CrosspadTileService listening;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    static void refresh(Context context) {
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

    @Override
    public void onStartListening() {
        listening = this;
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
        if (!EdgeService.isRunning()) {
            openAccessibilitySettings();
            return;
        }
        if (Availability.isOn(this)) {
            Availability.setOn(this, false);
            publish();
            return;
        }
        unlockAndRun(() -> {
            if (!EdgeService.isRunning()) {
                openAccessibilitySettings();
                return;
            }
            Availability.setOn(this, true);
            publish();
        });
    }

    private void publish() {
        Tile tile = getQsTile();
        if (tile == null) {
            return;
        }
        tile.setLabel(getString(R.string.app_name));
        tile.setIcon(Icon.createWithResource(this, R.drawable.ic_crosspad_tile));
        if (!EdgeService.isRunning()) {
            tile.setState(Tile.STATE_INACTIVE);
            tile.setSubtitle(getString(R.string.tile_need_accessibility));
        } else if (!Availability.isOn(this)) {
            tile.setState(Tile.STATE_INACTIVE);
            tile.setSubtitle(getString(R.string.tile_off));
        } else if (AccessoryLink.isConnected() || EdgeService.isAdbMacConnected()) {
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
