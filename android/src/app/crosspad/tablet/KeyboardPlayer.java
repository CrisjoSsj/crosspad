package app.crosspad.tablet;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.InputMethod;
import android.os.Build;
import android.os.Handler;
import android.os.SystemClock;
import android.text.InputType;
import android.view.KeyEvent;
import android.view.ViewConfiguration;
import android.view.inputmethod.EditorInfo;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Applies keyboard actions on API 33+. Below that the pointer still works and this class
 * does nothing. Typed text is committed and not kept.
 */
final class KeyboardPlayer {
    private final AccessibilityService service;
    private final Handler main;
    private final KeyboardTranslator translator = new KeyboardTranslator();
    private final Map<Integer, Runnable> repeats = new HashMap<>();
    private boolean enterAsKey;

    KeyboardPlayer(AccessibilityService service, Handler main) {
        this.service = service;
        this.main = main;
    }

    boolean available() {
        return Build.VERSION.SDK_INT >= 33;
    }

    void commit(String text) {
        if (!available() || text == null || text.isEmpty()) {
            return;
        }
        InputMethod.AccessibilityInputConnection connection = connection();
        if (connection != null) {
            connection.commitText(text, 1, null);
        }
    }

    void report(byte[] report) {
        if (!available()) {
            return;
        }
        play(translator.feed(report));
    }

    void releaseAll() {
        if (!available()) {
            translator.releaseAll();
            return;
        }
        play(translator.releaseAll());
        stopRepeats();
    }

    private void play(List<KeyboardTranslator.Action> actions) {
        for (KeyboardTranslator.Action action : actions) {
            switch (action.kind) {
                case KEY_DOWN:
                    key(action.usage, action.modifiers, true);
                    startRepeat(action.usage, action.modifiers);
                    break;
                case KEY_UP:
                    stopRepeat(action.usage);
                    if (action.usage == 0x28 && !enterAsKey) {
                        break;
                    }
                    key(action.usage, action.modifiers, false);
                    break;
                case BACK:
                    service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK);
                    break;
                case COPY:
                    menu(android.R.id.copy);
                    break;
                case CUT:
                    menu(android.R.id.cut);
                    break;
                case PASTE:
                    menu(android.R.id.paste);
                    break;
                case SELECT_ALL:
                    menu(android.R.id.selectAll);
                    break;
                case HOME:
                    service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_HOME);
                    break;
                case RECENTS:
                    service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_RECENTS);
                    break;
                case LOCK:
                    service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_LOCK_SCREEN);
                    break;
                case SCREENSHOT:
                    service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_TAKE_SCREENSHOT);
                    break;
                case NOTIFICATIONS:
                    service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS);
                    break;
                case QUICK_SETTINGS:
                    service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_QUICK_SETTINGS);
                    break;
                case ENTER:
                    enter();
                    break;
                case ARROW:
                    arrow(action.usage, action.modifiers);
                    break;
                case IGNORE:
                    break;
                default:
                    break;
            }
        }
    }

    private void enter() {
        InputMethod method = service.getInputMethod();
        EditorInfo info = method == null ? null : method.getCurrentInputEditorInfo();
        boolean started = method != null && method.getCurrentInputStarted();
        if (started && info != null && singleLine(info) && hasEditorAction(info)) {
            InputMethod.AccessibilityInputConnection connection = method.getCurrentInputConnection();
            if (connection != null) {
                enterAsKey = false;
                connection.performEditorAction(info.imeOptions & EditorInfo.IME_MASK_ACTION);
                return;
            }
        }
        enterAsKey = true;
        key(0x28, 0, true);
        startRepeat(0x28, 0);
    }

    private void arrow(int usage, int modifiers) {
        InputMethod method = service.getInputMethod();
        boolean field = method != null && method.getCurrentInputStarted();
        if (field) {
            key(usage, modifiers, true);
            startRepeat(usage, modifiers);
            return;
        }
        int global = dpad(usage);
        if (global != 0) {
            service.performGlobalAction(global);
        }
    }

    private void menu(int id) {
        InputMethod.AccessibilityInputConnection connection = connection();
        if (connection != null) {
            connection.performContextMenuAction(id);
        }
    }

    private void key(int usage, int modifiers, boolean down) {
        int code = keyCode(usage);
        if (code == 0) {
            return;
        }
        InputMethod.AccessibilityInputConnection connection = connection();
        long now = SystemClock.uptimeMillis();
        KeyEvent event = new KeyEvent(now, now, down ? KeyEvent.ACTION_DOWN : KeyEvent.ACTION_UP,
                code, 0, meta(modifiers), -1, 0, KeyEvent.FLAG_SOFT_KEYBOARD);
        if (connection != null) {
            connection.sendKeyEvent(event);
        }
    }

    private void startRepeat(int usage, int modifiers) {
        stopRepeat(usage);
        Runnable repeat = new Runnable() {
            @Override
            public void run() {
                key(usage, modifiers, true);
                main.postDelayed(this, ViewConfiguration.getKeyRepeatDelay());
            }
        };
        repeats.put(usage, repeat);
        main.postDelayed(repeat, ViewConfiguration.getKeyRepeatTimeout());
    }

    private void stopRepeat(int usage) {
        Runnable repeat = repeats.remove(usage);
        if (repeat != null) {
            main.removeCallbacks(repeat);
        }
    }

    private void stopRepeats() {
        for (Runnable repeat : repeats.values()) {
            main.removeCallbacks(repeat);
        }
        repeats.clear();
    }

    private InputMethod.AccessibilityInputConnection connection() {
        InputMethod method = service.getInputMethod();
        if (method == null || !method.getCurrentInputStarted()) {
            return null;
        }
        return method.getCurrentInputConnection();
    }

    private static boolean singleLine(EditorInfo info) {
        int type = info.inputType;
        if ((type & InputType.TYPE_MASK_CLASS) != InputType.TYPE_CLASS_TEXT) {
            return (type & InputType.TYPE_MASK_CLASS) != InputType.TYPE_NULL;
        }
        return (type & InputType.TYPE_TEXT_FLAG_MULTI_LINE) == 0;
    }

    private static boolean hasEditorAction(EditorInfo info) {
        if ((info.imeOptions & EditorInfo.IME_FLAG_NO_ENTER_ACTION) != 0) {
            return false;
        }
        int action = info.imeOptions & EditorInfo.IME_MASK_ACTION;
        return action != EditorInfo.IME_ACTION_NONE && action != EditorInfo.IME_ACTION_UNSPECIFIED;
    }

    private static int dpad(int usage) {
        switch (usage) {
            case 0x52:
                return AccessibilityService.GLOBAL_ACTION_DPAD_UP;
            case 0x51:
                return AccessibilityService.GLOBAL_ACTION_DPAD_DOWN;
            case 0x50:
                return AccessibilityService.GLOBAL_ACTION_DPAD_LEFT;
            case 0x4F:
                return AccessibilityService.GLOBAL_ACTION_DPAD_RIGHT;
            default:
                return 0;
        }
    }

    static int keyCode(int usage) {
        switch (usage) {
            case 0x28:
                return KeyEvent.KEYCODE_ENTER;
            case 0x29:
                return KeyEvent.KEYCODE_ESCAPE;
            case 0x2A:
                return KeyEvent.KEYCODE_DEL;
            case 0x2B:
                return KeyEvent.KEYCODE_TAB;
            case 0x2C:
                return KeyEvent.KEYCODE_SPACE;
            case 0x4A:
                return KeyEvent.KEYCODE_MOVE_HOME;
            case 0x4B:
                return KeyEvent.KEYCODE_PAGE_UP;
            case 0x4C:
                return KeyEvent.KEYCODE_FORWARD_DEL;
            case 0x4D:
                return KeyEvent.KEYCODE_MOVE_END;
            case 0x4E:
                return KeyEvent.KEYCODE_PAGE_DOWN;
            case 0x4F:
                return KeyEvent.KEYCODE_DPAD_RIGHT;
            case 0x50:
                return KeyEvent.KEYCODE_DPAD_LEFT;
            case 0x51:
                return KeyEvent.KEYCODE_DPAD_DOWN;
            case 0x52:
                return KeyEvent.KEYCODE_DPAD_UP;
            default:
                if (usage >= 0x3A && usage <= 0x45) {
                    return KeyEvent.KEYCODE_F1 + (usage - 0x3A);
                }
                if (usage >= 0x04 && usage <= 0x1D) {
                    return KeyEvent.KEYCODE_A + (usage - 0x04);
                }
                if (usage >= 0x1E && usage <= 0x27) {
                    return usage == 0x27 ? KeyEvent.KEYCODE_0 : KeyEvent.KEYCODE_1 + (usage - 0x1E);
                }
                return 0;
        }
    }

    private static int meta(int modifiers) {
        int meta = 0;
        if (KeyboardTranslator.shift(modifiers)) {
            meta |= KeyEvent.META_SHIFT_ON;
        }
        if (KeyboardTranslator.ctrl(modifiers)) {
            meta |= KeyEvent.META_CTRL_ON;
        }
        if (KeyboardTranslator.alt(modifiers)) {
            meta |= KeyEvent.META_ALT_ON;
        }
        if (KeyboardTranslator.meta(modifiers)) {
            meta |= KeyEvent.META_META_ON;
        }
        return meta;
    }
}
