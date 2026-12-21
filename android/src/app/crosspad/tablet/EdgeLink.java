package app.crosspad.tablet;

import android.content.Context;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.os.Process;
import android.util.Log;

import java.io.IOException;
import java.io.InputStream;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Abstract-socket server the Mac reaches through {@code adb forward tcp:N localabstract:crosspad_edge}.
 *
 * <p>Only peers running as the adb shell (or root) are accepted, so other apps on the tablet
 * cannot subscribe to the cursor's edge events.
 */
final class EdgeLink {
    static final String SOCKET_NAME = "crosspad_edge";

    private static final String TAG = "CrosspadEdgeLink";
    private static final int SHELL_UID = 2000;

    interface CommandListener {
        /** Called on the link's reader thread. */
        void onCommand(int command);
    }

    private final Context context;
    private final CommandListener commandListener;
    private final ExecutorService writer = Executors.newSingleThreadExecutor();
    private volatile LocalServerSocket server;
    private volatile LocalSocket client;
    private volatile boolean running;

    EdgeLink(Context context, CommandListener commandListener) {
        this.context = context.getApplicationContext();
        this.commandListener = commandListener;
    }

    void start() throws IOException {
        server = new LocalServerSocket(SOCKET_NAME);
        running = true;
        Thread acceptThread = new Thread(this::acceptLoop, "crosspad-edge-accept");
        acceptThread.setDaemon(true);
        acceptThread.start();
    }

    void send(byte[] frame) {
        writer.execute(() -> {
            LocalSocket current = client;
            if (current == null) {
                return;
            }
            try {
                current.getOutputStream().write(frame);
            } catch (IOException e) {
                Log.w(TAG, "Mac disconnected while sending: " + e.getMessage());
                closeClient(current);
            }
        });
    }

    boolean isConnected() {
        return client != null;
    }

    void stop() {
        running = false;
        LocalSocket current = client;
        if (current != null) {
            closeClient(current);
        }
        LocalServerSocket currentServer = server;
        if (currentServer != null) {
            try {
                currentServer.close();
            } catch (IOException e) {
                Log.w(TAG, "Closing server socket failed: " + e.getMessage());
            }
        }
        writer.shutdownNow();
    }

    private void acceptLoop() {
        while (running) {
            LocalSocket socket;
            try {
                socket = server.accept();
            } catch (IOException e) {
                if (running) {
                    Log.e(TAG, "Accept failed, edge link stopped", e);
                }
                return;
            }
            int uid = peerUid(socket);
            if (uid != SHELL_UID && uid != Process.ROOT_UID) {
                Log.w(TAG, "Rejected connection from uid " + uid);
                closeQuietly(socket);
                continue;
            }
            LocalSocket previous = client;
            client = socket;
            if (previous != null) {
                closeClient(previous);
            }
            Log.i(TAG, "Mac connected");
            send(Availability.greeting(context));
            CrosspadTileService.refresh(context);
            Thread reader = new Thread(() -> readCommands(socket), "crosspad-edge-commands");
            reader.setDaemon(true);
            reader.start();
        }
    }

    private void readCommands(LocalSocket socket) {
        try {
            InputStream input = socket.getInputStream();
            CommandParser parser = new CommandParser(new CommandParser.Listener() {
                @Override
                public void onCommand(int command) {
                    if (command == EdgeEvents.COMMAND_HELLO) {
                        send(Availability.greeting(context));
                    } else if (command != EdgeEvents.COMMAND_GOODBYE) {
                        // The adb socket closing is what drops the link; goodbye is not unknown.
                        commandListener.onCommand(command);
                    }
                }

                @Override
                public void onKey(byte[] key) {
                    // KEY is USB-only. Consume the payload so later commands stay in step.
                    Arrays.fill(key, (byte) 0);
                }

                @Override
                public void onChallenge(byte[] nonce) {
                    send(TabletKeys.answer(context, nonce));
                }
            });
            byte[] buffer = new byte[256];
            int read;
            while ((read = input.read(buffer)) != -1) {
                parser.feed(buffer, 0, read);
            }
        } catch (IOException e) {
            Log.i(TAG, "Command stream ended: " + e.getMessage());
        } finally {
            closeClient(socket);
        }
    }

    /** Returns -1 when the peer cannot be identified, which the caller rejects. */
    private static int peerUid(LocalSocket socket) {
        try {
            return socket.getPeerCredentials().getUid();
        } catch (IOException e) {
            Log.w(TAG, "Could not read peer credentials: " + e.getMessage());
            return -1;
        }
    }

    private void closeClient(LocalSocket socket) {
        boolean ours = client == socket;
        if (ours) {
            client = null;
        }
        closeQuietly(socket);
        if (ours) {
            CrosspadTileService.refresh(context);
        }
    }

    private static void closeQuietly(LocalSocket socket) {
        try {
            socket.close();
        } catch (IOException e) {
            Log.w(TAG, "Closing client socket failed: " + e.getMessage());
        }
    }
}
