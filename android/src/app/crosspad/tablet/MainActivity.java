package app.crosspad.tablet;

import android.app.Activity;
import android.app.KeyguardManager;
import android.app.NotificationManager;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.Switch;
import android.widget.TextView;

/**
 * Launcher screen: the same switch as the tile, the live Mac link, and the HyperOS
 * settings the helper still needs. It never asks for WRITE_SECURE_SETTINGS.
 */
@SuppressWarnings("deprecation")
public final class MainActivity extends Activity {
    private static final int CONTENT_MAX_DP = 640;

    private static volatile MainActivity visible;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private TextView stateView;
    private Switch shareSwitch;
    private View accessibilityRow;
    private View autostartRow;
    private View batteryRow;
    private View notificationsRow;
    private boolean bindingSwitch;

    static void refresh(Context context) {
        MainActivity current = visible;
        if (current != null) {
            current.mainHandler.post(current::bind);
        }
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        // API 35 draws edge-to-edge by default; older releases still need the opt-in.
        if (android.os.Build.VERSION.SDK_INT < 35) {
            getWindow().setDecorFitsSystemWindows(false);
        }
        setContentView(R.layout.activity_main);
        applyInsets();
        constrainContentWidth();

        stateView = findViewById(R.id.state);
        shareSwitch = findViewById(R.id.share);
        accessibilityRow = setUpRow(R.id.row_accessibility,
                R.string.home_accessibility, R.string.home_accessibility_why, this::openAccessibility);
        autostartRow = setUpRow(R.id.row_autostart,
                R.string.home_autostart, R.string.home_autostart_why, this::openAutostart);
        batteryRow = setUpRow(R.id.row_battery,
                R.string.home_battery, R.string.home_battery_why, this::openBattery);
        notificationsRow = setUpRow(R.id.row_notifications,
                R.string.home_notifications, R.string.home_notifications_why, this::openNotifications);

        shareSwitch.setOnCheckedChangeListener((button, checked) -> {
            if (bindingSwitch) {
                return;
            }
            CrosspadToggle.onTap(this, toggleHost());
            bind();
        });
    }

    private View setUpRow(int id, int title, int why, Runnable open) {
        View row = findViewById(id);
        ((TextView) row.findViewById(R.id.row_title)).setText(title);
        ((TextView) row.findViewById(R.id.row_why)).setText(why);
        row.setOnClickListener(v -> open.run());
        return row;
    }

    /** Done is quiet text; what is missing looks like the action it needs. */
    private void showStatus(View row, int text, boolean needsAction) {
        TextView status = row.findViewById(R.id.row_status);
        int side = Math.round((needsAction ? 18 : 0) * getResources().getDisplayMetrics().density);
        status.setText(text);
        status.setBackgroundResource(needsAction ? R.drawable.action_pill : 0);
        status.setTextColor(getColor(needsAction ? R.color.on_accent : R.color.accent));
        status.setPadding(side, 0, side, 0);
    }

    private void showDone(View row, int done) {
        showStatus(row, done == 1 ? R.string.home_done : R.string.home_needed, done != 1);
    }

    @Override
    protected void onResume() {
        super.onResume();
        visible = this;
        AccessoryLink.reopenAttached(this);
        KeepAliveService.sync(this);
        bind();
    }

    @Override
    protected void onPause() {
        if (visible == this) {
            visible = null;
        }
        super.onPause();
    }

    private CrosspadToggle.Host toggleHost() {
        return new CrosspadToggle.Host() {
            @Override
            public void unlockThen(Runnable action) {
                KeyguardManager keys = getSystemService(KeyguardManager.class);
                if (keys != null && keys.isKeyguardLocked()) {
                    keys.requestDismissKeyguard(MainActivity.this,
                            new KeyguardManager.KeyguardDismissCallback() {
                                @Override
                                public void onDismissSucceeded() {
                                    action.run();
                                    bind();
                                }

                                @Override
                                public void onDismissCancelled() {
                                    bind();
                                }

                                @Override
                                public void onDismissError() {
                                    bind();
                                }
                            });
                    return;
                }
                action.run();
            }

            @Override
            public void openAccessibilitySettings() {
                openAccessibility();
            }

            @Override
            public void refresh() {
                bind();
            }
        };
    }

    private void bind() {
        int line = HomeStatus.stateLine(
                Availability.isOn(this),
                EdgeService.isRunning(),
                AccessoryLink.isConnected(),
                EdgeService.isWifiMacConnected());
        stateView.setText(stateText(line));

        bindingSwitch = true;
        shareSwitch.setChecked(Availability.isOn(this) && EdgeService.isRunning());
        bindingSwitch = false;

        showDone(accessibilityRow, HomeStatus.accessibilityDone(EdgeService.isRunning()));

        Intent autostart = hyperOsAutostartIntent();
        autostartRow.setVisibility(
                HomeStatus.showAutostart(autostart != null) == 1 ? View.VISIBLE : View.GONE);
        // HyperOS does not tell apps whether autostart is on, so this row never says it is done.
        showStatus(autostartRow, R.string.home_check_settings, true);

        PowerManager power = getSystemService(PowerManager.class);
        boolean ignoring = power != null && power.isIgnoringBatteryOptimizations(getPackageName());
        showDone(batteryRow, HomeStatus.batteryDone(ignoring));

        boolean showNotifications = HomeStatus.showNotifications(android.os.Build.VERSION.SDK_INT) == 1;
        notificationsRow.setVisibility(showNotifications ? View.VISIBLE : View.GONE);
        if (showNotifications) {
            NotificationManager notes = getSystemService(NotificationManager.class);
            boolean enabled = notes != null && notes.areNotificationsEnabled();
            showDone(notificationsRow, HomeStatus.notificationsDone(enabled));
        }
    }

    private int stateText(int line) {
        if (line == HomeStatus.CABLE) {
            return R.string.home_state_cable;
        }
        if (line == HomeStatus.WIFI) {
            return R.string.home_state_wifi;
        }
        if (line == HomeStatus.NEEDS_ACCESSIBILITY) {
            return R.string.home_state_needs_accessibility;
        }
        if (line == HomeStatus.WAITING) {
            return R.string.home_state_waiting;
        }
        return R.string.home_state_off;
    }

    private void applyInsets() {
        View root = findViewById(R.id.root);
        root.setOnApplyWindowInsetsListener((view, insets) -> {
            android.graphics.Insets bars = insets.getInsets(
                    WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            return insets;
        });
    }

    private void constrainContentWidth() {
        View content = findViewById(R.id.content);
        int maxPx = Math.round(CONTENT_MAX_DP * getResources().getDisplayMetrics().density);
        int screen = getResources().getDisplayMetrics().widthPixels;
        ViewGroup.LayoutParams params = content.getLayoutParams();
        params.width = Math.min(screen, maxPx);
        content.setLayoutParams(params);
    }

    private void openAccessibility() {
        startOrAppDetails(new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS));
    }

    private void openAutostart() {
        Intent hyperOs = hyperOsAutostartIntent();
        startOrAppDetails(hyperOs != null ? hyperOs : appDetailsIntent());
    }

    private void openBattery() {
        Intent request = new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS);
        request.setData(Uri.parse("package:" + getPackageName()));
        if (canOpen(request)) {
            startOrAppDetails(request);
            return;
        }
        startOrAppDetails(new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS));
    }

    private void openNotifications() {
        Intent intent = new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS);
        intent.putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName());
        startOrAppDetails(intent);
    }

    private Intent hyperOsAutostartIntent() {
        Intent[] candidates = {
                componentIntent("com.miui.securitycenter",
                        "com.miui.permcenter.autostart.AutoStartManagementActivity"),
                componentIntent("com.miui.securitycenter",
                        "com.miui.permcenter.autostart.AutoStartDetailManagementActivity"),
        };
        for (Intent candidate : candidates) {
            if (canOpen(candidate)) {
                return candidate;
            }
        }
        return null;
    }

    private Intent componentIntent(String packageName, String className) {
        Intent intent = new Intent();
        intent.setComponent(new ComponentName(packageName, className));
        return intent;
    }

    private boolean canOpen(Intent intent) {
        return intent.resolveActivity(getPackageManager()) != null;
    }

    private void startOrAppDetails(Intent intent) {
        try {
            startActivity(intent);
        } catch (ActivityNotFoundException | SecurityException e) {
            try {
                startActivity(appDetailsIntent());
            } catch (ActivityNotFoundException ignored) {
                // The details screen is the last fallback; nothing else to open.
            }
        }
    }

    private Intent appDetailsIntent() {
        Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
        intent.setData(Uri.parse("package:" + getPackageName()));
        return intent;
    }
}
