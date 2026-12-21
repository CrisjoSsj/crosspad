package app.crosspad.tablet;

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * Tablet half of the Wi-Fi identity check. The Mac holds the same 32-byte key and
 * compares the proof; this side only computes it.
 */
final class TabletAuth {
    static final int KEY_SIZE = 32;
    private static final byte[] CONTEXT =
            "crosspad-tablet-auth-v1".getBytes(StandardCharsets.US_ASCII);

    private TabletAuth() {
    }

    static byte[] proof(byte[] key, byte[] nonce) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(key, "HmacSHA256"));
            mac.update(CONTEXT);
            mac.update(nonce);
            return mac.doFinal();
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("HMAC-SHA256 is required", e);
        }
    }

    static byte[] encodeProof(byte[] proof) {
        byte[] frame = new byte[1 + KEY_SIZE];
        frame[0] = EdgeEvents.PROOF;
        System.arraycopy(proof, 0, frame, 1, KEY_SIZE);
        return frame;
    }

    static byte[] encodeNoKey() {
        return EdgeEvents.encode(EdgeEvents.NO_KEY, 0f);
    }

    static byte[] answer(byte[] key, byte[] nonce) {
        if (key == null || key.length != KEY_SIZE) {
            return encodeNoKey();
        }
        return encodeProof(proof(key, nonce));
    }
}
