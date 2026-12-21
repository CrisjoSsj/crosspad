package app.crosspad.tablet;

import java.util.Arrays;

/** Plain-Java tests for the tablet proof, the published HMAC vector, and KEY intake. */
public final class TabletAuthTest {
    private static int failures;

    public static void main(String[] args) {
        proofMatchesThePublishedVector();
        proofFrameIsTypeFiveThenThirtyTwoBytes();
        noKeyFrameIsTypeSixWithValueZero();
        answersNoKeyWhenTheTabletHasNone();
        answersProofWhenTheTabletHasAKey();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All TabletAuth tests passed");
    }

    private static void proofMatchesThePublishedVector() {
        byte[] key = filled(0x44);
        byte[] nonce = filled(0x55);
        checkBytes("vector", TabletAuth.proof(key, nonce), hex(
                "d08a3225e1b47d7f0c27195ac82a8fd9bcdcdac554e6fbc9922fe22315812f4d"));
    }

    private static void proofFrameIsTypeFiveThenThirtyTwoBytes() {
        byte[] proof = TabletAuth.proof(filled(0x44), filled(0x55));
        byte[] frame = TabletAuth.encodeProof(proof);
        check("proof type", EdgeEvents.PROOF, 5);
        check("proof length", frame.length, 33);
        check("proof type byte", frame[0] & 0xFF, 5);
        checkBytes("proof body", Arrays.copyOfRange(frame, 1, 33), proof);
    }

    private static void noKeyFrameIsTypeSixWithValueZero() {
        check("no key type", EdgeEvents.NO_KEY, 6);
        checkBytes("no key frame", TabletAuth.encodeNoKey(), new byte[] {6, 0, 0});
    }

    /** Decision table: missing or short keys answer NO_KEY; a 32-byte key answers PROOF. */
    private static void answersNoKeyWhenTheTabletHasNone() {
        checkBytes("null key", TabletAuth.answer(null, filled(0x55)), new byte[] {6, 0, 0});
        checkBytes("short key", TabletAuth.answer(new byte[] {1, 2, 3}, filled(0x55)),
                new byte[] {6, 0, 0});
    }

    private static void answersProofWhenTheTabletHasAKey() {
        byte[] expected = TabletAuth.encodeProof(TabletAuth.proof(filled(0x44), filled(0x55)));
        checkBytes("proof answer", TabletAuth.answer(filled(0x44), filled(0x55)), expected);
    }

    private static byte[] filled(int value) {
        byte[] bytes = new byte[32];
        Arrays.fill(bytes, (byte) value);
        return bytes;
    }

    private static byte[] hex(String text) {
        byte[] out = new byte[text.length() / 2];
        for (int i = 0; i < out.length; i++) {
            out[i] = (byte) Integer.parseInt(text.substring(i * 2, i * 2 + 2), 16);
        }
        return out;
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
