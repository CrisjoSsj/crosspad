package app.crosspad.tablet;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Handler;
import android.util.Log;

import java.io.IOException;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.locks.LockSupport;

import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLServerSocket;

/**
 * Binds Crosspad's Wi-Fi server to the tablet's Wi-Fi addresses and announces it.
 * A failure here is logged and does not touch the USB or adb links.
 */
final class WifiLink {
    private static final String TAG = "CrosspadWifiLink";
    private static final String SERVICE_NAME = "Crosspad";
    private static final String SERVICE_TYPE = "_crosspad-tablet._tcp";
    private static final long MS = 1_000_000L;
    private static final long CATCH_UP_SPACING = 2 * MS;
    private static final long DELAY_WINDOW = 2_000 * MS;
    private static final int DEFAULT_BUFFER_MS = 40;

    interface Host {
        void onCommand(int command);

        byte[] greeting();
    }

    private final Context context;
    private final Handler main;
    private final WifiInput input;
    private final Host host;
    private final ConnectivityManager connectivity;
    private final NsdManager nsd;
    private final WifiRetry retry = new WifiRetry();
    private final Runnable retryBind = this::retryIfStillUp;
    private final SessionGate sessions = new SessionGate();
    /** Without it Wi-Fi power saving holds packets for up to half a second and the cursor stutters. */
    private final WifiManager.WifiLock lowLatency;

    private WifiServer server;
    private List<InetAddress> boundAddresses = List.of();
    private Network wifiNetwork;
    private boolean registered;
    private NsdManager.RegistrationListener announcement;
    private volatile boolean running;
    private Playout playout = new Playout(DEFAULT_BUFFER_MS * MS, CATCH_UP_SPACING, DELAY_WINDOW);
    private final LinkedBlockingQueue<Scheduled> mouseQueue = new LinkedBlockingQueue<>();
    private Thread player;

    private final ConnectivityManager.NetworkCallback networks = new ConnectivityManager.NetworkCallback() {
        @Override
        public void onAvailable(Network network) {
            bind(network);
        }

        @Override
        public void onLinkPropertiesChanged(Network network, LinkProperties properties) {
            bind(network);
        }

        @Override
        public void onLost(Network network) {
            if (network.equals(wifiNetwork)) {
                cancelRetry();
                unbind(false);
            }
        }
    };

    WifiLink(Context context, Handler main, WifiInput input, Host host) {
        this.context = context.getApplicationContext();
        this.main = main;
        this.input = input;
        this.host = host;
        this.connectivity = context.getSystemService(ConnectivityManager.class);
        this.nsd = context.getSystemService(NsdManager.class);
        this.lowLatency = this.context.getSystemService(WifiManager.class)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "crosspad:link");
        lowLatency.setReferenceCounted(false);
    }

    void start() {
        running = true;
        player = new Thread(this::playMouse, "crosspad-wifi-playout");
        player.setDaemon(true);
        player.start();
        NetworkRequest request = new NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build();
        try {
            connectivity.registerNetworkCallback(request, networks);
            registered = true;
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not watch the Wi-Fi network: " + e.getMessage());
        }
    }

    void stop() {
        running = false;
        cancelRetry();
        if (registered) {
            try {
                connectivity.unregisterNetworkCallback(networks);
            } catch (RuntimeException e) {
                Log.w(TAG, "Could not stop watching Wi-Fi");
            }
            registered = false;
        }
        unbind(true);
        updateLatencyMode();
        if (player != null) {
            player.interrupt();
        }
    }

    /** Only while a Mac is linked, because it costs battery; Android applies it with the screen on. */
    private void updateLatencyMode() {
        synchronized (lowLatency) {
            try {
                if (running && sessions.isLinked()) {
                    lowLatency.acquire();
                } else if (lowLatency.isHeld()) {
                    lowLatency.release();
                }
            } catch (RuntimeException e) {
                Log.w(TAG, "Could not change the Wi-Fi latency mode: " + e.getMessage());
            }
        }
    }

    void send(byte[] frame) {
        WifiServer current = server;
        if (current != null) {
            current.send(frame);
        }
    }

    boolean isConnected() {
        WifiServer current = server;
        return current != null && current.isConnected();
    }

    private synchronized void bind(Network network) {
        if (!running) {
            return;
        }
        LinkProperties properties = connectivity.getLinkProperties(network);
        List<InetAddress> addresses = wifiAddresses(properties);
        if (addresses.isEmpty()) {
            return;
        }
        if (server != null && addresses.equals(boundAddresses)) {
            return;
        }
        closeServer(false);
        wifiNetwork = network;
        boundAddresses = addresses;
        try {
            SSLContext ssl = WifiCertificate.sslContext();
            byte[] fingerprint = WifiCertificate.fingerprint();
            server = new WifiServer(
                    () -> openAll(ssl, addresses, properties.getInterfaceName()),
                    new WifiServer.Keys() {
                        @Override
                        public boolean hasKey() {
                            return TabletKeys.hasKey(context);
                        }

                        @Override
                        public byte[] hmac(byte[]... parts) {
                            return TabletKeys.hmac(context, parts);
                        }
                    },
                    fingerprint,
                    new ServerListener());
            server.start();
            announce();
            retry.reset();
            Log.i(TAG, "Wi-Fi link listening");
        } catch (Exception e) {
            Log.w(TAG, "Could not start the Wi-Fi link: " + e.getMessage());
            WifiServer failed = server;
            server = null;
            boundAddresses = List.of();
            if (failed != null) {
                Thread closer = new Thread(failed::stop, "crosspad-wifi-close");
                closer.start();
            }
            scheduleRetry();
        }
    }

    private synchronized void unbind(boolean releaseNow) {
        cancelRetry();
        withdrawAnnouncement();
        closeServer(releaseNow);
        wifiNetwork = null;
        retry.reset();
    }

    private void closeServer(boolean releaseNow) {
        WifiServer current = server;
        server = null;
        boundAddresses = List.of();
        mouseQueue.clear();
        if (current != null) {
            // TLS close_notify is a network write; Android rejects it on the main thread.
            Thread closer = new Thread(current::stop, "crosspad-wifi-close");
            closer.start();
        }
        if (releaseNow) {
            input.onLinkLost();
        } else if (current != null) {
            main.post(input::onLinkLost);
        }
    }

    private void announce() {
        withdrawAnnouncement();
        NsdServiceInfo info = new NsdServiceInfo();
        info.setServiceName(SERVICE_NAME);
        info.setServiceType(SERVICE_TYPE);
        info.setPort(WifiProtocol.PORT);
        NsdManager.RegistrationListener listener = new NsdManager.RegistrationListener() {
            @Override
            public void onServiceRegistered(NsdServiceInfo serviceInfo) {
            }

            @Override
            public void onRegistrationFailed(NsdServiceInfo serviceInfo, int errorCode) {
                Log.w(TAG, "Could not announce the Wi-Fi link");
            }

            @Override
            public void onServiceUnregistered(NsdServiceInfo serviceInfo) {
            }

            @Override
            public void onUnregistrationFailed(NsdServiceInfo serviceInfo, int errorCode) {
            }
        };
        announcement = listener;
        try {
            nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener);
        } catch (RuntimeException e) {
            announcement = null;
            Log.w(TAG, "Could not announce the Wi-Fi link: " + e.getMessage());
        }
    }

    /** Unregister the listener that was passed to registerService, even before the callback. */
    private void withdrawAnnouncement() {
        NsdManager.RegistrationListener listener = announcement;
        announcement = null;
        if (listener == null) {
            return;
        }
        try {
            nsd.unregisterService(listener);
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not withdraw the Wi-Fi announcement");
        }
    }

    private void scheduleRetry() {
        if (!running || wifiNetwork == null) {
            return;
        }
        main.removeCallbacks(retryBind);
        main.postDelayed(retryBind, retry.nextDelayMs());
    }

    private void cancelRetry() {
        main.removeCallbacks(retryBind);
    }

    private void retryIfStillUp() {
        Network network = wifiNetwork;
        if (running && network != null) {
            // Binding opens a listening socket; keep that off the main thread.
            Thread binder = new Thread(() -> bind(network), "crosspad-wifi-bind");
            binder.start();
        }
    }

    private static SSLServerSocket open(SSLContext ssl, InetAddress address) throws IOException {
        SSLServerSocket socket = (SSLServerSocket) ssl.getServerSocketFactory().createServerSocket();
        socket.setReuseAddress(true);
        socket.bind(new InetSocketAddress(address, WifiProtocol.PORT));
        socket.setEnabledProtocols(new String[] {"TLSv1.3"});
        return socket;
    }

    /** The main address must open; without the IPv6 one the link still works on most networks. */
    private static List<SSLServerSocket> openAll(SSLContext ssl, List<InetAddress> addresses, String interfaceName)
            throws IOException {
        List<SSLServerSocket> sockets = new ArrayList<>();
        sockets.add(open(ssl, addresses.get(0)));
        for (InetAddress address : addresses.subList(1, addresses.size())) {
            try {
                // Android gives link-local addresses without their interface, and binding needs it.
                sockets.add(open(ssl, Inet6Address.getByAddress(
                        null, address.getAddress(), NetworkInterface.getByName(interfaceName))));
            } catch (IOException e) {
                Log.w(TAG, "Listening without IPv6: " + e.getClass().getSimpleName());
            }
        }
        return sockets;
    }

    private static List<InetAddress> wifiAddresses(LinkProperties properties) {
        List<InetAddress> available = new ArrayList<>();
        if (properties != null) {
            for (LinkAddress link : properties.getLinkAddresses()) {
                available.add(link.getAddress());
            }
        }
        return WifiAddresses.choose(available);
    }

    private void playMouse() {
        try {
            while (running) {
                Scheduled next = mouseQueue.take();
                long wait;
                while ((wait = next.at - System.nanoTime()) > 0) {
                    LockSupport.parkNanos(wait);
                }
                byte[] report = next.report;
                int session = next.session;
                int visit = next.visit;
                main.post(() -> {
                    if (sessions.acceptsMouse(session, visit)) {
                        input.onMouse(report);
                    }
                });
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    private final class ServerListener implements WifiServer.Listener {
        @Override
        public byte[] greeting() {
            return host.greeting();
        }

        @Override
        public void onLinked(int session) {
            sessions.begin(session);
            updateLatencyMode();
            CrosspadTileService.refresh(context);
        }

        @Override
        public void onLost(int session) {
            sessions.end(session);
            updateLatencyMode();
            mouseQueue.clear();
            main.post(() -> {
                // A newer session may already be live; release only what the lost one held.
                if (sessions.loseInput(session)) {
                    input.onLinkLost();
                }
            });
            CrosspadTileService.refresh(context);
        }

        @Override
        public void onCommand(int session, int command) {
            if (sessions.accepts(session)) {
                host.onCommand(command);
            }
        }

        @Override
        public void onMouse(int session, long sentMicros, byte[] report) {
            if (!sessions.accepts(session)) {
                return;
            }
            long arrival = System.nanoTime();
            mouseQueue.add(new Scheduled(playout.schedule(sentMicros * 1000, arrival),
                    report, session, sessions.visit()));
        }

        @Override
        public void onKeyboard(int session, byte[] report) {
            main.post(() -> {
                if (sessions.accepts(session)) {
                    input.onKeyboard(report);
                }
            });
        }

        @Override
        public void onTouchpad(int session, byte[] report) {
            main.post(() -> {
                if (sessions.accepts(session)) {
                    input.onTouchpad(report);
                }
            });
        }

        @Override
        public void onText(int session, String text) {
            main.post(() -> {
                if (sessions.accepts(session)) {
                    input.onText(text);
                }
            });
        }

        @Override
        public void onClipboard(int session, String text) {
            main.post(() -> {
                if (sessions.accepts(session)) {
                    input.onClipboard(text);
                }
            });
        }

        @Override
        public void onHeartbeat(int session, long sentMicros) {
            if (sessions.accepts(session)) {
                playout.observe(sentMicros * 1000, System.nanoTime());
            }
        }

        @Override
        public void onCursor(int session, boolean tabletHasCursor) {
            if (!sessions.accepts(session)) {
                return;
            }
            if (!tabletHasCursor) {
                sessions.left();
            }
            main.post(() -> {
                if (sessions.accepts(session)) {
                    if (tabletHasCursor && sessions.takeInput(session)) {
                        input.onLinkLost();
                    }
                    input.onCursor(tabletHasCursor);
                }
            });
        }

        @Override
        public void onBufferMillis(int session, int millis) {
            if (!sessions.accepts(session)) {
                return;
            }
            int buffer = millis <= 0 ? DEFAULT_BUFFER_MS : millis;
            playout = new Playout(buffer * MS, CATCH_UP_SPACING, DELAY_WINDOW);
        }

        @Override
        public void onAcceptEnded() {
            main.post(() -> {
                if (!running) {
                    return;
                }
                synchronized (WifiLink.this) {
                    closeServer(false);
                    scheduleRetry();
                }
            });
        }
    }

    private static final class Scheduled {
        final long at;
        final byte[] report;
        final int session;
        final int visit;

        Scheduled(long at, byte[] report, int session, int visit) {
            this.at = at;
            this.report = report;
            this.session = session;
            this.visit = visit;
        }
    }
}
