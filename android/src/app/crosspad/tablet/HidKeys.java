package app.crosspad.tablet;

/**
 * HID usage to Android key code. The numbers match {@code KeyEvent} so this class runs on the JVM.
 */
final class HidKeys {
    static final int ENTER = 66;
    static final int COMMA = 55;
    static final int PERIOD = 56;
    static final int GRAVE = 68;
    static final int MINUS = 69;
    static final int EQUALS = 70;
    static final int LEFT_BRACKET = 71;
    static final int RIGHT_BRACKET = 72;
    static final int BACKSLASH = 73;
    static final int SEMICOLON = 74;
    static final int APOSTROPHE = 75;
    static final int SLASH = 76;

    private HidKeys() {
    }

    static int keyCode(int usage) {
        switch (usage) {
            case 0x28:
            case 0x58:
                return ENTER;
            case 0x29:
                return 111;
            case 0x2A:
                return 67;
            case 0x2B:
                return 61;
            case 0x2C:
                return 62;
            case 0x2D:
                return MINUS;
            case 0x2E:
                return EQUALS;
            case 0x2F:
                return LEFT_BRACKET;
            case 0x30:
                return RIGHT_BRACKET;
            case 0x31:
            case 0x32:
                return BACKSLASH;
            case 0x33:
                return SEMICOLON;
            case 0x34:
                return APOSTROPHE;
            case 0x35:
                return GRAVE;
            case 0x36:
                return COMMA;
            case 0x37:
                return PERIOD;
            case 0x38:
                return SLASH;
            case 0x4A:
                return 122;
            case 0x4B:
                return 92;
            case 0x4C:
                return 112;
            case 0x4D:
                return 123;
            case 0x4E:
                return 93;
            case 0x4F:
                return 22;
            case 0x50:
                return 21;
            case 0x51:
                return 20;
            case 0x52:
                return 19;
            default:
                if (usage >= 0x3A && usage <= 0x45) {
                    return 131 + (usage - 0x3A);
                }
                if (usage >= 0x04 && usage <= 0x1D) {
                    return 29 + (usage - 0x04);
                }
                if (usage >= 0x1E && usage <= 0x27) {
                    return usage == 0x27 ? 7 : 8 + (usage - 0x1E);
                }
                return 0;
        }
    }
}
