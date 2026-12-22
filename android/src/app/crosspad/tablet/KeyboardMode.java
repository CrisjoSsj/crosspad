package app.crosspad.tablet;

/**
 * Hides the on-screen keyboard while the Mac has the cursor, then restores the mode that
 * was set before. HIDDEN is never remembered, and a failed setShowMode is retried.
 */
final class KeyboardMode {
    static final int AUTO = 0;
    static final int HIDDEN = 1;
    static final int IGNORE_HARD_KEYBOARD = 2;
    private static final int ATTEMPTS = 3;

    interface Control {
        int getShowMode();

        boolean setShowMode(int mode);
    }

    private final Control control;
    private Integer saved;
    private boolean hidden;

    KeyboardMode(Control control) {
        this.control = control;
    }

    void hide() {
        if (hidden) {
            return;
        }
        int current = control.getShowMode();
        if (current != HIDDEN) {
            saved = current;
        } else if (saved == null) {
            saved = AUTO;
        }
        if (set(HIDDEN)) {
            hidden = true;
        }
    }

    void restore() {
        if (!hidden) {
            return;
        }
        int mode = saved == null || saved == HIDDEN ? AUTO : saved;
        if (set(mode)) {
            hidden = false;
            saved = null;
        }
    }

    boolean hidden() {
        return hidden;
    }

    private boolean set(int mode) {
        for (int i = 0; i < ATTEMPTS; i++) {
            if (control.setShowMode(mode)) {
                return true;
            }
        }
        return false;
    }
}
