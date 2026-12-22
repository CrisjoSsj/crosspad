package app.crosspad.tablet;

/** Equivalence: keypad Enter and the punctuation keys map to Android key codes. */
public final class HidKeysTest {
    private static int failures;

    public static void main(String[] args) {
        keypadEnterIsEnter();
        punctuationKeysAreMapped();
        unknownUsageHasNoKeyCode();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All HidKeys tests passed");
    }

    private static void keypadEnterIsEnter() {
        check("keypad enter", HidKeys.keyCode(0x58), HidKeys.ENTER);
        check("enter", HidKeys.keyCode(0x28), HidKeys.ENTER);
    }

    private static void punctuationKeysAreMapped() {
        check("minus", HidKeys.keyCode(0x2D), HidKeys.MINUS);
        check("equals", HidKeys.keyCode(0x2E), HidKeys.EQUALS);
        check("left bracket", HidKeys.keyCode(0x2F), HidKeys.LEFT_BRACKET);
        check("right bracket", HidKeys.keyCode(0x30), HidKeys.RIGHT_BRACKET);
        check("backslash", HidKeys.keyCode(0x31), HidKeys.BACKSLASH);
        check("non-us", HidKeys.keyCode(0x32), HidKeys.BACKSLASH);
        check("semicolon", HidKeys.keyCode(0x33), HidKeys.SEMICOLON);
        check("apostrophe", HidKeys.keyCode(0x34), HidKeys.APOSTROPHE);
        check("grave", HidKeys.keyCode(0x35), HidKeys.GRAVE);
        check("comma", HidKeys.keyCode(0x36), HidKeys.COMMA);
        check("period", HidKeys.keyCode(0x37), HidKeys.PERIOD);
        check("slash", HidKeys.keyCode(0x38), HidKeys.SLASH);
    }

    private static void unknownUsageHasNoKeyCode() {
        check("unknown", HidKeys.keyCode(0x00), 0);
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
}
