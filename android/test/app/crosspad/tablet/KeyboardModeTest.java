package app.crosspad.tablet;

/** The on-screen keyboard mode found before hiding is restored, and a failed set is retried. */
public final class KeyboardModeTest {
    private static int failures;

    public static void main(String[] args) {
        restoresIgnoreHardKeyboard();
        neverRemembersHidden();
        failedSetDoesNotMarkHidden();
        retriesAFailedRestore();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All KeyboardMode tests passed");
    }

    private static void restoresIgnoreHardKeyboard() {
        Fake control = new Fake(KeyboardMode.IGNORE_HARD_KEYBOARD);
        KeyboardMode mode = new KeyboardMode(control);
        mode.hide();
        check("hid", control.mode, KeyboardMode.HIDDEN);
        mode.restore();
        check("restored ignore", control.mode, KeyboardMode.IGNORE_HARD_KEYBOARD);
    }

    private static void neverRemembersHidden() {
        Fake control = new Fake(KeyboardMode.HIDDEN);
        KeyboardMode mode = new KeyboardMode(control);
        mode.hide();
        mode.restore();
        check("hidden becomes auto", control.mode, KeyboardMode.AUTO);
    }

    private static void failedSetDoesNotMarkHidden() {
        Fake control = new Fake(KeyboardMode.AUTO);
        control.failNext = 3;
        KeyboardMode mode = new KeyboardMode(control);
        mode.hide();
        check("still auto after failed hide", control.mode, KeyboardMode.AUTO);
        check("not marked hidden", mode.hidden() ? 1 : 0, 0);
    }

    private static void retriesAFailedRestore() {
        Fake control = new Fake(KeyboardMode.IGNORE_HARD_KEYBOARD);
        KeyboardMode mode = new KeyboardMode(control);
        mode.hide();
        control.failNext = 2;
        mode.restore();
        check("restore retried", control.mode, KeyboardMode.IGNORE_HARD_KEYBOARD);
        check("marked restored", mode.hidden() ? 1 : 0, 0);
    }

    private static void check(String name, long actual, long expected) {
        if (actual != expected) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void fail(String message) {
        failures++;
        System.out.println("FAIL " + message);
    }

    private static final class Fake implements KeyboardMode.Control {
        int mode;
        int failNext;

        Fake(int mode) {
            this.mode = mode;
        }

        @Override
        public int getShowMode() {
            return mode;
        }

        @Override
        public boolean setShowMode(int mode) {
            if (failNext > 0) {
                failNext--;
                return false;
            }
            this.mode = mode;
            return true;
        }
    }
}
