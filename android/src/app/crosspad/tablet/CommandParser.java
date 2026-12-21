package app.crosspad.tablet;

import java.util.Arrays;

/**
 * Reassembles Mac commands that may arrive split across reads. KEY and CHALLENGE carry
 * 32-byte payloads; every other command is one byte, including unknown ones.
 */
final class CommandParser {
    static final int PAYLOAD_SIZE = 32;

    interface Listener {
        void onCommand(int command);

        void onKey(byte[] key);

        void onChallenge(byte[] nonce);
    }

    private final Listener listener;
    private int pendingPayloadCommand = -1;
    private final byte[] payload = new byte[PAYLOAD_SIZE];
    private int filled;

    CommandParser(Listener listener) {
        this.listener = listener;
    }

    void feed(byte[] data, int offset, int length) {
        int end = offset + length;
        for (int i = offset; i < end; i++) {
            int value = data[i] & 0xFF;
            if (pendingPayloadCommand < 0) {
                if (value == EdgeEvents.COMMAND_KEY || value == EdgeEvents.COMMAND_CHALLENGE) {
                    pendingPayloadCommand = value;
                    filled = 0;
                } else {
                    listener.onCommand(value);
                }
            } else {
                payload[filled++] = (byte) value;
                if (filled == PAYLOAD_SIZE) {
                    byte[] complete = payload.clone();
                    // It may hold the pairing key; the listener owns the only copy.
                    Arrays.fill(payload, (byte) 0);
                    int command = pendingPayloadCommand;
                    pendingPayloadCommand = -1;
                    filled = 0;
                    if (command == EdgeEvents.COMMAND_KEY) {
                        listener.onKey(complete);
                    } else {
                        listener.onChallenge(complete);
                    }
                }
            }
        }
    }
}
