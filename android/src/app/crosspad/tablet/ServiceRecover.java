package app.crosspad.tablet;

/**
 * After a kill, HyperOS leaves our component in the enabled list, marked crashed.
 * A person who turns the service off in settings removes it; that choice is kept, unless
 * the component is missing because our own restore died between removing and adding it.
 */
final class ServiceRecover {
    private ServiceRecover() {
    }

    static boolean shouldRestore(boolean switchedOn, boolean serviceRunning,
            boolean canWriteSecureSettings, boolean listedInEnabledServices,
            boolean restoreInterrupted) {
        return switchedOn
                && !serviceRunning
                && canWriteSecureSettings
                && (listedInEnabledServices || restoreInterrupted);
    }
}
