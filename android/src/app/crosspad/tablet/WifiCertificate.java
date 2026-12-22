package app.crosspad.tablet;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Log;

import java.io.IOException;
import java.math.BigInteger;
import java.security.GeneralSecurityException;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.cert.Certificate;
import java.security.cert.X509Certificate;
import java.security.spec.ECGenParameterSpec;
import java.util.Calendar;

import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.X509ExtendedKeyManager;
import javax.security.auth.x500.X500Principal;

/**
 * Self-signed P-256 certificate in the Android Keystore, created once. TLS 1.3 on Conscrypt
 * signs with NONEwithECDSA, so the key must allow {@code DIGEST_NONE} as well as SHA-256.
 */
final class WifiCertificate {
    private static final String TAG = "CrosspadWifiCert";
    private static final String KEYSTORE = "AndroidKeyStore";
    static final String ALIAS = "crosspad-wifi-tls";

    private WifiCertificate() {
    }

    static synchronized SSLContext sslContext() throws GeneralSecurityException, IOException {
        ensure();
        KeyStore store = KeyStore.getInstance(KEYSTORE);
        store.load(null);
        SSLContext context = SSLContext.getInstance("TLSv1.3");
        context.init(new KeyManager[] {new AliasKeyManager(store)}, null, null);
        return context;
    }

    static synchronized byte[] fingerprint() throws GeneralSecurityException, IOException {
        ensure();
        KeyStore store = KeyStore.getInstance(KEYSTORE);
        store.load(null);
        Certificate certificate = store.getCertificate(ALIAS);
        if (certificate == null) {
            throw new GeneralSecurityException("Wi-Fi certificate missing");
        }
        return WifiProtocol.fingerprint(certificate.getEncoded());
    }

    private static void ensure() throws GeneralSecurityException, IOException {
        KeyStore store = KeyStore.getInstance(KEYSTORE);
        store.load(null);
        if (store.containsAlias(ALIAS) && store.getCertificate(ALIAS) != null) {
            return;
        }
        Calendar start = Calendar.getInstance();
        Calendar end = Calendar.getInstance();
        end.add(Calendar.YEAR, 20);
        KeyPairGenerator generator = KeyPairGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_EC, KEYSTORE);
        generator.initialize(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                .setDigests(
                        KeyProperties.DIGEST_NONE,
                        KeyProperties.DIGEST_SHA256,
                        KeyProperties.DIGEST_SHA384)
                .setCertificateSubject(new X500Principal("CN=Crosspad"))
                .setCertificateSerialNumber(BigInteger.ONE)
                .setCertificateNotBefore(start.getTime())
                .setCertificateNotAfter(end.getTime())
                .build());
        generator.generateKeyPair();
        Log.i(TAG, "Created the Wi-Fi TLS certificate");
    }

    /** Picks only the Crosspad alias: the Keystore also holds the pairing HMAC key. */
    private static final class AliasKeyManager extends X509ExtendedKeyManager {
        private final KeyStore store;

        AliasKeyManager(KeyStore store) {
            this.store = store;
        }

        @Override
        public String[] getClientAliases(String keyType, java.security.Principal[] issuers) {
            return null;
        }

        @Override
        public String chooseClientAlias(String[] keyType, java.security.Principal[] issuers,
                java.net.Socket socket) {
            return null;
        }

        @Override
        public String[] getServerAliases(String keyType, java.security.Principal[] issuers) {
            return new String[] {ALIAS};
        }

        @Override
        public String chooseServerAlias(String keyType, java.security.Principal[] issuers,
                java.net.Socket socket) {
            return ALIAS;
        }

        @Override
        public X509Certificate[] getCertificateChain(String alias) {
            try {
                Certificate[] chain = store.getCertificateChain(ALIAS);
                if (chain == null) {
                    return null;
                }
                X509Certificate[] encoded = new X509Certificate[chain.length];
                for (int i = 0; i < chain.length; i++) {
                    encoded[i] = (X509Certificate) chain[i];
                }
                return encoded;
            } catch (GeneralSecurityException e) {
                return null;
            }
        }

        @Override
        public PrivateKey getPrivateKey(String alias) {
            try {
                return (PrivateKey) store.getKey(ALIAS, null);
            } catch (GeneralSecurityException e) {
                return null;
            }
        }
    }
}
