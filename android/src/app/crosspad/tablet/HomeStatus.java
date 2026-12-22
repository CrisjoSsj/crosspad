package app.crosspad.tablet;

/** Home-screen state line and which setup rows are done, missing, or unreadable. */
final class HomeStatus {
    static final int WAITING = 0;
    static final int CABLE = 1;
    static final int WIFI = 2;
    static final int OFF = 3;
    static final int NEEDS_ACCESSIBILITY = 4;

    private HomeStatus() {
    }

    /** Without the service the cursor cannot come back, so that matters more than the link. */
    static int stateLine(boolean switchedOn, boolean serviceRunning, boolean usbConnected, boolean wifiConnected) {
        if (!switchedOn) {
            return OFF;
        }
        if (!serviceRunning) {
            return NEEDS_ACCESSIBILITY;
        }
        return LinkStatus.of(usbConnected, wifiConnected);
    }

    static int showAutostart(boolean hyperOsScreenExists) {
        return hyperOsScreenExists ? 1 : 0;
    }

    static int showNotifications(int sdkInt) {
        return sdkInt >= 33 ? 1 : 0;
    }

    static int accessibilityDone(boolean serviceRunning) {
        return serviceRunning ? 1 : 0;
    }

    static int batteryDone(boolean ignoringOptimizations) {
        return ignoringOptimizations ? 1 : 0;
    }

    static int notificationsDone(boolean enabled) {
        return enabled ? 1 : 0;
    }
}
