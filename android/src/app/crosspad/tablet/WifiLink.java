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
import android.os.Handler;
import android.util.Log;

import java.io.IOException;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.locks.LockSupport;

import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLServerSocket;

/**
 * Binds Crosspad's Wi-Fi server to the tablet's Wi-Fi address and announces it.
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

    private WifiServer server;
    private InetAddress boundAddress;
    private Network wifiNetwork;
    private boolean registered;
    private boolean nsdRegistered;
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
                unbind();
            }
        }
    };

    private final NsdManager.RegistrationListener registration = new NsdManager.RegistrationListener() {
        @Override
        public void onServiceRegistered(NsdServiceInfo serviceInfo) {
            nsdRegistered = true;
        }

        @Override
        public void onRegistrationFailed(NsdServiceInfo serviceInfo, int errorCode) {
            nsdRegistered = false;
            Log.w(TAG, "Could not announce the Wi-Fi link");
        }

        @Override
        public void onServiceUnregistered(NsdServiceInfo serviceInfo) {
            nsdRegistered = false;
        }

        @Override
        public void onUnregistrationFailed(NsdServiceInfo serviceInfo, int errorCode) {
            nsdRegistered = false;
        }
    };

    WifiLink(Context context, Handler main, WifiInput input, Host host) {
        this.context = context.getApplicationContext();
        this.main = main;
        this.input = input;
        this.host = host;
        this.connectivity = context.getSystemService(ConnectivityManager.class);
        this.nsd = context.getSystemService(NsdManager.class);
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
        if (registered) {
            try {
                connectivity.unregisterNetworkCallback(networks);
            } catch (RuntimeException e) {
                Log.w(TAG, "Could not stop watching Wi-Fi");
            }
            registered = false;
        }
        unbind();
        if (player != null) {
            player.interrupt();
        }
        main.post(input::onLinkLost);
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
        InetAddress address = wifiAddress(properties);
        if (address == null) {
            return;
        }
        if (server != null && address.equals(boundAddress)) {
            return;
        }
        unbind();
        wifiNetwork = network;
        boundAddress = address;
        try {
            SSLContext ssl = WifiCertificate.sslContext();
            byte[] fingerprint = WifiCertificate.fingerprint();
            server = new WifiServer(
                    () -> open(ssl, address),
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
            Log.i(TAG, "Wi-Fi link listening");
        } catch (Exception e) {
            Log.w(TAG, "Could not start the Wi-Fi link: " + e.getMessage());
            unbind();
        }
    }

    private synchronized void unbind() {
        if (nsdRegistered) {
            try {
                nsd.unregisterService(registration);
            } catch (RuntimeException e) {
                Log.w(TAG, "Could not withdraw the Wi-Fi announcement");
            }
            nsdRegistered = false;
        }
        WifiServer current = server;
        server = null;
        boundAddress = null;
        wifiNetwork = null;
        if (current != null) {
            current.stop();
        }
        mouseQueue.clear();
        main.post(input::onLinkLost);
    }

    private void announce() {
        NsdServiceInfo info = new NsdServiceInfo();
        info.setServiceName(SERVICE_NAME);
        info.setServiceType(SERVICE_TYPE);
        info.setPort(WifiProtocol.PORT);
        try {
            nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, registration);
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not announce the Wi-Fi link: " + e.getMessage());
        }
    }

    private SSLServerSocket open(SSLContext ssl, InetAddress address) throws IOException {
        SSLServerSocket socket = (SSLServerSocket) ssl.getServerSocketFactory().createServerSocket();
        socket.setReuseAddress(true);
        socket.bind(new InetSocketAddress(address, WifiProtocol.PORT));
        socket.setEnabledProtocols(new String[] {"TLSv1.3"});
        return socket;
    }

    private static InetAddress wifiAddress(LinkProperties properties) {
        if (properties == null) {
            return null;
        }
        InetAddress ipv6 = null;
        for (LinkAddress link : properties.getLinkAddresses()) {
            InetAddress address = link.getAddress();
            if (address.isLoopbackAddress() || address.isAnyLocalAddress() || address.isLinkLocalAddress()) {
                continue;
            }
            if (address instanceof Inet4Address) {
                return address;
            }
            if (ipv6 == null) {
                ipv6 = address;
            }
        }
        return ipv6;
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
                main.post(() -> input.onMouse(report));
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
        public void onLinked() {
            CrosspadTileService.refresh(context);
        }

        @Override
        public void onLost() {
            mouseQueue.clear();
            main.post(input::onLinkLost);
            CrosspadTileService.refresh(context);
        }

        @Override
        public void onCommand(int command) {
            host.onCommand(command);
        }

        @Override
        public void onMouse(long sentMicros, byte[] report) {
            long arrival = System.nanoTime();
            mouseQueue.add(new Scheduled(playout.schedule(sentMicros * 1000, arrival), report));
        }

        @Override
        public void onKeyboard(byte[] report) {
            main.post(() -> input.onKeyboard(report));
        }

        @Override
        public void onTouchpad(byte[] report) {
            main.post(() -> input.onTouchpad(report));
        }

        @Override
        public void onText(String text) {
            main.post(() -> input.onText(text));
        }

        @Override
        public void onClipboard(String text) {
            main.post(() -> input.onClipboard(text));
        }

        @Override
        public void onHeartbeat(long sentMicros) {
            playout.observe(sentMicros * 1000, System.nanoTime());
        }

        @Override
        public void onCursor(boolean tabletHasCursor) {
            main.post(() -> input.onCursor(tabletHasCursor));
        }

        @Override
        public void onBufferMillis(int millis) {
            int buffer = millis <= 0 ? DEFAULT_BUFFER_MS : millis;
            playout = new Playout(buffer * MS, CATCH_UP_SPACING, DELAY_WINDOW);
        }
    }

    private static final class Scheduled {
        final long at;
        final byte[] report;

        Scheduled(long at, byte[] report) {
            this.at = at;
            this.report = report;
        }
    }
}
