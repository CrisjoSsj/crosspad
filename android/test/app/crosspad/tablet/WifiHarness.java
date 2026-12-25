package app.crosspad.tablet;

import java.io.File;
import java.io.InputStream;
import java.net.InetSocketAddress;
import java.nio.file.Files;
import java.security.KeyStore;

import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLServerSocket;

/**
 * Starts the Wi-Fi server on a port given as the only argument, with a fixed test key and
 * certificate, so the Mac client can be tried without a tablet. Stops when stdin ends.
 */
public final class WifiHarness {
    private static final char[] PASSWORD = "test-only".toCharArray();
    private static final byte[] KEY = range(0x00, 0x1F);

    private WifiHarness() {
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 1) {
            System.err.println("usage: WifiHarness <port>");
            System.exit(2);
        }
        int port = Integer.parseInt(args[0]);
        File dir = Files.createTempDirectory("crosspad-wifi-harness").toFile();
        File store = new File(dir, "server.p12");
        generateCertificate(store);
        SSLContext context = serverContext(store);
        byte[] fingerprint = fingerprint(store);
        WifiPointer pointer = new WifiPointer(2560, 1600, 2f, false);
        HarnessListener listener = new HarnessListener(pointer);
        WifiServer server = new WifiServer(
                () -> java.util.List.of(open(context, port)),
                new WifiServer.Keys() {
                    @Override
                    public boolean hasKey() {
                        return true;
                    }

                    @Override
                    public byte[] hmac(byte[]... parts) {
                        return WifiProtocol.hmac(KEY, parts);
                    }
                },
                fingerprint,
                listener);
        listener.server = server;
        server.start();
        System.out.println("listening " + port);
        while (System.in.read() != -1) {
            // Drain stdin until the coordinator closes it.
        }
        server.stop();
        store.delete();
        dir.delete();
    }

    private static void generateCertificate(File store) throws Exception {
        Process process = new ProcessBuilder(
                "keytool", "-genkeypair", "-alias", "crosspad", "-keyalg", "EC",
                "-groupname", "secp256r1", "-keystore", store.getAbsolutePath(),
                "-storetype", "PKCS12", "-storepass", new String(PASSWORD),
                "-keypass", new String(PASSWORD), "-dname", "CN=CrosspadTest",
                "-validity", "2", "-noprompt")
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

    private static SSLServerSocket open(SSLContext context, int port) throws java.io.IOException {
        SSLServerSocket socket = (SSLServerSocket) context.getServerSocketFactory().createServerSocket();
        socket.setReuseAddress(true);
        socket.bind(new InetSocketAddress(port));
        socket.setEnabledProtocols(new String[] {"TLSv1.3"});
        return socket;
    }

    private static byte[] range(int from, int to) {
        byte[] bytes = new byte[to - from + 1];
        for (int i = 0; i < bytes.length; i++) {
            bytes[i] = (byte) (from + i);
        }
        return bytes;
    }

    private static final class HarnessListener implements WifiServer.Listener {
        final WifiPointer pointer;
        WifiServer server;

        HarnessListener(WifiPointer pointer) {
            this.pointer = pointer;
        }

        @Override
        public byte[] greeting() {
            return EdgeEvents.greeting(true);
        }

        @Override
        public void onLinked(int session) {
            System.out.println("linked");
        }

        @Override
        public void onLost(int session) {
            System.out.println("lost");
        }

        @Override
        public void onCommand(int session, int command) {
            System.out.println("command " + command);
            if (command == EdgeEvents.COMMAND_STRIP_LEFT) {
                pointer.setDisplay(2560, 1600, 2f, false);
            } else if (command == EdgeEvents.COMMAND_STRIP_RIGHT) {
                pointer.setDisplay(2560, 1600, 2f, true);
            }
        }

        @Override
        public void onMouse(int session, long sentMicros, byte[] report) {
            int dx = report[1];
            int dy = report[2];
            System.out.println("mouse buttons=" + (report[0] & 0xFF)
                    + " dx=" + dx + " dy=" + dy
                    + " wheel=" + report[3] + " pan=" + report[4]
                    + " t=" + sentMicros);
            for (WifiPointer.Edge edge : pointer.move(dx, dy)) {
                String name = edge.type == EdgeEvents.ENTER ? "enter"
                        : edge.type == EdgeEvents.MOVE ? "move" : "exit";
                System.out.println("edge " + name + " y=" + edge.yFraction);
                if (server != null) {
                    server.send(EdgeEvents.encode(edge.type, edge.yFraction));
                }
            }
        }

        @Override
        public void onKeyboard(int session, byte[] report) {
            System.out.println("keyboard modifiers=" + (report[0] & 0xFF)
                    + " keys=" + (report[2] & 0xFF) + "," + (report[3] & 0xFF));
        }

        @Override
        public void onTouchpad(int session, byte[] report) {
            System.out.println("touchpad contacts=" + (report[15] & 0xFF));
        }

        @Override
        public void onText(int session, String text) {
            System.out.println("text bytes=" + text.length());
        }

        @Override
        public void onClipboard(int session, String text) {
            System.out.println("clipboard bytes=" + text.length());
        }

        @Override
        public void onHeartbeat(int session, long sentMicros) {
            System.out.println("heartbeat t=" + sentMicros);
        }

        @Override
        public void onCursor(int session, boolean tabletHasCursor) {
            System.out.println("cursor " + (tabletHasCursor ? 1 : 0));
        }

        @Override
        public void onBufferMillis(int session, int millis) {
            System.out.println("buffer " + millis);
        }

        @Override
        public void onAcceptEnded() {
            System.out.println("accept ended");
        }
    }
}
