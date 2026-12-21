package app.crosspad.tablet;

/**
 * A tap does the opposite of what the tile shows. Active or still turning on switches
 * Crosspad off; inactive for any other reason switches it on and brings the service up.
 */
final class TileTap {
    static final int TURN_OFF = 0;
    static final int TURN_ON = 1;

    private TileTap() {
    }

    static int onTap(boolean switchedOn, boolean serviceRunning, boolean turningOn) {
        if (turningOn || (switchedOn && serviceRunning)) {
            return TURN_OFF;
        }
        return TURN_ON;
    }
}
