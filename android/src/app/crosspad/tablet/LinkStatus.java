package app.crosspad.tablet;

/** Which Mac link the foreground notification should describe. USB wins when both are up. */
final class LinkStatus {
    static final int WAITING = 0;
    static final int CABLE = 1;
    static final int WIFI = 2;

    private LinkStatus() {
    }

    static int of(boolean usbConnected, boolean wifiConnected) {
        if (usbConnected) {
            return CABLE;
        }
        if (wifiConnected) {
            return WIFI;
        }
        return WAITING;
    }
}
