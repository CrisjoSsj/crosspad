package app.crosspad.tablet;

/**
 * Wire format sent to the Mac over the abstract socket.
 *
 * <p>On connect: the 4-byte magic "PNT1". Then one 3-byte frame per hover event:
 * type (u8) and the pointer height as a fraction of the screen (u16, big-endian, 0..65535).
 * The Mac sends one-byte commands the other way.
 */
final class EdgeEvents {
    static final byte[] MAGIC = {'P', 'N', 'T', '1'};

    static final byte ENTER = 1;
    static final byte MOVE = 2;
    static final byte EXIT = 3;

    /** Commands from the Mac (one byte each). Hello asks for the greeting again. */
    static final int COMMAND_HELLO = 0x01;
    /** A three-finger swipe asks for the next or previous app. */
    static final int COMMAND_SWITCH_NEXT_APP = 0x21;
    static final int COMMAND_SWITCH_PREVIOUS_APP = 0x22;
    /** A three-finger vertical swipe shows or hides all apps, like Mission Control. */
    static final int COMMAND_TOGGLE_RECENTS = 0x23;

    private static final int FRACTION_MAX = 0xFFFF;

    private EdgeEvents() {
    }

    static byte[] encode(byte type, float yFraction) {
        float clamped = Math.max(0f, Math.min(1f, yFraction));
        int y = Math.round(clamped * FRACTION_MAX);
        return new byte[] {type, (byte) (y >>> 8), (byte) y};
    }
}
