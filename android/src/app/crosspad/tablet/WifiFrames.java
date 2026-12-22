package app.crosspad.tablet;

import java.io.IOException;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * Streaming decoder for Mac → tablet frames on Crosspad's Wi-Fi link: type, big-endian
 * u16 length, payload. A wrong length or an unknown type means the stream is out of sync.
 */
final class WifiFrames {
    static final int TYPE_COMMAND = 1;
    static final int TYPE_MOUSE = 2;
    static final int TYPE_KEYBOARD = 3;
    static final int TYPE_TOUCHPAD = 4;
    static final int TYPE_TEXT = 5;
    static final int TYPE_CLIPBOARD = 6;
    static final int TYPE_HEARTBEAT = 7;
    static final int TYPE_CURSOR = 8;
    static final int TYPE_BUFFER = 9;

    static final class Frame {
        final int type;
        final byte[] payload;
        final long sentMicros;
        final int bufferMillis;

        Frame(int type, byte[] payload, long sentMicros, int bufferMillis) {
            this.type = type;
            this.payload = payload;
            this.sentMicros = sentMicros;
            this.bufferMillis = bufferMillis;
        }
    }

    private byte[] pending = new byte[0];

    List<Frame> feed(byte[] data, int offset, int length) throws IOException {
        byte[] buffer = Arrays.copyOf(pending, pending.length + length);
        System.arraycopy(data, offset, buffer, pending.length, length);
        List<Frame> frames = new ArrayList<>();
        int cursor = 0;
        while (buffer.length - cursor >= 3) {
            int type = buffer[cursor] & 0xFF;
            int payloadLength = ((buffer[cursor + 1] & 0xFF) << 8) | (buffer[cursor + 2] & 0xFF);
            if (!known(type)) {
                throw new IOException("Unknown Wi-Fi frame type " + type);
            }
            if (!lengthOk(type, payloadLength)) {
                throw new IOException("Wrong Wi-Fi frame length " + payloadLength + " for type " + type);
            }
            if (buffer.length - cursor < 3 + payloadLength) {
                break;
            }
            byte[] payload = Arrays.copyOfRange(buffer, cursor + 3, cursor + 3 + payloadLength);
            frames.add(decode(type, payload));
            cursor += 3 + payloadLength;
        }
        pending = Arrays.copyOfRange(buffer, cursor, buffer.length);
        return frames;
    }

    static byte[] encode(int type, byte[] payload) {
        byte[] frame = new byte[3 + payload.length];
        frame[0] = (byte) type;
        frame[1] = (byte) (payload.length >>> 8);
        frame[2] = (byte) payload.length;
        System.arraycopy(payload, 0, frame, 3, payload.length);
        return frame;
    }

    static String utf8(byte[] payload) throws IOException {
        CharsetDecoder decoder = StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT);
        try {
            return decoder.decode(java.nio.ByteBuffer.wrap(payload)).toString();
        } catch (CharacterCodingException e) {
            throw new IOException("Wi-Fi text is not UTF-8", e);
        }
    }

    private static boolean known(int type) {
        return type >= TYPE_COMMAND && type <= TYPE_BUFFER;
    }

    private static boolean lengthOk(int type, int length) {
        switch (type) {
            case TYPE_COMMAND:
            case TYPE_CURSOR:
                return length == 1;
            case TYPE_MOUSE:
                return length == 13;
            case TYPE_KEYBOARD:
                return length == 8;
            case TYPE_TOUCHPAD:
                return length == 17;
            case TYPE_HEARTBEAT:
                return length == 8;
            case TYPE_BUFFER:
                return length == 2;
            case TYPE_TEXT:
            case TYPE_CLIPBOARD:
                return length >= 0 && length <= 65535;
            default:
                return false;
        }
    }

    private static Frame decode(int type, byte[] payload) throws IOException {
        if (type == TYPE_COMMAND) {
            int command = payload[0] & 0xFF;
            if (command == EdgeEvents.COMMAND_KEY || command == EdgeEvents.COMMAND_CHALLENGE) {
                throw new IOException("Pairing commands are refused on the Wi-Fi link");
            }
            return new Frame(type, payload, 0, 0);
        }
        if (type == TYPE_MOUSE || type == TYPE_HEARTBEAT) {
            return new Frame(type, payload, u64(payload, 0), 0);
        }
        if (type == TYPE_BUFFER) {
            int millis = ((payload[0] & 0xFF) << 8) | (payload[1] & 0xFF);
            return new Frame(type, payload, 0, millis);
        }
        if (type == TYPE_CURSOR && payload[0] != 0 && payload[0] != 1) {
            throw new IOException("Cursor frame must be 0 or 1");
        }
        if (type == TYPE_TEXT || type == TYPE_CLIPBOARD) {
            utf8(payload);
        }
        return new Frame(type, payload, 0, 0);
    }

    private static long u64(byte[] payload, int offset) {
        long value = 0;
        for (int i = 0; i < 8; i++) {
            value = (value << 8) | (payload[offset + i] & 0xFF);
        }
        return value;
    }
}
