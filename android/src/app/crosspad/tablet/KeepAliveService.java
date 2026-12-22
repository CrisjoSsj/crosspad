package app.crosspad.tablet;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.graphics.drawable.Icon;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;

/**
 * Foreground service that stays up while the tile is on, so HyperOS is less likely to
 * treat Crosspad as a cached process. Type connectedDevice matches a link to the Mac.
 */
public final class KeepAliveService extends Service {
    static final String ACTION_TURN_OFF = "app.crosspad.tablet.TURN_OFF";

    private static final String TAG = "CrosspadKeepAlive";
    private static final String CHANNEL_ID = "crosspad";
    private static final int NOTIFICATION_ID = 1;
    /** Give the system a moment to bind a service it is already restarting. */
    private static final long RESTORE_DELAY_MS = 2000;

    private static volatile KeepAliveService running;
    /** One automatic restore per process, so a failed bind cannot loop. */
    private static volatile boolean restoreAttempted;

    private boolean restoreScheduled;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    static void sync(Context context) {
        Context app = context.getApplicationContext();
        Intent intent = new Intent(app, KeepAliveService.class);
        if (Availability.isOn(app)) {
            try {
                app.startForegroundService(intent);
            } catch (RuntimeException e) {
                // Android 12+ refuses a background start unless an exemption applies.
                Log.w(TAG, "Could not start the foreground service: " + e.getMessage());
            }
        } else {
            app.stopService(intent);
        }
    }

    static void refresh(Context context) {
        KeepAliveService current = running;
        if (current != null) {
            current.mainHandler.post(current::promote);
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && ACTION_TURN_OFF.equals(intent.getAction())) {
            Availability.setOn(this, false);
            stopForeground(STOP_FOREGROUND_REMOVE);
            stopSelf();
            return START_NOT_STICKY;
        }
        if (!Availability.isOn(this)) {
            // A startForegroundService call still owes startForeground, even if the switch flipped off.
            promote();
            stopForeground(STOP_FOREGROUND_REMOVE);
            stopSelf();
            return START_NOT_STICKY;
        }
        if (!promote()) {
            stopSelf();
            return START_NOT_STICKY;
        }
        running = this;
        AccessoryLink.reopenAttached(this);
        scheduleRestoreCheck();
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        mainHandler.removeCallbacksAndMessages(null);
        if (running == this) {
            running = null;
        }
        super.onDestroy();
    }

    private void scheduleRestoreCheck() {
        if (restoreAttempted || restoreScheduled) {
            return;
        }
        restoreScheduled = true;
        mainHandler.postDelayed(this::tryRestoreService, RESTORE_DELAY_MS);
    }

    private void tryRestoreService() {
        if (running != this) {
            return;
        }
        if (ServiceRecover.shouldRestore(
                Availability.isOn(this),
                EdgeService.isRunning(),
                AccessibilityRestarter.canWriteSecureSettings(this),
                AccessibilityRestarter.isOursListed(this),
                restoreAttempted) == 0) {
            return;
        }
        restoreAttempted = true;
        if (AccessibilityRestarter.enableOurs(this)) {
            CrosspadTileService.beginTurningOn(this);
        }
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private boolean promote() {
        try {
            ensureChannel();
            Notification notification = buildNotification();
            startForeground(NOTIFICATION_ID, notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
            return true;
        } catch (RuntimeException e) {
            // Missing type permission, a refused background start, or a bad notification
            // must not take the helper process down.
            Log.w(TAG, "Could not enter the foreground: " + e.getMessage());
            return false;
        }
    }

    private void ensureChannel() {
        NotificationChannel channel = new NotificationChannel(
                CHANNEL_ID, getString(R.string.app_name), NotificationManager.IMPORTANCE_LOW);
        channel.setSound(null, null);
        channel.enableVibration(false);
        channel.setShowBadge(false);
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
    }

    private Notification buildNotification() {
        int status = LinkStatus.of(AccessoryLink.isConnected(), EdgeService.isWifiMacConnected());
        int text;
        if (status == LinkStatus.CABLE) {
            text = R.string.notification_cable;
        } else if (status == LinkStatus.WIFI) {
            text = R.string.notification_wifi;
        } else {
            text = R.string.notification_waiting;
        }
        Intent turnOff = new Intent(this, KeepAliveService.class).setAction(ACTION_TURN_OFF);
        PendingIntent action = PendingIntent.getService(this, 0, turnOff,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_crosspad_tile)
                .setContentTitle(getString(R.string.app_name))
                .setContentText(getString(text))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .addAction(new Notification.Action.Builder(
                        Icon.createWithResource(this, R.drawable.ic_crosspad_tile),
                        getString(R.string.notification_turn_off),
                        action).build())
                .build();
    }
}
