package app.crosspad.tablet;

import java.io.IOException;
import java.util.List;

/** Plain-Java tests for Mac → tablet Wi-Fi frames. */
public final class WifiFramesTest {
    private static int failures;

    public static void main(String[] args) throws IOException {
        decodesAMouseFrame();
        reassemblesAFrameSplitAcrossReads();
        rejectsAWrongLength();
        rejectsAnUnknownType();
        refusesPairingCommands();
        acceptsTextUpToTheLimit();
        rejectsInvalidUtf8();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All WifiFrames tests passed");
    }

    private static void decodesAMouseFrame() throws IOException {
        byte[] payload = new byte[13];
        payload[7] = 7;
        payload[8] = 1;
        payload[10] = (byte) 0xFC;
        byte[] frame = WifiFrames.encode(WifiFrames.TYPE_MOUSE, payload);
        List<WifiFrames.Frame> frames = new WifiFrames().feed(frame, 0, frame.length);
        check("one mouse frame", frames.size(), 1);
        check("mouse type", frames.get(0).type, WifiFrames.TYPE_MOUSE);
        check("sent micros", frames.get(0).sentMicros, 7L);
        check("button", frames.get(0).payload[8], 1);
        check("dy", frames.get(0).payload[10], -4);
    }

    /** Boundary: a header split from its payload still yields one frame. */
    private static void reassemblesAFrameSplitAcrossReads() throws IOException {
        WifiFrames decoder = new WifiFrames();
        byte[] frame = WifiFrames.encode(WifiFrames.TYPE_COMMAND, new byte[] {0x01});
        check("nothing until complete", decoder.feed(frame, 0, 2).size(), 0);
        List<WifiFrames.Frame> frames = decoder.feed(frame, 2, frame.length - 2);
        check("hello after split", frames.size(), 1);
        check("hello command", frames.get(0).payload[0] & 0xFF, 0x01);
    }

    private static void rejectsAWrongLength() {
        byte[] frame = {WifiFrames.TYPE_COMMAND, 0, 2, 1, 2};
        try {
            new WifiFrames().feed(frame, 0, frame.length);
            fail("wrong length accepted");
        } catch (IOException expected) {
            // The link closes: the stream is out of sync.
        }
    }

    private static void rejectsAnUnknownType() {
        byte[] frame = {10, 0, 0};
        try {
            new WifiFrames().feed(frame, 0, frame.length);
            fail("unknown type accepted");
        } catch (IOException expected) {
            // Unknown types close the link.
        }
    }

    private static void refusesPairingCommands() {
        byte[] key = WifiFrames.encode(WifiFrames.TYPE_COMMAND, new byte[] {0x40});
        try {
            new WifiFrames().feed(key, 0, key.length);
            fail("KEY accepted on Wi-Fi");
        } catch (IOException expected) {
            // Pairing stays on the cable.
        }
    }

    /** Boundary: empty text and a 4-byte payload are valid; length is the u16. */
    private static void acceptsTextUpToTheLimit() throws IOException {
        byte[] empty = WifiFrames.encode(WifiFrames.TYPE_TEXT, new byte[0]);
        check("empty text", new WifiFrames().feed(empty, 0, empty.length).size(), 1);
        byte[] hello = WifiFrames.encode(WifiFrames.TYPE_CLIPBOARD, "hola".getBytes());
        check("clipboard", new WifiFrames().feed(hello, 0, hello.length).get(0).type,
                WifiFrames.TYPE_CLIPBOARD);
    }

    private static void rejectsInvalidUtf8() {
        byte[] frame = WifiFrames.encode(WifiFrames.TYPE_TEXT, new byte[] {(byte) 0xFF});
        try {
            new WifiFrames().feed(frame, 0, frame.length);
            fail("invalid UTF-8 accepted");
        } catch (IOException expected) {
            // Damaged text closes the link rather than typing replacement characters.
        }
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
