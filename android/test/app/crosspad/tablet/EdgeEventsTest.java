package app.crosspad.tablet;

import java.util.Arrays;

/** Plain-Java tests for {@link EdgeEvents}; the byte layouts match the Mac helper protocol. */
public final class EdgeEventsTest {
    private static int failures;

    public static void main(String[] args) {
        magicIsPnt1();
        encodesEnterMoveAndExitAsHeightFractions();
        encodesAvailabilityOnAndOff();
        encodesAvailabilityWhenTheServiceIsDown();
        greetingIsMagicThenAvailabilityInOneArray();
        namesTheReturnStripCommands();
        namesTheGoodbyeCommand();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All EdgeEvents tests passed");
    }

    private static void magicIsPnt1() {
        checkBytes("magic", EdgeEvents.MAGIC, new byte[] {'P', 'N', 'T', '1'});
    }

    /** Equivalence: the three hover types keep the same 3-byte layout. */
    private static void encodesEnterMoveAndExitAsHeightFractions() {
        check("availability type", EdgeEvents.AVAILABILITY, 4);
        checkBytes("enter at top", EdgeEvents.encode(EdgeEvents.ENTER, 0f),
                new byte[] {1, 0, 0});
        checkBytes("exit at bottom", EdgeEvents.encode(EdgeEvents.EXIT, 1f),
                new byte[] {3, (byte) 0xFF, (byte) 0xFF});
        checkBytes("move at mid height", EdgeEvents.encode(EdgeEvents.MOVE, 0.5f),
                new byte[] {2, (byte) 0x80, 0});
    }

    /** Decision table: on writes 1, off writes 0, both as a big-endian u16. */
    private static void encodesAvailabilityOnAndOff() {
        checkBytes("available", EdgeEvents.encodeAvailability(true),
                new byte[] {4, 0, 1});
        checkBytes("switched off", EdgeEvents.encodeAvailability(false),
                new byte[] {4, 0, 0});
    }

    private static void encodesAvailabilityWhenTheServiceIsDown() {
        checkBytes("on without the return strip", EdgeEvents.encodeAvailability(2),
                new byte[] {4, 0, 2});
        checkBytes("greeting without the service", EdgeEvents.greeting(2),
                new byte[] {'P', 'N', 'T', '1', 4, 0, 2});
    }

    private static void greetingIsMagicThenAvailabilityInOneArray() {
        checkBytes("greeting on", EdgeEvents.greeting(true),
                new byte[] {'P', 'N', 'T', '1', 4, 0, 1});
        checkBytes("greeting off", EdgeEvents.greeting(false),
                new byte[] {'P', 'N', 'T', '1', 4, 0, 0});
        checkBytes("greeting value 1", EdgeEvents.greeting(1),
                new byte[] {'P', 'N', 'T', '1', 4, 0, 1});
    }

    private static void namesTheReturnStripCommands() {
        check("home", EdgeEvents.COMMAND_HOME, 0x24);
        check("strip left", EdgeEvents.COMMAND_STRIP_LEFT, 0x31);
        check("strip right", EdgeEvents.COMMAND_STRIP_RIGHT, 0x32);
        check("hello unchanged", EdgeEvents.COMMAND_HELLO, 0x01);
    }

    private static void namesTheGoodbyeCommand() {
        check("goodbye", EdgeEvents.COMMAND_GOODBYE, 0x02);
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
}
