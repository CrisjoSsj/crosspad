package app.crosspad.tablet;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * Difference between two boot-keyboard reports, as actions. Android key codes stay in the
 * executor so this class runs on the JVM.
 */
final class KeyboardTranslator {
    static final int LEFT_CTRL = 1 << 0;
    static final int LEFT_SHIFT = 1 << 1;
    static final int LEFT_ALT = 1 << 2;
    static final int LEFT_META = 1 << 3;
    static final int RIGHT_CTRL = 1 << 4;
    static final int RIGHT_SHIFT = 1 << 5;
    static final int RIGHT_ALT = 1 << 6;
    static final int RIGHT_META = 1 << 7;

    enum Kind {
        KEY_DOWN, KEY_UP, BACK, COPY, CUT, PASTE, SELECT_ALL,
        HOME, RECENTS, LOCK, SCREENSHOT, NOTIFICATIONS, QUICK_SETTINGS,
        ENTER, ARROW, IGNORE
    }

    static final class Action {
        final Kind kind;
        final int usage;
        final int modifiers;

        Action(Kind kind, int usage, int modifiers) {
            this.kind = kind;
            this.usage = usage;
            this.modifiers = modifiers;
        }
    }

    private byte[] previous = new byte[8];
    /** What each held usage did on press, so release undoes that and not the modifiers now. */
    private final Kind[] pressed = new Kind[256];

    List<Action> feed(byte[] report) {
        List<Action> actions = new ArrayList<>();
        int mods = report[0] & 0xFF;
        boolean[] now = keys(report);
        boolean[] was = keys(previous);
        for (int usage = 0; usage < now.length; usage++) {
            if (now[usage] && !was[usage]) {
                Action action = press(usage, mods);
                pressed[usage] = action.kind;
                actions.add(action);
            } else if (!now[usage] && was[usage]) {
                actions.add(release(usage, mods));
            }
        }
        previous = Arrays.copyOf(report, 8);
        return actions;
    }

    List<Action> releaseAll() {
        return feed(new byte[8]);
    }

    private Action press(int usage, int mods) {
        if (meta(mods)) {
            Kind shortcut = metaShortcut(usage, mods);
            if (shortcut != null) {
                return new Action(shortcut, usage, mods);
            }
        }
        if (ctrl(mods) && !meta(mods) && !alt(mods)) {
            if (usage == 0x06) {
                return new Action(Kind.COPY, usage, mods);
            }
            if (usage == 0x1B) {
                return new Action(Kind.CUT, usage, mods);
            }
            if (usage == 0x19) {
                return new Action(Kind.PASTE, usage, mods);
            }
            if (usage == 0x04) {
                return new Action(Kind.SELECT_ALL, usage, mods);
            }
        }
        if (usage == 0x29) {
            return new Action(Kind.BACK, usage, mods);
        }
        if (usage == 0x28 || usage == 0x58) {
            return new Action(Kind.ENTER, usage, mods);
        }
        if (usage == 0x4F || usage == 0x50 || usage == 0x51 || usage == 0x52) {
            return new Action(Kind.ARROW, usage, mods);
        }
        return new Action(Kind.KEY_DOWN, usage, mods);
    }

    private Action release(int usage, int mods) {
        Kind did = pressed[usage];
        pressed[usage] = null;
        if (did == Kind.KEY_DOWN || did == Kind.ENTER || did == Kind.ARROW) {
            return new Action(Kind.KEY_UP, usage, mods);
        }
        if (did == null) {
            return new Action(Kind.KEY_UP, usage, mods);
        }
        return new Action(Kind.IGNORE, usage, mods);
    }

    /** Same mapping as {@code HIDKeyboard.hyperOSShortcut}; keys with no equivalent are ignored. */
    private static Kind metaShortcut(int usage, int mods) {
        boolean shift = shift(mods);
        switch (usage) {
            case 0x2B:
                return Kind.RECENTS;
            case 0x07:
                return Kind.HOME;
            case 0x0F:
                return Kind.LOCK;
            case 0x04:
                return shift ? Kind.IGNORE : Kind.SCREENSHOT;
            case 0x11:
                return Kind.NOTIFICATIONS;
            case 0x10:
                return Kind.QUICK_SETTINGS;
            case 0x1A:
                return Kind.IGNORE;
            default:
                return null;
        }
    }

    private static boolean[] keys(byte[] report) {
        boolean[] held = new boolean[256];
        for (int i = 2; i < 8; i++) {
            int usage = report[i] & 0xFF;
            if (usage != 0) {
                held[usage] = true;
            }
        }
        return held;
    }

    static boolean ctrl(int mods) {
        return (mods & (LEFT_CTRL | RIGHT_CTRL)) != 0;
    }

    static boolean shift(int mods) {
        return (mods & (LEFT_SHIFT | RIGHT_SHIFT)) != 0;
    }

    static boolean alt(int mods) {
        return (mods & (LEFT_ALT | RIGHT_ALT)) != 0;
    }

    static boolean meta(int mods) {
        return (mods & (LEFT_META | RIGHT_META)) != 0;
    }
}
