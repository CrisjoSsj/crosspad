package app.crosspad.tablet;

import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * Streaming decoder for the Mac's input frames (big-endian):
 * <ul>
 *   <li>Mouse: type 1, send time in microseconds (u64), 5-byte HID mouse report.</li>
 *   <li>Config: type 2, jitter buffer in milliseconds (u16).</li>
 *   <li>Heartbeat: type 3, send time in microseconds (u64); keeps the Wi-Fi radio awake.</li>
 * </ul>
 */
final class InputFrames {
    static final int TYPE_MOUSE = 1;
    static final int TYPE_CONFIG = 2;
    static final int TYPE_HEARTBEAT = 3;

    private static final int MOUSE_FRAME_SIZE = 1 + 8 + 5;
    private static final int CONFIG_FRAME_SIZE = 1 + 2;
    private static final int HEARTBEAT_FRAME_SIZE = 1 + 8;

    static final class Frame {
        final int type;
        final long sentMicros;
        final byte[] report;
        final int bufferMillis;

        private Frame(int type, long sentMicros, byte[] report, int bufferMillis) {
            this.type = type;
            this.sentMicros = sentMicros;
            this.report = report;
            this.bufferMillis = bufferMillis;
        }
    }

    private byte[] pending = new byte[0];

    /** Decodes every complete frame; an unknown type throws because the stream is out of sync. */
    List<Frame> feed(byte[] data, int length) throws IOException {
        byte[] buffer = Arrays.copyOf(pending, pending.length + length);
        System.arraycopy(data, 0, buffer, pending.length, length);
        List<Frame> frames = new ArrayList<>();
        int offset = 0;
        while (offset < buffer.length) {
            int type = buffer[offset] & 0xFF;
            int size;
            if (type == TYPE_MOUSE) {
                size = MOUSE_FRAME_SIZE;
            } else if (type == TYPE_CONFIG) {
                size = CONFIG_FRAME_SIZE;
            } else if (type == TYPE_HEARTBEAT) {
                size = HEARTBEAT_FRAME_SIZE;
            } else {
                throw new IOException("Unknown input frame type " + type);
            }
            if (buffer.length - offset < size) {
                break;
            }
            if (type == TYPE_MOUSE || type == TYPE_HEARTBEAT) {
                long sent = 0;
                for (int i = 1; i <= 8; i++) {
                    sent = (sent << 8) | (buffer[offset + i] & 0xFF);
                }
                byte[] report = type == TYPE_MOUSE ? Arrays.copyOfRange(buffer, offset + 9, offset + 14) : null;
                frames.add(new Frame(type, sent, report, 0));
            } else {
                int millis = ((buffer[offset + 1] & 0xFF) << 8) | (buffer[offset + 2] & 0xFF);
                frames.add(new Frame(type, 0, null, millis));
            }
            offset += size;
        }
        pending = Arrays.copyOfRange(buffer, offset, buffer.length);
        return frames;
    }
}
