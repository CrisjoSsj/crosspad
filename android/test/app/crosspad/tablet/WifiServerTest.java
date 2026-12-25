package app.crosspad.tablet;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.nio.file.Files;
import java.security.KeyStore;
import java.security.SecureRandom;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/** JVM tests for the Wi-Fi TLS server: handshake, frames, replacement and timeouts. */
public final class WifiServerTest {
    private static final char[] PASSWORD = "test-only".toCharArray();
    private static int failures;

    public static void main(String[] args) throws Exception {
        File dir = Files.createTempDirectory("crosspad-wifi").toFile();
        File store = new File(dir, "server.p12");
        generateCertificate(store);
        SSLContext serverContext = serverContext(store);
        byte[] fingerprint = fingerprint(store);
        byte[] key = range(0x00, 0x1F);

        handshakeAndGreeting(serverContext, fingerprint, key);
        framesSplitAcrossReads(serverContext, fingerprint, key);
        wrongProofClosesWithoutAWord(serverContext, fingerprint, key);
        noKeyClosesAfterTheHello(serverContext, fingerprint);
        newestProvenClientReplacesTheOld(serverContext, fingerprint, key);
        fifthUnprovenConnectionIsRefused(serverContext, fingerprint, key);
        silenceEndsTheLink(serverContext, fingerprint, key);
        handshakeTimeoutCloses(serverContext, fingerprint, key);
        helloSendsTheGreetingAgain(serverContext, fingerprint, key);
        cleanStopClosesTheClient(serverContext, fingerprint, key);
        unknownTypeClosesTheLink(serverContext, fingerprint, key);
        repeatedNonceProofIsRejected(serverContext, fingerprint, key);
        greetingIsFirstEvenWhenSendRaces(serverContext, fingerprint, key);
        handshakeRuntimeExceptionLeavesTheServerRunning(serverContext, fingerprint, key);
        stopDuringAcceptDoesNotThrow(serverContext, fingerprint, key);
        framesAfterLostAreNotDispatched(serverContext, fingerprint, key);
        stopDuringPromotionClosesTheSession(serverContext, fingerprint, key);

        bothAddressesReachTheSameServer(serverContext, fingerprint, key);

        deleteTree(dir);
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All WifiServer tests passed");
    }

    private static void handshakeAndGreeting(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            Client client = harness.connect();
            client.handshake(key, fingerprint);
            byte[] greeting = client.read(7);
            checkBytes("greeting", greeting, EdgeEvents.greeting(true));
            check("linked", harness.linked.await(1, TimeUnit.SECONDS) ? 1 : 0, 1);
            client.close();
        }
    }

    /** Some routers lose IPv4 address requests between devices, so IPv6 must reach the same server. */
    private static void bothAddressesReachTheSameServer(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        Harness harness = Harness.start(context, fingerprint, key, 2000, 2000);
        try {
            Client first = harness.connect();
            first.handshake(key, fingerprint);
            checkBytes("greeting over IPv4", first.read(7), EdgeEvents.greeting(true));
            Client second = new Client(clientSocket("::1", harness.port));
            second.handshake(key, fingerprint);
            checkBytes("greeting over IPv6", second.read(7), EdgeEvents.greeting(true));
            check("the newest replaces the other address", first.readOrEnd(1) ? 1 : 0, 1);
            second.close();
        } finally {
            harness.close();
        }
        for (String host : new String[] {"127.0.0.1", "::1"}) {
            boolean refused = false;
            try {
                clientSocket(host, harness.port).close();
            } catch (IOException e) {
                refused = true;
            }
            check("stop closes " + host, refused ? 1 : 0, 1);
        }
        check("a stop is not a failure", harness.listener.acceptEnded, 0);
    }

    private static void framesSplitAcrossReads(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            Client client = harness.connect();
            client.handshake(key, fingerprint);
            client.read(7);
            byte[] frame = WifiFrames.encode(WifiFrames.TYPE_COMMAND, new byte[] {0x24});
            client.out.write(frame, 0, 1);
            client.out.flush();
            Thread.sleep(30);
            client.out.write(frame, 1, frame.length - 1);
            client.out.flush();
            check("split command", harness.awaitCommand(0x24) ? 1 : 0, 1);
            client.close();
        }
    }

    private static void wrongProofClosesWithoutAWord(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            Client client = harness.connect();
            byte[] hello = client.read(37);
            check("hello magic", hello[0], 'C');
            byte[] macNonce = range(0x40, 0x5F);
            client.out.write(macNonce);
            client.out.write(new byte[32]);
            client.out.flush();
            check("closed after wrong proof", client.readOrEnd(1) ? 1 : 0, 1);
            check("never linked", harness.listener.linked ? 1 : 0, 0);
            client.close();
        }
    }

    private static void noKeyClosesAfterTheHello(SSLContext context, byte[] fingerprint)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, (byte[]) null, 2000, 2000)) {
            Client client = harness.connect();
            byte[] hello = client.read(37);
            check("no key flag", hello[4], 0);
            check("closed with no key", client.readOrEnd(1) ? 1 : 0, 1);
            client.close();
        }
    }

    private static void newestProvenClientReplacesTheOld(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            Client first = harness.connect();
            first.handshake(key, fingerprint);
            first.read(7);
            Client second = harness.connect();
            second.handshake(key, fingerprint);
            second.read(7);
            check("old client closed", first.readOrEnd(1) ? 1 : 0, 1);
            second.out.write(WifiFrames.encode(WifiFrames.TYPE_CURSOR, new byte[] {1}));
            second.out.flush();
            check("new client owns the cursor", harness.awaitCursor(true) ? 1 : 0, 1);
            first.close();
            second.close();
        }
    }

    private static void fifthUnprovenConnectionIsRefused(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 4000, 4000)) {
            Client[] parked = new Client[4];
            for (int i = 0; i < 4; i++) {
                parked[i] = harness.connect();
                parked[i].read(37);
            }
            boolean refused;
            try {
                Client fifth = harness.connect();
                refused = fifth.readOrEnd(1);
                fifth.close();
            } catch (Exception e) {
                refused = true;
            }
            check("fifth closed", refused ? 1 : 0, 1);
            for (Client client : parked) {
                client.close();
            }
        }
    }

    private static void silenceEndsTheLink(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 250)) {
            Client client = harness.connect();
            client.handshake(key, fingerprint);
            client.read(7);
            check("silence lost", harness.lost.await(2, TimeUnit.SECONDS) ? 1 : 0, 1);
            client.close();
        }
    }

    private static void handshakeTimeoutCloses(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 250, 2000)) {
            Client client = harness.connect();
            client.read(37);
            check("handshake timeout", client.readOrEnd(1) ? 1 : 0, 1);
            client.close();
        }
    }

    private static void helloSendsTheGreetingAgain(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            Client client = harness.connect();
            client.handshake(key, fingerprint);
            client.read(7);
            client.out.write(WifiFrames.encode(WifiFrames.TYPE_COMMAND, new byte[] {0x01}));
            client.out.flush();
            checkBytes("hello greeting", client.read(7), EdgeEvents.greeting(true));
            client.close();
        }
    }

    private static void cleanStopClosesTheClient(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        Harness harness = Harness.start(context, fingerprint, key, 2000, 2000);
        Client client = harness.connect();
        client.handshake(key, fingerprint);
        client.read(7);
        harness.server.stop();
        check("stop closes client", client.readOrEnd(1) ? 1 : 0, 1);
        client.close();
        harness.close();
    }

    private static void unknownTypeClosesTheLink(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            Client client = harness.connect();
            client.handshake(key, fingerprint);
            client.read(7);
            client.out.write(new byte[] {10, 0, 0});
            client.out.flush();
            check("unknown type lost", harness.lost.await(2, TimeUnit.SECONDS) ? 1 : 0, 1);
            client.close();
        }
    }

    /** Error guessing: a proof bound to a previous tablet nonce cannot be replayed. */
    private static void repeatedNonceProofIsRejected(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            Client first = harness.connect();
            byte[] firstHello = first.read(37);
            byte[] firstTabletNonce = Arrays.copyOfRange(firstHello, 5, 37);
            byte[] macNonce = range(0x40, 0x5F);
            first.out.write(macNonce);
            first.out.write(WifiProtocol.macProof(key, firstTabletNonce, macNonce, fingerprint));
            first.out.flush();
            first.read(32);
            first.read(7);
            first.close();
            Client replay = harness.connect();
            byte[] secondHello = replay.read(37);
            byte[] secondTabletNonce = Arrays.copyOfRange(secondHello, 5, 37);
            if (Arrays.equals(firstTabletNonce, secondTabletNonce)) {
                fail("tablet nonce was reused");
            }
            replay.out.write(macNonce);
            replay.out.write(WifiProtocol.macProof(key, firstTabletNonce, macNonce, fingerprint));
            replay.out.flush();
            check("replayed proof closed", replay.readOrEnd(1) ? 1 : 0, 1);
            replay.close();
        }
    }

    /** Concurrent send() during the handshake must not put a frame before PNT1. */
    private static void greetingIsFirstEvenWhenSendRaces(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            java.util.concurrent.atomic.AtomicBoolean stop = new java.util.concurrent.atomic.AtomicBoolean();
            Thread hammer = new Thread(() -> {
                byte[] frame = EdgeEvents.encode(EdgeEvents.ENTER, 0.5f);
                while (!stop.get()) {
                    harness.server.send(frame);
                }
            }, "crosspad-wifi-send-race");
            hammer.start();
            Client client = harness.connect();
            client.handshake(key, fingerprint);
            byte[] greeting = client.read(7);
            stop.set(true);
            hammer.join(1000);
            checkBytes("greeting before any raced frame", greeting, EdgeEvents.greeting(true));
            client.close();
        }
    }

    private static void handshakeRuntimeExceptionLeavesTheServerRunning(
            SSLContext context, byte[] fingerprint, byte[] key) throws Exception {
        java.util.concurrent.atomic.AtomicInteger calls = new java.util.concurrent.atomic.AtomicInteger();
        try (Harness harness = Harness.start(context, fingerprint, new WifiServer.Keys() {
            @Override
            public boolean hasKey() {
                return true;
            }

            @Override
            public byte[] hmac(byte[]... parts) {
                if (calls.getAndIncrement() == 0) {
                    throw new RuntimeException("keystore");
                }
                return WifiProtocol.hmac(key, parts);
            }
        }, 2000, 2000)) {
            Client first = harness.connect();
            first.read(37);
            byte[] macNonce = range(0x40, 0x5F);
            first.out.write(macNonce);
            first.out.write(new byte[32]);
            first.out.flush();
            check("broken handshake closed", first.readOrEnd(1) ? 1 : 0, 1);
            first.close();
            Client second = harness.connect();
            second.handshake(key, fingerprint);
            checkBytes("server still greets", second.read(7), EdgeEvents.greeting(true));
            second.close();
        }
    }

    /** Error guessing: stop can null the listening socket while accept is between the running check and accept. */
    private static void stopDuringAcceptDoesNotThrow(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        java.util.concurrent.atomic.AtomicReference<Throwable> crash = new java.util.concurrent.atomic.AtomicReference<>();
        Thread.UncaughtExceptionHandler previous = Thread.getDefaultUncaughtExceptionHandler();
        Thread.setDefaultUncaughtExceptionHandler((thread, error) -> crash.compareAndSet(null, error));
        try {
            for (int i = 0; i < 80; i++) {
                Harness harness = Harness.start(context, fingerprint, key, 2000, 2000);
                harness.server.stop();
                harness.close();
            }
            Thread.sleep(50);
            if (crash.get() != null) {
                fail("accept loop threw " + crash.get().getClass().getName());
            }
        } finally {
            Thread.setDefaultUncaughtExceptionHandler(previous);
        }
    }

    /** After onLost, a frame already read from the old session must not be delivered. */
    private static void framesAfterLostAreNotDispatched(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            Client client = harness.connect();
            client.handshake(key, fingerprint);
            client.read(7);
            for (int i = 0; i < 20; i++) {
                client.out.write(WifiFrames.encode(WifiFrames.TYPE_CURSOR, new byte[] {1}));
            }
            client.out.flush();
            harness.server.stop();
            check("lost after stop", harness.lost.await(2, TimeUnit.SECONDS) ? 1 : 0, 1);
            int lostAt = harness.listener.events.indexOf("lost");
            check("lost recorded", lostAt >= 0 ? 1 : 0, 1);
            for (int i = lostAt + 1; i < harness.listener.events.size(); i++) {
                if ("cursor".equals(harness.listener.events.get(i))) {
                    fail("cursor dispatched after lost");
                    break;
                }
            }
            client.close();
        }
    }

    /** A session that finished the proof while stop ran must not become the proven one. */
    private static void stopDuringPromotionClosesTheSession(SSLContext context, byte[] fingerprint, byte[] key)
            throws Exception {
        CountDownLatch inGreeting = new CountDownLatch(1);
        CountDownLatch releaseGreeting = new CountDownLatch(1);
        try (Harness harness = Harness.start(context, fingerprint, key, 2000, 2000)) {
            harness.listener.blockGreeting = () -> {
                inGreeting.countDown();
                try {
                    releaseGreeting.await(2, TimeUnit.SECONDS);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                }
            };
            Client client = harness.connect();
            Thread handshake = new Thread(() -> {
                try {
                    client.handshake(key, fingerprint);
                } catch (Exception ignored) {
                    // Stop closes the socket under the handshake.
                }
            });
            handshake.start();
            check("greeting started", inGreeting.await(2, TimeUnit.SECONDS) ? 1 : 0, 1);
            harness.server.stop();
            releaseGreeting.countDown();
            handshake.join(2000);
            check("not connected after stop", harness.server.isConnected() ? 1 : 0, 0);
            check("client closed", client.readOrEnd(1) ? 1 : 0, 1);
            client.close();
        }
    }

    private static void generateCertificate(File store) throws Exception {
        Process process = new ProcessBuilder(
                "keytool", "-genkeypair", "-alias", "crosspad", "-keyalg", "EC",
                "-groupname", "secp256r1", "-keystore", store.getAbsolutePath(),
                "-storetype", "PKCS12", "-storepass", new String(PASSWORD),
                "-keypass", new String(PASSWORD), "-dname", "CN=CrosspadTest",
                "-validity", "2", "-noprompt")
                .redirectOutput(ProcessBuilder.Redirect.DISCARD)
                .redirectError(ProcessBuilder.Redirect.DISCARD)
                .start();
        if (process.waitFor() != 0) {
            throw new IllegalStateException("keytool failed");
        }
    }

    private static SSLContext serverContext(File store) throws Exception {
        KeyStore keyStore = KeyStore.getInstance("PKCS12");
        try (InputStream in = Files.newInputStream(store.toPath())) {
            keyStore.load(in, PASSWORD);
        }
        KeyManagerFactory keys = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        keys.init(keyStore, PASSWORD);
        SSLContext context = SSLContext.getInstance("TLSv1.3");
        context.init(keys.getKeyManagers(), null, null);
        return context;
    }

    private static byte[] fingerprint(File store) throws Exception {
        KeyStore keyStore = KeyStore.getInstance("PKCS12");
        try (InputStream in = Files.newInputStream(store.toPath())) {
            keyStore.load(in, PASSWORD);
        }
        return WifiProtocol.fingerprint(keyStore.getCertificate("crosspad").getEncoded());
    }

    private static SSLSocket clientSocket(int port) throws Exception {
        return clientSocket("127.0.0.1", port);
    }

    private static SSLSocket clientSocket(String host, int port) throws Exception {
        SSLContext context = SSLContext.getInstance("TLSv1.3");
        context.init(null, new TrustManager[] {new X509TrustManager() {
            @Override
            public void checkClientTrusted(X509Certificate[] chain, String authType) {
            }

            @Override
            public void checkServerTrusted(X509Certificate[] chain, String authType) {
            }

            @Override
            public X509Certificate[] getAcceptedIssuers() {
                return new X509Certificate[0];
            }
        }}, new SecureRandom());
        SSLSocket socket = (SSLSocket) context.getSocketFactory().createSocket();
        socket.connect(new InetSocketAddress(host, port), 2000);
        socket.setSoTimeout(5000);
        socket.setEnabledProtocols(new String[] {"TLSv1.3"});
        socket.startHandshake();
        socket.setSoTimeout(3000);
        return socket;
    }

    private static byte[] range(int from, int to) {
        byte[] bytes = new byte[to - from + 1];
        for (int i = 0; i < bytes.length; i++) {
            bytes[i] = (byte) (from + i);
        }
        return bytes;
    }

    private static void deleteTree(File file) {
        File[] children = file.listFiles();
        if (children != null) {
            for (File child : children) {
                deleteTree(child);
            }
        }
        file.delete();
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

    private static final class Harness implements AutoCloseable {
        final WifiServer server;
        final RecordingListener listener;
        final CountDownLatch linked = new CountDownLatch(1);
        final CountDownLatch lost = new CountDownLatch(1);
        final int port;

        private Harness(WifiServer server, RecordingListener listener, int port) {
            this.server = server;
            this.listener = listener;
            this.port = port;
        }

        static Harness start(SSLContext context, byte[] fingerprint, byte[] key,
                int handshakeMs, int silenceMs) throws IOException {
            return start(context, fingerprint, new WifiServer.Keys() {
                @Override
                public boolean hasKey() {
                    return key != null;
                }

                @Override
                public byte[] hmac(byte[]... parts) {
                    return key == null ? null : WifiProtocol.hmac(key, parts);
                }
            }, handshakeMs, silenceMs);
        }

        static Harness start(SSLContext context, byte[] fingerprint, WifiServer.Keys keys,
                int handshakeMs, int silenceMs) throws IOException {
            ServerSocket probe = new ServerSocket();
            probe.bind(new InetSocketAddress("127.0.0.1", 0));
            int port = probe.getLocalPort();
            probe.close();
            RecordingListener listener = new RecordingListener();
            WifiServer server = new WifiServer(
                    () -> List.of(open(context, "127.0.0.1", port), open(context, "::1", port)),
                    keys,
                    fingerprint,
                    listener,
                    handshakeMs,
                    silenceMs);
            Harness harness = new Harness(server, listener, port);
            listener.harness = harness;
            server.start();
            return harness;
        }

        Client connect() throws Exception {
            return new Client(clientSocket(port));
        }

        boolean awaitCommand(int command) throws InterruptedException {
            long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
            while (System.nanoTime() < deadline) {
                if (listener.commands.contains(command)) {
                    return true;
                }
                Thread.sleep(20);
            }
            return false;
        }

        boolean awaitCursor(boolean value) throws InterruptedException {
            long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
            while (System.nanoTime() < deadline) {
                if (listener.cursor != null && listener.cursor == value) {
                    return true;
                }
                Thread.sleep(20);
            }
            return false;
        }

        @Override
        public void close() {
            server.stop();
        }

        private static ServerSocket open(SSLContext context, String host, int port) throws IOException {
            SSLServerSocket socket = (SSLServerSocket) context.getServerSocketFactory().createServerSocket();
            socket.setReuseAddress(true);
            socket.bind(new InetSocketAddress(host, port));
            socket.setEnabledProtocols(new String[] {"TLSv1.3"});
            return socket;
        }
    }

    private static final class RecordingListener implements WifiServer.Listener {
        Harness harness;
        volatile boolean linked;
        volatile int acceptEnded;
        volatile Boolean cursor;
        volatile Runnable blockGreeting;
        final List<Integer> commands = new CopyOnWriteArrayList<>();
        final List<String> events = new CopyOnWriteArrayList<>();

        @Override
        public byte[] greeting() {
            Runnable block = blockGreeting;
            if (block != null) {
                block.run();
            }
            return EdgeEvents.greeting(true);
        }

        @Override
        public void onLinked(int session) {
            linked = true;
            events.add("linked");
            if (harness != null) {
                harness.linked.countDown();
            }
        }

        @Override
        public void onLost(int session) {
            events.add("lost");
            if (harness != null) {
                harness.lost.countDown();
            }
        }

        @Override
        public void onCommand(int session, int command) {
            commands.add(command);
        }

        @Override
        public void onMouse(int session, long sentMicros, byte[] report) {
        }

        @Override
        public void onKeyboard(int session, byte[] report) {
        }

        @Override
        public void onTouchpad(int session, byte[] report) {
        }

        @Override
        public void onText(int session, String text) {
        }

        @Override
        public void onClipboard(int session, String text) {
        }

        @Override
        public void onHeartbeat(int session, long sentMicros) {
        }

        @Override
        public void onCursor(int session, boolean tabletHasCursor) {
            cursor = tabletHasCursor;
            events.add("cursor");
        }

        @Override
        public void onBufferMillis(int session, int millis) {
        }

        @Override
        public void onAcceptEnded() {
            acceptEnded++;
        }
    }

    private static final class Client {
        final SSLSocket socket;
        final InputStream in;
        final OutputStream out;

        Client(SSLSocket socket) throws IOException {
            this.socket = socket;
            this.in = socket.getInputStream();
            this.out = socket.getOutputStream();
        }

        void handshake(byte[] key, byte[] fingerprint) throws IOException {
            byte[] hello = read(37);
            byte[] tabletNonce = Arrays.copyOfRange(hello, 5, 37);
            byte[] macNonce = range(0x40, 0x5F);
            out.write(macNonce);
            out.write(WifiProtocol.macProof(key, tabletNonce, macNonce, fingerprint));
            out.flush();
            byte[] proof = read(32);
            byte[] expected = WifiProtocol.tabletProof(key, tabletNonce, macNonce, fingerprint);
            if (!WifiProtocol.sameProof(expected, proof)) {
                throw new IOException("tablet proof mismatch");
            }
        }

        byte[] read(int size) throws IOException {
            byte[] data = new byte[size];
            int offset = 0;
            while (offset < size) {
                int read = in.read(data, offset, size - offset);
                if (read < 0) {
                    throw new IOException("ended");
                }
                offset += read;
            }
            return data;
        }

        boolean readOrEnd(int size) {
            try {
                byte[] data = new byte[size];
                int read = in.read(data);
                return read < 0;
            } catch (IOException e) {
                return true;
            }
        }

        void close() {
            try {
                socket.close();
            } catch (IOException ignored) {
            }
        }
    }
}
