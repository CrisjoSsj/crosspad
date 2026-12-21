package app.crosspad.tablet;

/**
 * Availability sent to the Mac. The tile switch and the accessibility service are combined
 * here so a greeting cannot say the tablet accepts the cursor when there is no return strip.
 */
final class AvailabilityValue {
    static final int OFF = 0;
    static final int ACCEPTS = 1;
    static final int NO_SERVICE = 2;

    private AvailabilityValue() {
    }

    static int of(boolean switchedOn, boolean serviceRunning) {
        if (!switchedOn) {
            return OFF;
        }
        return serviceRunning ? ACCEPTS : NO_SERVICE;
    }
}
