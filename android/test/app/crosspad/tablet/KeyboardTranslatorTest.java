package app.crosspad.tablet;

import java.util.List;

/** Plain-Java tests for boot-keyboard report differences. */
public final class KeyboardTranslatorTest {
    private static int failures;

    public static void main(String[] args) {
        backspacePressAndRelease();
        ctrlCCopies();
        otherCtrlShortcutsStayKeys();
        metaHomeAndIgnoredClose();
        escapeGoesBack();
        enterAndArrowsAreNamed();
        keypadEnterIsAnEnter();
        punctuationKeysStayKeys();
        ctrlAltCReleasesTheRepeatingKey();
        ctrlPressedAfterCStillReleasesTheKey();
        modifiersReleasedBeforeTheKeyUndoThePress();
        emptyReportReleasesHeldKeys();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All KeyboardTranslator tests passed");
    }

    private static void backspacePressAndRelease() {
        KeyboardTranslator keys = new KeyboardTranslator();
        List<KeyboardTranslator.Action> down = keys.feed(report(0, 0x2A));
        check("backspace down", down.get(0).kind == KeyboardTranslator.Kind.KEY_DOWN ? 1 : 0, 1);
        check("backspace usage", down.get(0).usage, 0x2A);
        List<KeyboardTranslator.Action> up = keys.feed(report(0, 0));
        check("backspace up", up.get(0).kind == KeyboardTranslator.Kind.KEY_UP ? 1 : 0, 1);
    }

    private static void ctrlCCopies() {
        KeyboardTranslator keys = new KeyboardTranslator();
        List<KeyboardTranslator.Action> actions = keys.feed(report(KeyboardTranslator.LEFT_CTRL, 0x06));
        check("copy", actions.get(0).kind == KeyboardTranslator.Kind.COPY ? 1 : 0, 1);
    }

    private static void otherCtrlShortcutsStayKeys() {
        KeyboardTranslator keys = new KeyboardTranslator();
        List<KeyboardTranslator.Action> actions = keys.feed(report(KeyboardTranslator.LEFT_CTRL, 0x1D));
        check("ctrl+z is a key", actions.get(0).kind == KeyboardTranslator.Kind.KEY_DOWN ? 1 : 0, 1);
    }

    private static void metaHomeAndIgnoredClose() {
        KeyboardTranslator keys = new KeyboardTranslator();
        List<KeyboardTranslator.Action> home = keys.feed(report(KeyboardTranslator.LEFT_META, 0x07));
        check("meta home", home.get(0).kind == KeyboardTranslator.Kind.HOME ? 1 : 0, 1);
        keys.feed(report(0, 0));
        List<KeyboardTranslator.Action> close = keys.feed(report(KeyboardTranslator.LEFT_META, 0x1A));
        check("meta close ignored", close.get(0).kind == KeyboardTranslator.Kind.IGNORE ? 1 : 0, 1);
        keys.feed(report(0, 0));
        List<KeyboardTranslator.Action> recents = keys.feed(report(KeyboardTranslator.LEFT_META, 0x2B));
        check("meta tab recents", recents.get(0).kind == KeyboardTranslator.Kind.RECENTS ? 1 : 0, 1);
        keys.feed(report(0, 0));
        List<KeyboardTranslator.Action> lock = keys.feed(report(KeyboardTranslator.LEFT_META, 0x0F));
        check("meta lock", lock.get(0).kind == KeyboardTranslator.Kind.LOCK ? 1 : 0, 1);
        keys.feed(report(0, 0));
        List<KeyboardTranslator.Action> shot = keys.feed(report(KeyboardTranslator.LEFT_META, 0x04));
        check("meta screenshot", shot.get(0).kind == KeyboardTranslator.Kind.SCREENSHOT ? 1 : 0, 1);
        keys.feed(report(0, 0));
        List<KeyboardTranslator.Action> notes = keys.feed(report(KeyboardTranslator.LEFT_META, 0x11));
        check("meta notifications", notes.get(0).kind == KeyboardTranslator.Kind.NOTIFICATIONS ? 1 : 0, 1);
        keys.feed(report(0, 0));
        List<KeyboardTranslator.Action> shade = keys.feed(report(KeyboardTranslator.LEFT_META, 0x10));
        check("meta quick settings", shade.get(0).kind == KeyboardTranslator.Kind.QUICK_SETTINGS ? 1 : 0, 1);
    }

    private static void escapeGoesBack() {
        KeyboardTranslator keys = new KeyboardTranslator();
        check("escape", keys.feed(report(0, 0x29)).get(0).kind == KeyboardTranslator.Kind.BACK ? 1 : 0, 1);
    }

    private static void enterAndArrowsAreNamed() {
        KeyboardTranslator keys = new KeyboardTranslator();
        check("enter", keys.feed(report(0, 0x28)).get(0).kind == KeyboardTranslator.Kind.ENTER ? 1 : 0, 1);
        keys.feed(report(0, 0));
        check("up arrow", keys.feed(report(0, 0x52)).get(0).kind == KeyboardTranslator.Kind.ARROW ? 1 : 0, 1);
    }

    private static void keypadEnterIsAnEnter() {
        KeyboardTranslator keys = new KeyboardTranslator();
        check("keypad enter", keys.feed(report(0, 0x58)).get(0).kind == KeyboardTranslator.Kind.ENTER ? 1 : 0, 1);
        List<KeyboardTranslator.Action> up = keys.feed(report(0, 0));
        check("keypad enter up", up.get(0).kind == KeyboardTranslator.Kind.KEY_UP ? 1 : 0, 1);
        check("keypad enter usage", up.get(0).usage, 0x58);
    }

    private static void punctuationKeysStayKeys() {
        KeyboardTranslator keys = new KeyboardTranslator();
        List<KeyboardTranslator.Action> equals = keys.feed(report(KeyboardTranslator.LEFT_CTRL, 0x2E));
        check("ctrl equals is a key", equals.get(0).kind == KeyboardTranslator.Kind.KEY_DOWN ? 1 : 0, 1);
        keys.feed(report(0, 0));
        List<KeyboardTranslator.Action> minus = keys.feed(report(KeyboardTranslator.LEFT_CTRL, 0x2D));
        check("ctrl minus is a key", minus.get(0).kind == KeyboardTranslator.Kind.KEY_DOWN ? 1 : 0, 1);
    }

    /** Decision table: Ctrl+Alt+C is a repeating key, so its release must be KEY_UP. */
    private static void ctrlAltCReleasesTheRepeatingKey() {
        KeyboardTranslator keys = new KeyboardTranslator();
        int mods = KeyboardTranslator.LEFT_CTRL | KeyboardTranslator.LEFT_ALT;
        List<KeyboardTranslator.Action> down = keys.feed(report(mods, 0x06));
        check("ctrl alt c down", down.get(0).kind == KeyboardTranslator.Kind.KEY_DOWN ? 1 : 0, 1);
        List<KeyboardTranslator.Action> up = keys.feed(report(mods, 0));
        check("ctrl alt c up", up.get(0).kind == KeyboardTranslator.Kind.KEY_UP ? 1 : 0, 1);
    }

    /** C was pressed with no Ctrl, so the later Ctrl must not turn the release into IGNORE. */
    private static void ctrlPressedAfterCStillReleasesTheKey() {
        KeyboardTranslator keys = new KeyboardTranslator();
        List<KeyboardTranslator.Action> down = keys.feed(report(0, 0x06));
        check("c down", down.get(0).kind == KeyboardTranslator.Kind.KEY_DOWN ? 1 : 0, 1);
        keys.feed(report(KeyboardTranslator.LEFT_CTRL, 0x06));
        List<KeyboardTranslator.Action> up = keys.feed(report(KeyboardTranslator.LEFT_CTRL, 0));
        check("c up after ctrl", up.get(0).kind == KeyboardTranslator.Kind.KEY_UP ? 1 : 0, 1);
    }

    private static void modifiersReleasedBeforeTheKeyUndoThePress() {
        KeyboardTranslator keys = new KeyboardTranslator();
        List<KeyboardTranslator.Action> copy = keys.feed(report(KeyboardTranslator.LEFT_CTRL, 0x06));
        check("copy press", copy.get(0).kind == KeyboardTranslator.Kind.COPY ? 1 : 0, 1);
        keys.feed(report(0, 0x06));
        List<KeyboardTranslator.Action> up = keys.feed(report(0, 0));
        check("copy release stays ignore", up.get(0).kind == KeyboardTranslator.Kind.IGNORE ? 1 : 0, 1);
    }

    private static void emptyReportReleasesHeldKeys() {
        KeyboardTranslator keys = new KeyboardTranslator();
        keys.feed(report(0, 0x2B));
        List<KeyboardTranslator.Action> released = keys.releaseAll();
        check("tab released", released.get(0).kind == KeyboardTranslator.Kind.KEY_UP ? 1 : 0, 1);
        check("tab usage", released.get(0).usage, 0x2B);
    }

    private static byte[] report(int modifiers, int usage) {
        return new byte[] {(byte) modifiers, 0, (byte) usage, 0, 0, 0, 0, 0};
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
