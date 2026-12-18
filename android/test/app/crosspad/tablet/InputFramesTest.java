package app.crosspad.tablet;

import java.io.IOException;
import java.util.List;

/** Plain-Java tests for {@link InputFrames}; the byte layouts match the Mac's InputFrameTests. */
public final class InputFramesTest {
    private static int failures;

    public static void main(String[] args) throws IOException {
        decodesMouseFrame();
        decodesConfigFrame();
        reassemblesSplitFrames();
        rejectsUnknownType();
        decodesHeartbeat();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All InputFrames tests passed");
    }

    private static void decodesMouseFrame() throws IOException {
        byte[] bytes = {1, 0, 0, 0, 0, 0, 0, 0x01, 0x02, 0x01, 0x05, (byte) 0xFC, 0, 0};
        List<InputFrames.Frame> frames = new InputFrames().feed(bytes, bytes.length);
        check("one mouse frame", frames.size(), 1);
        check("mouse type", frames.get(0).type, InputFrames.TYPE_MOUSE);
        check("sent micros", frames.get(0).sentMicros, 258L);
        check("report button byte", frames.get(0).report[0], 1);
        check("report dy byte", frames.get(0).report[2], -4);
    }

    private static void decodesConfigFrame() throws IOException {
        byte[] bytes = {2, 0, 8};
        List<InputFrames.Frame> frames = new InputFrames().feed(bytes, bytes.length);
        check("config type", frames.get(0).type, InputFrames.TYPE_CONFIG);
        check("buffer millis", frames.get(0).bufferMillis, 8);
    }

    private static void reassemblesSplitFrames() throws IOException {
        InputFrames decoder = new InputFrames();
        byte[] first = {1, 0, 0, 0, 0, 0, 0};
        byte[] second = {0, 0x07, 0, 0x01, 0, 0, 0, 2, 0, 8};
        check("nothing until complete", decoder.feed(first, first.length).size(), 0);
        List<InputFrames.Frame> frames = decoder.feed(second, second.length);
        check("mouse then config", frames.size(), 2);
        check("sent micros after split", frames.get(0).sentMicros, 7L);
        check("config after mouse", frames.get(1).type, InputFrames.TYPE_CONFIG);
    }

    private static void rejectsUnknownType() {
        byte[] bytes = {9, 0, 0};
        try {
            new InputFrames().feed(bytes, bytes.length);
            fail("unknown type accepted");
        } catch (IOException expected) {
            // An unknown type means the stream is out of sync: the server drops the connection.
        }
    }

    private static void decodesHeartbeat() throws IOException {
        byte[] bytes = {3, 0, 0, 0, 0, 0, 0, 0x01, 0x00};
        List<InputFrames.Frame> frames = new InputFrames().feed(bytes, bytes.length);
        check("heartbeat type", frames.get(0).type, InputFrames.TYPE_HEARTBEAT);
        check("heartbeat sent micros", frames.get(0).sentMicros, 256L);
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
