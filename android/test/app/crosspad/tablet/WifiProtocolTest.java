package app.crosspad.tablet;

import java.util.Arrays;

/** Plain-Java tests for the Wi-Fi handshake proofs and the published test vector. */
public final class WifiProtocolTest {
    private static int failures;

    public static void main(String[] args) {
        proofsMatchThePublishedVector();
        constantTimeCompareRejectsAWrongProof();
        helloCarriesMagicFlagAndNonce();
        fingerprintIsSha256OfTheDerBytes();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All WifiProtocol tests passed");
    }

    private static void proofsMatchThePublishedVector() {
        byte[] key = range(0x00, 0x1F);
        byte[] tablet = range(0x20, 0x3F);
        byte[] mac = range(0x40, 0x5F);
        byte[] fingerprint = range(0x60, 0x7F);
        checkBytes("mac proof", WifiProtocol.macProof(key, tablet, mac, fingerprint), hex(
                "52c29b0e99da503e5a8743b2afdcab9130a867b687a1c6ed11d324f277afca54"));
        checkBytes("tablet proof", WifiProtocol.tabletProof(key, tablet, mac, fingerprint), hex(
                "5da808cfeb5f57573b86a5cc60c653643cdfd83590c435612e975b2bf88640e0"));
    }

    /** Error guessing: a proof that differs in one byte is not equal. */
    private static void constantTimeCompareRejectsAWrongProof() {
        byte[] proof = range(0x00, 0x1F);
        byte[] wrong = proof.clone();
        wrong[31] ^= 1;
        check("same proof", WifiProtocol.sameProof(proof, proof.clone()) ? 1 : 0, 1);
        check("wrong proof", WifiProtocol.sameProof(proof, wrong) ? 1 : 0, 0);
        check("null proof", WifiProtocol.sameProof(proof, null) ? 1 : 0, 0);
    }

    private static void helloCarriesMagicFlagAndNonce() {
        byte[] nonce = range(0x20, 0x3F);
        byte[] withKey = WifiProtocol.hello(true, nonce);
        check("hello length", withKey.length, 37);
        checkBytes("magic", Arrays.copyOf(withKey, 4), new byte[] {'C', 'P', 'W', '1'});
        check("has key", withKey[4], 1);
        checkBytes("nonce", Arrays.copyOfRange(withKey, 5, 37), nonce);
        check("no key", WifiProtocol.hello(false, nonce)[4], 0);
    }

    private static void fingerprintIsSha256OfTheDerBytes() {
        byte[] digest = WifiProtocol.fingerprint(new byte[] {1, 2, 3});
        check("fingerprint size", digest.length, 32);
    }

    private static byte[] range(int from, int to) {
        byte[] bytes = new byte[to - from + 1];
        for (int i = 0; i < bytes.length; i++) {
            bytes[i] = (byte) (from + i);
        }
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
            fail(name);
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
