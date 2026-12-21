package app.crosspad.tablet;

/**
 * After a kill, HyperOS leaves our component in the enabled list, marked crashed.
 * A person who turns the service off in settings removes it; that choice is kept.
 */
final class ServiceRecover {
    private ServiceRecover() {
    }

    static int shouldRestore(boolean switchedOn, boolean serviceRunning,
            boolean canWriteSecureSettings, boolean listedInEnabledServices,
            boolean alreadyAttempted) {
        if (switchedOn
                && !serviceRunning
                && canWriteSecureSettings
                && listedInEnabledServices
                && !alreadyAttempted) {
            return 1;
        }
        return 0;
    }
}
