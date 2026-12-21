package app.crosspad.tablet;

/**
 * Wire format sent to the Mac over the abstract socket and the USB accessory.
 *
 * <p>On connect: the greeting, {@code PNT1} plus one availability frame, in a single write.
 * Then one 3-byte frame per hover event: type (u8) and the pointer height as a fraction of
 * the screen (u16, big-endian, 0..65535). Type 4 reports whether the tablet accepts the
 * cursor. Types 5 and 6 answer a pairing challenge. The Mac sends commands the other
 * way: most are one byte; KEY and CHALLENGE carry 32 more bytes.
 */
final class EdgeEvents {
    static final byte[] MAGIC = {'P', 'N', 'T', '1'};

    static final byte ENTER = 1;
    static final byte MOVE = 2;
    static final byte EXIT = 3;
    /**
     * 0 = switched off in Quick Settings; 1 = accepts the cursor;
     * 2 = switched on, but the accessibility service is not running.
     */
    static final byte AVAILABILITY = 4;
    /** HMAC-SHA256 proof of the shared key: type 5 followed by 32 bytes. */
    static final byte PROOF = 5;
    /** The tablet has no pairing key. A normal 3-byte frame with value 0. */
    static final byte NO_KEY = 6;

    /** Hello asks for the greeting again. Most commands are one byte. */
    static final int COMMAND_HELLO = 0x01;
    /** The Mac is about to stop reading this USB link; the accessory itself stays open. */
    static final int COMMAND_GOODBYE = 0x02;
    /** A three-finger swipe asks for the next or previous app. */
    static final int COMMAND_SWITCH_NEXT_APP = 0x21;
    static final int COMMAND_SWITCH_PREVIOUS_APP = 0x22;
    /** A three-finger swipe up shows or hides all apps, like Mission Control. */
    static final int COMMAND_TOGGLE_RECENTS = 0x23;
    /** A three-finger swipe down goes to the home screen. */
    static final int COMMAND_HOME = 0x24;
    /** Puts the return strip on the physical left or right edge, matching where the Mac sits. */
    static final int COMMAND_STRIP_LEFT = 0x31;
    static final int COMMAND_STRIP_RIGHT = 0x32;
    /** 32-byte pairing key. Accepted only on the USB accessory link. */
    static final int COMMAND_KEY = 0x40;
    /** 32-byte nonce; the tablet answers with PROOF or NO_KEY. */
    static final int COMMAND_CHALLENGE = 0x41;

    private static final int FRACTION_MAX = 0xFFFF;

    private EdgeEvents() {
    }

    static byte[] encode(byte type, float yFraction) {
        float clamped = Math.max(0f, Math.min(1f, yFraction));
        int y = Math.round(clamped * FRACTION_MAX);
        return new byte[] {type, (byte) (y >>> 8), (byte) y};
    }

    static byte[] encodeAvailability(boolean available) {
        return encodeAvailability(available ? AvailabilityValue.ACCEPTS : AvailabilityValue.OFF);
    }

    static byte[] encodeAvailability(int value) {
        return new byte[] {AVAILABILITY, (byte) (value >>> 8), (byte) value};
    }

    /** Magic and availability travel together so the Mac never sees a greeting without the switch. */
    static byte[] greeting(boolean available) {
        return greeting(available ? AvailabilityValue.ACCEPTS : AvailabilityValue.OFF);
    }

    static byte[] greeting(int value) {
        byte[] availability = encodeAvailability(value);
        byte[] greeting = new byte[MAGIC.length + availability.length];
        System.arraycopy(MAGIC, 0, greeting, 0, MAGIC.length);
        System.arraycopy(availability, 0, greeting, MAGIC.length, availability.length);
        return greeting;
    }
}
