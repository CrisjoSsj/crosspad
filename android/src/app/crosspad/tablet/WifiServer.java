package app.crosspad.tablet;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.concurrent.ConcurrentLinkedQueue;

import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;

/**
 * TLS server for Crosspad's Wi-Fi link. Android types stay outside: the caller supplies the
 * listening sockets, the HMAC prover, the certificate fingerprint and the frame listener.
 */
final class WifiServer {
    interface Sockets {
        /** One listening socket for each address; at least one. */
        List<? extends ServerSocket> open() throws IOException;
    }

    interface Keys {
        boolean hasKey();

        /** HMAC-SHA256 of the concatenated parts, or null when the tablet has no key. */
        byte[] hmac(byte[]... parts);
    }

    interface Listener {
        byte[] greeting();

        void onLinked(int session);

        void onLost(int session);

        void onCommand(int session, int command);

        void onMouse(int session, long sentMicros, byte[] report);

        void onKeyboard(int session, byte[] report);

        void onTouchpad(int session, byte[] report);

        void onText(int session, String text);

        void onClipboard(int session, String text);

        void onHeartbeat(int session, long sentMicros);

        void onCursor(int session, boolean tabletHasCursor);

        void onBufferMillis(int session, int millis);

        /** The accept loop ended while the server was still supposed to be running. */
        void onAcceptEnded();
    }

    private final Sockets sockets;
    private final Keys keys;
    private final byte[] fingerprint;
    private final Listener listener;
    private final int handshakeMs;
    private final int silenceMs;
    private final SecureRandom random = new SecureRandom();
    private final Object gate = new Object();

    private volatile boolean running;
    private List<ServerSocket> listening = List.of();
    private Session proven;
    private int sessionSeq;
    private final List<Session> unproven = new ArrayList<>();
    private final List<Thread> acceptThreads = new ArrayList<>();
    private Thread watchThread;

    WifiServer(Sockets sockets, Keys keys, byte[] fingerprint, Listener listener) {
        this(sockets, keys, fingerprint, listener, WifiProtocol.HANDSHAKE_MS, WifiProtocol.SILENCE_MS);
    }

    WifiServer(Sockets sockets, Keys keys, byte[] fingerprint, Listener listener,
            int handshakeMs, int silenceMs) {
        this.sockets = sockets;
        this.keys = keys;
        this.fingerprint = fingerprint.clone();
        this.listener = listener;
        this.handshakeMs = handshakeMs;
        this.silenceMs = silenceMs;
    }

    void start() throws IOException {
        List<ServerSocket> opened = List.copyOf(sockets.open());
        synchronized (gate) {
            if (running) {
                opened.forEach(WifiServer::closeQuietly);
                return;
            }
            listening = opened;
            running = true;
            for (ServerSocket socket : opened) {
                Thread accept = new Thread(() -> acceptLoop(socket), "crosspad-wifi-accept");
                accept.setDaemon(true);
                acceptThreads.add(accept);
                accept.start();
            }
        }
        watchThread = new Thread(this::watchLoop, "crosspad-wifi-watch");
        watchThread.setDaemon(true);
        watchThread.start();
    }

    void send(byte[] frame) {
        Session current;
        synchronized (gate) {
            current = proven;
        }
        if (current != null) {
            current.enqueue(frame);
        }
    }

    boolean isConnected() {
        synchronized (gate) {
            return proven != null && proven.alive;
        }
    }

    void stop() {
        List<ServerSocket> sockets;
        List<Thread> accepting;
        List<Session> closing = new ArrayList<>();
        int lostId = 0;
        synchronized (gate) {
            running = false;
            sockets = listening;
            listening = List.of();
            accepting = List.copyOf(acceptThreads);
            acceptThreads.clear();
            if (proven != null) {
                lostId = proven.id;
                closing.add(proven);
                proven = null;
            }
            closing.addAll(unproven);
            unproven.clear();
        }
        sockets.forEach(WifiServer::closeQuietly);
        for (Session session : closing) {
            session.close();
        }
        if (lostId != 0) {
            listener.onLost(lostId);
        }
        accepting.forEach(Thread::interrupt);
        if (watchThread != null) {
            watchThread.interrupt();
        }
    }

    private void acceptLoop(ServerSocket listening) {
        while (running) {
            Socket socket;
            try {
                socket = listening.accept();
            } catch (IOException e) {
                if (running) {
                    listener.onAcceptEnded();
                }
                return;
            }
            Session session = new Session(socket);
            boolean accepted;
            synchronized (gate) {
                accepted = running && unproven.size() < WifiProtocol.MAX_UNPROVEN;
                if (accepted) {
                    unproven.add(session);
                }
            }
            if (!accepted) {
                session.close();
                continue;
            }
            Thread handshake = new Thread(() -> handshake(session), "crosspad-wifi-handshake");
            handshake.setDaemon(true);
            handshake.start();
        }
    }

    private void handshake(Session session) {
        try {
            session.socket.setSoTimeout(handshakeMs);
            if (session.socket instanceof SSLSocket) {
                ((SSLSocket) session.socket).startHandshake();
            }
            byte[] tabletNonce = WifiProtocol.nonce(random);
            boolean hasKey = keys.hasKey();
            session.writeNow(WifiProtocol.hello(hasKey, tabletNonce));
            if (!hasKey) {
                session.close();
                dropUnproven(session);
                return;
            }
            byte[] macNonce = readFully(session.input, WifiProtocol.NONCE_SIZE);
            byte[] macProof = readFully(session.input, WifiProtocol.PROOF_SIZE);
            byte[] expected = keys.hmac(WifiProtocol.MAC_CONTEXT, tabletNonce, macNonce, fingerprint);
            if (!WifiProtocol.sameProof(expected, macProof)) {
                session.close();
                dropUnproven(session);
                return;
            }
            byte[] tabletProof = keys.hmac(WifiProtocol.TABLET_CONTEXT, tabletNonce, macNonce, fingerprint);
            session.writeNow(tabletProof);
            // Greeting first: send() must not see this session until PNT1 is on the wire.
            session.writeNow(listener.greeting());
            session.socket.setSoTimeout(0);
            if (!becomeProven(session)) {
                session.close();
                return;
            }
            listener.onLinked(session.id);
            readFrames(session);
        } catch (IOException e) {
            closeFailedHandshake(session);
        } catch (RuntimeException e) {
            // Keystore code can throw ProviderException; that must not kill the accessibility service.
            System.err.println("Wi-Fi handshake failed: " + e.getClass().getName());
            closeFailedHandshake(session);
        }
    }

    private void closeFailedHandshake(Session session) {
        session.close();
        dropUnproven(session);
        lose(session);
    }

    /** @return false when stop already ran; the caller then closes the session. */
    private boolean becomeProven(Session session) {
        Session previous;
        synchronized (gate) {
            unproven.remove(session);
            if (!running) {
                return false;
            }
            previous = proven;
            proven = session;
            session.id = ++sessionSeq;
            session.alive = true;
            session.lastHeard = System.nanoTime();
        }
        session.startWriter();
        if (previous != null && previous != session) {
            previous.close();
            listener.onLost(previous.id);
        }
        return true;
    }

    private void readFrames(Session session) throws IOException {
        WifiFrames decoder = new WifiFrames();
        byte[] buffer = new byte[4096];
        int read;
        while (session.alive && (read = session.input.read(buffer)) != -1) {
            session.lastHeard = System.nanoTime();
            List<WifiFrames.Frame> frames;
            try {
                frames = decoder.feed(buffer, 0, read);
            } catch (IOException e) {
                session.close();
                lose(session);
                return;
            }
            for (WifiFrames.Frame frame : frames) {
                dispatch(session, frame);
            }
        }
        session.close();
        lose(session);
    }

    private void dispatch(Session session, WifiFrames.Frame frame) throws IOException {
        synchronized (gate) {
            if (!running || proven != session || !session.alive) {
                return;
            }
            switch (frame.type) {
                case WifiFrames.TYPE_COMMAND:
                    int command = frame.payload[0] & 0xFF;
                    if (command == EdgeEvents.COMMAND_HELLO) {
                        session.enqueue(listener.greeting());
                    } else {
                        listener.onCommand(session.id, command);
                    }
                    break;
                case WifiFrames.TYPE_MOUSE:
                    listener.onMouse(session.id, frame.sentMicros, slice(frame.payload, 8, 13));
                    break;
                case WifiFrames.TYPE_KEYBOARD:
                    listener.onKeyboard(session.id, frame.payload);
                    break;
                case WifiFrames.TYPE_TOUCHPAD:
                    listener.onTouchpad(session.id, frame.payload);
                    break;
                case WifiFrames.TYPE_TEXT:
                    listener.onText(session.id, WifiFrames.utf8(frame.payload));
                    break;
                case WifiFrames.TYPE_CLIPBOARD:
                    listener.onClipboard(session.id, WifiFrames.utf8(frame.payload));
                    break;
                case WifiFrames.TYPE_HEARTBEAT:
                    listener.onHeartbeat(session.id, frame.sentMicros);
                    break;
                case WifiFrames.TYPE_CURSOR:
                    listener.onCursor(session.id, frame.payload[0] == 1);
                    break;
                case WifiFrames.TYPE_BUFFER:
                    listener.onBufferMillis(session.id, frame.bufferMillis);
                    break;
                default:
                    break;
            }
        }
    }

    private void lose(Session session) {
        boolean ours;
        int id;
        synchronized (gate) {
            ours = proven == session;
            id = session.id;
            if (ours) {
                proven = null;
            }
        }
        if (ours) {
            listener.onLost(id);
        }
    }

    private void dropUnproven(Session session) {
        synchronized (gate) {
            unproven.remove(session);
        }
    }

    private void watchLoop() {
        while (running) {
            long now = System.nanoTime();
            Session silent = null;
            List<Session> expired = new ArrayList<>();
            synchronized (gate) {
                Session current = proven;
                if (current != null && current.alive
                        && now - current.lastHeard > silenceMs * 1_000_000L) {
                    silent = current;
                }
                Iterator<Session> iterator = unproven.iterator();
                while (iterator.hasNext()) {
                    Session session = iterator.next();
                    if (!session.alive || now - session.started > handshakeMs * 1_000_000L) {
                        expired.add(session);
                        iterator.remove();
                    }
                }
            }
            if (silent != null) {
                silent.close();
                lose(silent);
            }
            for (Session session : expired) {
                session.close();
            }
            try {
                Thread.sleep(50);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return;
            }
        }
    }

    private static byte[] readFully(InputStream input, int size) throws IOException {
        byte[] data = new byte[size];
        int offset = 0;
        while (offset < size) {
            int read = input.read(data, offset, size - offset);
            if (read < 0) {
                throw new IOException("Handshake ended early");
            }
            offset += read;
        }
        return data;
    }

    private static byte[] slice(byte[] payload, int from, int to) {
        byte[] out = new byte[to - from];
        System.arraycopy(payload, from, out, 0, out.length);
        return out;
    }

    private static void closeQuietly(ServerSocket socket) {
        try {
            socket.close();
        } catch (IOException ignored) {
            // Stopping: the accept loop is meant to end.
        }
    }

    private static final class Session {
        final Socket socket;
        final InputStream input;
        final OutputStream output;
        final long started = System.nanoTime();
        final ConcurrentLinkedQueue<byte[]> writes = new ConcurrentLinkedQueue<>();
        volatile boolean alive = true;
        volatile long lastHeard = started;
        int id;
        Thread writer;

        Session(Socket socket) {
            this.socket = socket;
            InputStream in;
            OutputStream out;
            try {
                in = socket.getInputStream();
                out = socket.getOutputStream();
            } catch (IOException e) {
                in = new InputStream() {
                    @Override
                    public int read() {
                        return -1;
                    }
                };
                out = new OutputStream() {
                    @Override
                    public void write(int b) {
                    }
                };
                alive = false;
            }
            this.input = in;
            this.output = out;
        }

        void startWriter() {
            writer = new Thread(this::writeLoop, "crosspad-wifi-write");
            writer.setDaemon(true);
            writer.start();
        }

        void enqueue(byte[] frame) {
            if (!alive) {
                return;
            }
            writes.add(frame);
            synchronized (writes) {
                writes.notifyAll();
            }
        }

        void writeNow(byte[] frame) throws IOException {
            synchronized (output) {
                output.write(frame);
                output.flush();
            }
        }

        private void writeLoop() {
            try {
                while (alive) {
                    byte[] frame = writes.poll();
                    if (frame == null) {
                        synchronized (writes) {
                            if (writes.isEmpty() && alive) {
                                writes.wait(200);
                            }
                        }
                        continue;
                    }
                    writeNow(frame);
                }
            } catch (IOException | InterruptedException e) {
                close();
            }
        }

        void close() {
            alive = false;
            synchronized (writes) {
                writes.notifyAll();
            }
            try {
                socket.close();
            } catch (IOException ignored) {
                // The peer already left.
            }
        }
    }
}
