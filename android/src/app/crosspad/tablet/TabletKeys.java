package app.crosspad.tablet;

import android.content.Context;
import android.security.keystore.KeyProperties;
import android.security.keystore.KeyProtection;
import android.util.Log;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.util.Arrays;

import javax.crypto.Mac;
import javax.crypto.SecretKey;
import javax.crypto.spec.SecretKeySpec;

/**
 * Holds the one pairing key. Prefers a non-exportable Android Keystore HMAC key;
 * if import fails, keeps the bytes in no-backup private storage. Never logs the key.
 */
final class TabletKeys {
    private static final String TAG = "CrosspadKeys";
    private static final String KEYSTORE = "AndroidKeyStore";
    private static final String ALIAS = "crosspad-tablet-auth";
    private static final String FALLBACK_NAME = "tablet-auth";
    private static final byte[] CONTEXT =
            "crosspad-tablet-auth-v1".getBytes(StandardCharsets.US_ASCII);

    private TabletKeys() {
    }

    static synchronized void replace(Context context, byte[] key) {
        if (key == null || key.length != TabletAuth.KEY_SIZE) {
            return;
        }
        Context app = context.getApplicationContext();
        if (importIntoKeystore(key)) {
            deleteFallback(app);
        } else {
            deleteKeystore();
            writeFallback(app, key);
        }
        Arrays.fill(key, (byte) 0);
    }

    static synchronized byte[] answer(Context context, byte[] nonce) {
        byte[] proof = hmac(context, CONTEXT, nonce);
        if (proof == null) {
            return TabletAuth.encodeNoKey();
        }
        return TabletAuth.encodeProof(proof);
    }

    static synchronized boolean hasKey(Context context) {
        if (keystoreHmacKey() != null) {
            return true;
        }
        byte[] fallback = readFallback(context.getApplicationContext());
        boolean present = fallback != null;
        if (fallback != null) {
            Arrays.fill(fallback, (byte) 0);
        }
        return present;
    }

    /** HMAC-SHA256 of the concatenated parts with the pairing key; null when there is no key. */
    static synchronized byte[] hmac(Context context, byte[]... parts) {
        byte[] fromKeystore = hmacWithKeystore(parts);
        if (fromKeystore != null) {
            return fromKeystore;
        }
        byte[] key = readFallback(context.getApplicationContext());
        if (key == null) {
            return null;
        }
        try {
            return WifiProtocol.hmac(key, parts);
        } finally {
            Arrays.fill(key, (byte) 0);
        }
    }

    private static boolean importIntoKeystore(byte[] key) {
        try {
            KeyStore store = KeyStore.getInstance(KEYSTORE);
            store.load(null);
            store.setEntry(
                    ALIAS,
                    new KeyStore.SecretKeyEntry(new SecretKeySpec(key, "HmacSHA256")),
                    new KeyProtection.Builder(KeyProperties.PURPOSE_SIGN)
                            .setDigests(KeyProperties.DIGEST_SHA256)
                            .build());
            SecretKey stored = (SecretKey) store.getKey(ALIAS, null);
            if (stored == null) {
                return false;
            }
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(stored);
            mac.doFinal(new byte[] {1});
            return true;
        } catch (GeneralSecurityException | IOException e) {
            Log.w(TAG, "Keystore import failed; using private storage");
            return false;
        }
    }

    private static SecretKey keystoreHmacKey() {
        try {
            KeyStore store = KeyStore.getInstance(KEYSTORE);
            store.load(null);
            return (SecretKey) store.getKey(ALIAS, null);
        } catch (GeneralSecurityException | IOException e) {
            return null;
        }
    }

    private static byte[] hmacWithKeystore(byte[]... parts) {
        try {
            SecretKey stored = keystoreHmacKey();
            if (stored == null) {
                return null;
            }
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(stored);
            for (byte[] part : parts) {
                mac.update(part);
            }
            return mac.doFinal();
        } catch (GeneralSecurityException e) {
            Log.w(TAG, "Keystore proof failed");
            return null;
        }
    }

    private static void deleteKeystore() {
        try {
            KeyStore store = KeyStore.getInstance(KEYSTORE);
            store.load(null);
            if (store.containsAlias(ALIAS)) {
                store.deleteEntry(ALIAS);
            }
        } catch (GeneralSecurityException | IOException e) {
            Log.w(TAG, "Could not clear the Keystore pairing key");
        }
    }

    private static void writeFallback(Context context, byte[] key) {
        File file = fallbackFile(context);
        File tmp = new File(file.getParentFile(), FALLBACK_NAME + ".tmp");
        try (FileOutputStream out = new FileOutputStream(tmp)) {
            out.write(key);
            out.getFD().sync();
        } catch (IOException e) {
            Log.w(TAG, "Could not store the pairing key");
            tmp.delete();
            return;
        }
        if (!tmp.renameTo(file)) {
            Log.w(TAG, "Could not replace the pairing key file");
            tmp.delete();
        }
        file.setReadable(true, true);
        file.setWritable(true, true);
    }

    private static byte[] readFallback(Context context) {
        File file = fallbackFile(context);
        if (!file.isFile() || file.length() != TabletAuth.KEY_SIZE) {
            return null;
        }
        byte[] key = new byte[TabletAuth.KEY_SIZE];
        try (FileInputStream in = new FileInputStream(file)) {
            int read = in.read(key);
            if (read != TabletAuth.KEY_SIZE) {
                Arrays.fill(key, (byte) 0);
                return null;
            }
            return key;
        } catch (IOException e) {
            Arrays.fill(key, (byte) 0);
            Log.w(TAG, "Could not read the pairing key");
            return null;
        }
    }

    private static void deleteFallback(Context context) {
        File file = fallbackFile(context);
        if (file.exists() && !file.delete()) {
            Log.w(TAG, "Could not remove the fallback pairing key");
        }
    }

    private static File fallbackFile(Context context) {
        return new File(context.getNoBackupFilesDir(), FALLBACK_NAME);
    }
}
