package app.crosspad.tablet;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** Plain-Java tests for the helper command stream, including KEY and CHALLENGE payloads. */
public final class CommandParserTest {
    private static int failures;

    public static void main(String[] args) {
        oneByteCommandsStayOneByte();
        keyAndChallengeCarryThirtyTwoBytes();
        payloadsSplitAtAnyByteStillParse();
        unknownCommandsAreOneByteAndDoNotDesync();
        payloadBytesAreNotTreatedAsCommands();
        leftoverPayloadDoesNotAffectTheNextParser();
        concatenatedKeyThenChallengeThenHello();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All CommandParser tests passed");
    }

    private static void oneByteCommandsStayOneByte() {
        Recorder recorder = feedAll(new byte[] {
                (byte) EdgeEvents.COMMAND_HELLO,
                (byte) EdgeEvents.COMMAND_GOODBYE,
                (byte) EdgeEvents.COMMAND_STRIP_LEFT
        });
        check("hello goodbye strip", recorder.events,
                list("cmd:1", "cmd:2", "cmd:49"));
    }

    private static void keyAndChallengeCarryThirtyTwoBytes() {
        byte[] key = filled(0x11);
        byte[] nonce = filled(0x22);
        Recorder recorder = feedAll(concat(
                new byte[] {(byte) EdgeEvents.COMMAND_KEY}, key,
                new byte[] {(byte) EdgeEvents.COMMAND_CHALLENGE}, nonce));
        check("key then challenge", recorder.events, list("key", "challenge"));
        checkBytes("key bytes", recorder.lastKey, key);
        checkBytes("nonce bytes", recorder.lastNonce, nonce);
        check("key command", EdgeEvents.COMMAND_KEY, 0x40);
        check("challenge command", EdgeEvents.COMMAND_CHALLENGE, 0x41);
    }

    /** Boundary: every split of a KEY or CHALLENGE message across two reads. */
    private static void payloadsSplitAtAnyByteStillParse() {
        byte[] keyMsg = concat(new byte[] {(byte) EdgeEvents.COMMAND_KEY}, filled(0x33));
        byte[] challengeMsg = concat(new byte[] {(byte) EdgeEvents.COMMAND_CHALLENGE}, filled(0x44));
        for (int split = 1; split < keyMsg.length; split++) {
            Recorder recorder = feedSplit(keyMsg, split);
            check("key split " + split, recorder.events, list("key"));
            checkBytes("key split bytes " + split, recorder.lastKey, filled(0x33));
        }
        for (int split = 1; split < challengeMsg.length; split++) {
            Recorder recorder = feedSplit(challengeMsg, split);
            check("challenge split " + split, recorder.events, list("challenge"));
            checkBytes("challenge split bytes " + split, recorder.lastNonce, filled(0x44));
        }
    }

    private static void unknownCommandsAreOneByteAndDoNotDesync() {
        Recorder recorder = feedAll(new byte[] {
                (byte) 0x99,
                (byte) EdgeEvents.COMMAND_HELLO,
                (byte) 0x00
        });
        check("unknown then hello", recorder.events, list("cmd:153", "cmd:1", "cmd:0"));
    }

    private static void payloadBytesAreNotTreatedAsCommands() {
        byte[] key = filled(EdgeEvents.COMMAND_HELLO);
        byte[] nonce = filled(EdgeEvents.COMMAND_KEY);
        Recorder recorder = feedAll(concat(
                new byte[] {(byte) EdgeEvents.COMMAND_KEY}, key,
                new byte[] {(byte) EdgeEvents.COMMAND_CHALLENGE}, nonce,
                new byte[] {(byte) EdgeEvents.COMMAND_HELLO}));
        check("payloads hide command bytes", recorder.events,
                list("key", "challenge", "cmd:1"));
    }

    /** A connection that dies mid-payload must not poison the next one. */
    private static void leftoverPayloadDoesNotAffectTheNextParser() {
        CommandParser first = new CommandParser(new Recorder());
        first.feed(new byte[] {(byte) EdgeEvents.COMMAND_KEY, 0x01, 0x02, 0x03}, 0, 4);
        Recorder second = new Recorder();
        CommandParser next = new CommandParser(second);
        next.feed(new byte[] {(byte) EdgeEvents.COMMAND_HELLO}, 0, 1);
        check("fresh parser after truncated key", second.events, list("cmd:1"));
    }

    private static void concatenatedKeyThenChallengeThenHello() {
        Recorder recorder = feedAll(concat(
                new byte[] {(byte) EdgeEvents.COMMAND_KEY}, filled(0x55),
                new byte[] {(byte) EdgeEvents.COMMAND_CHALLENGE}, filled(0x66),
                new byte[] {(byte) EdgeEvents.COMMAND_GOODBYE}));
        check("key challenge goodbye", recorder.events, list("key", "challenge", "cmd:2"));
    }

    private static Recorder feedAll(byte[] bytes) {
        Recorder recorder = new Recorder();
        new CommandParser(recorder).feed(bytes, 0, bytes.length);
        return recorder;
    }

    private static Recorder feedSplit(byte[] bytes, int split) {
        Recorder recorder = new Recorder();
        CommandParser parser = new CommandParser(recorder);
        parser.feed(bytes, 0, split);
        parser.feed(bytes, split, bytes.length - split);
        return recorder;
    }

    private static byte[] filled(int value) {
        byte[] bytes = new byte[32];
        Arrays.fill(bytes, (byte) value);
        return bytes;
    }

    private static byte[] concat(byte[]... parts) {
        int size = 0;
        for (byte[] part : parts) {
            size += part.length;
        }
        byte[] out = new byte[size];
        int at = 0;
        for (byte[] part : parts) {
            System.arraycopy(part, 0, out, at, part.length);
            at += part.length;
        }
        return out;
    }

    private static List<String> list(String... values) {
        return Arrays.asList(values);
    }

    private static void check(String name, List<String> actual, List<String> expected) {
        if (!actual.equals(expected)) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void checkBytes(String name, byte[] actual, byte[] expected) {
        if (!Arrays.equals(actual, expected)) {
            fail(name + ": expected " + Arrays.toString(expected) + " but was " + Arrays.toString(actual));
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

    private static final class Recorder implements CommandParser.Listener {
        final List<String> events = new ArrayList<>();
        byte[] lastKey;
        byte[] lastNonce;

        @Override
        public void onCommand(int command) {
            events.add("cmd:" + command);
        }

        @Override
        public void onKey(byte[] key) {
            events.add("key");
            lastKey = key.clone();
        }

        @Override
        public void onChallenge(byte[] nonce) {
            events.add("challenge");
            lastNonce = nonce.clone();
        }
    }
}
