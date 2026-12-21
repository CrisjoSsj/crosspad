package app.crosspad.tablet;

/**
 * Wire format sent to the Mac over the abstract socket and the USB accessory.
 *
 * <p>On connect: the greeting, {@code PNT1} plus one availability frame, in a single write.
 * Then one 3-byte frame per hover event: type (u8) and the pointer height as a fraction of
 * the screen (u16, big-endian, 0..65535). Type 4 reports whether the tablet accepts the
 * cursor. The Mac sends one-byte commands the other way.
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

    /** Commands from the Mac (one byte each). Hello asks for the greeting again. */
    static final int COMMAND_HELLO = 0x01;
    /** The Mac is about to stop reading this USB link; the accessory itself stays open. */
    static final int COMMAND_GOODBYE = 0x02;
    /** A three-finger swipe asks for the next or previous app. */
    static final int COMMAND_SWITCH_NEXT_APP = 0x21;
    static final int COMMAND_SWITCH_PREVIOUS_APP = 0x22;
    /** A three-finger vertical swipe shows or hides all apps, like Mission Control. */
    static final int COMMAND_TOGGLE_RECENTS = 0x23;
    /** Puts the return strip on the physical left or right edge, matching where the Mac sits. */
    static final int COMMAND_STRIP_LEFT = 0x31;
    static final int COMMAND_STRIP_RIGHT = 0x32;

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
