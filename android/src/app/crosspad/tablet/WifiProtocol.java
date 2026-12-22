package app.crosspad.tablet;

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * Bytes of Crosspad's own Wi-Fi handshake. Proofs cover the certificate fingerprint so a
 * middlebox with its own certificate cannot forward them.
 */
final class WifiProtocol {
    static final int PORT = 47812;
    static final byte[] MAGIC = {'C', 'P', 'W', '1'};
    static final int NONCE_SIZE = 32;
    static final int PROOF_SIZE = 32;
    static final int FINGERPRINT_SIZE = 32;
    static final int HANDSHAKE_MS = 5000;
    static final int SILENCE_MS = 3000;
    static final int MAX_UNPROVEN = 4;
    static final byte[] MAC_CONTEXT = "crosspad-wifi-mac-v1".getBytes(StandardCharsets.US_ASCII);
    static final byte[] TABLET_CONTEXT = "crosspad-wifi-tablet-v1".getBytes(StandardCharsets.US_ASCII);

    private WifiProtocol() {
    }

    static byte[] nonce(SecureRandom random) {
        byte[] nonce = new byte[NONCE_SIZE];
        random.nextBytes(nonce);
        return nonce;
    }

    static byte[] hmac(byte[] key, byte[]... parts) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(key, "HmacSHA256"));
            for (byte[] part : parts) {
                mac.update(part);
            }
            return mac.doFinal();
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("HMAC-SHA256 is required", e);
        }
    }

    static byte[] macProof(byte[] key, byte[] tabletNonce, byte[] macNonce, byte[] fingerprint) {
        return hmac(key, MAC_CONTEXT, tabletNonce, macNonce, fingerprint);
    }

    static byte[] tabletProof(byte[] key, byte[] tabletNonce, byte[] macNonce, byte[] fingerprint) {
        return hmac(key, TABLET_CONTEXT, tabletNonce, macNonce, fingerprint);
    }

    static boolean sameProof(byte[] expected, byte[] actual) {
        return expected != null && actual != null && MessageDigest.isEqual(expected, actual);
    }

    static byte[] fingerprint(byte[] certificateDer) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(certificateDer);
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("SHA-256 is required", e);
        }
    }

    static byte[] hello(boolean hasKey, byte[] nonce) {
        byte[] hello = new byte[MAGIC.length + 1 + NONCE_SIZE];
        System.arraycopy(MAGIC, 0, hello, 0, MAGIC.length);
        hello[MAGIC.length] = (byte) (hasKey ? 1 : 0);
        System.arraycopy(nonce, 0, hello, MAGIC.length + 1, NONCE_SIZE);
        return hello;
    }
}
