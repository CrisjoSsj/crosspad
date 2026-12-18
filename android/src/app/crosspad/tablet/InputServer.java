package app.crosspad.tablet;

import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.system.ErrnoException;

import java.io.IOException;
import java.io.InputStream;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.locks.LockSupport;

/**
 * Crosspad's input server: the Mac starts it over adb as the shell user
 * ({@code CLASSPATH=<apk> app_process / app.crosspad.tablet.InputServer}). It owns the virtual mouse
 * and replays the Mac's timed mouse reports through a {@link Playout} jitter buffer, so Wi-Fi
 * stalls show as a short glide instead of a jump. It serves one Mac and exits when it disconnects.
 */
public final class InputServer {
    static final String SOCKET_NAME = "crosspad_input";
    private static final byte[] MAGIC = {'P', 'I', 'N', '1'};
    private static final int SHELL_UID = 2000;
    private static final int ROOT_UID = 0;
    private static final long MS = 1_000_000L;
    private static final long CATCH_UP_SPACING = 2 * MS;
    private static final long DELAY_WINDOW = 2_000 * MS;

    /** Same 5-button, wheel and pan relative mouse as scrcpy's, so Android shows its arrow. */
    private static final byte[] MOUSE_DESCRIPTOR = {
        0x05, 0x01, 0x09, 0x02, (byte) 0xA1, 0x01, 0x09, 0x01, (byte) 0xA1, 0x00,
        0x05, 0x09, 0x19, 0x01, 0x29, 0x05, 0x15, 0x00, 0x25, 0x01,
        (byte) 0x95, 0x05, 0x75, 0x01, (byte) 0x81, 0x02, (byte) 0x95, 0x01, 0x75, 0x03, (byte) 0x81, 0x01,
        0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x09, 0x38, 0x15, (byte) 0x81, 0x25, 0x7F,
        0x75, 0x08, (byte) 0x95, 0x03, (byte) 0x81, 0x06,
        0x05, 0x0C, 0x0A, 0x38, 0x02, 0x15, (byte) 0x81, 0x25, 0x7F, 0x75, 0x08, (byte) 0x95, 0x01, (byte) 0x81, 0x06,
        (byte) 0xC0, (byte) 0xC0,
    };

    private static final class Scheduled {
        final long at;
        final byte[] report;

        Scheduled(long at, byte[] report) {
            this.at = at;
            this.report = report;
        }
    }

    /** Every 2 s while moving: where delays come from (network, buffer or thread wake-up). */
    private static final class Stats {
        private static final long WINDOW = 2_000 * MS;
        private long windowStart = System.nanoTime();
        private long frames;
        private long late;
        private long maxLate;
        private long maxWake;
        private long maxGap;
        private long lastArrival = -1;

        synchronized void arrived(long arrival) {
            if (lastArrival >= 0) {
                maxGap = Math.max(maxGap, arrival - lastArrival);
            }
            lastArrival = arrival;
        }

        synchronized void scheduled(long lateness) {
            frames++;
            if (lateness > 0) {
                late++;
                maxLate = Math.max(maxLate, lateness);
            }
        }

        synchronized void woke(long lateness) {
            maxWake = Math.max(maxWake, lateness);
        }

        synchronized void report(long now) {
            if (now - windowStart < WINDOW) {
                return;
            }
            if (frames > 0) {
                System.out.printf("stats frames=%d late=%d maxLate=%.1fms maxWake=%.1fms maxGap=%.1fms%n",
                        frames, late, maxLate / 1e6, maxWake / 1e6, maxGap / 1e6);
            }
            windowStart = now;
            frames = 0;
            late = 0;
            maxLate = 0;
            maxWake = 0;
            maxGap = 0;
        }
    }

    private InputServer() {
    }

    public static void main(String[] args) throws Exception {
        Uhid mouse = new Uhid("Crosspad mouse", 0x18D1, 0x5000, MOUSE_DESCRIPTOR);
        try (LocalServerSocket server = new LocalServerSocket(SOCKET_NAME)) {
            System.out.println("Crosspad input server ready");
            LocalSocket client = server.accept();
            int uid = client.getPeerCredentials().getUid();
            if (uid != SHELL_UID && uid != ROOT_UID) {
                System.err.println("Rejected connection from uid " + uid);
                client.close();
                return;
            }
            client.getOutputStream().write(MAGIC);
            serve(client, mouse);
            client.close();
        } finally {
            mouse.close();
            System.out.println("Crosspad input server stopped");
        }
    }

    private static void serve(LocalSocket client, Uhid mouse) throws IOException {
        LinkedBlockingQueue<Scheduled> queue = new LinkedBlockingQueue<>();
        Stats stats = new Stats();
        Thread player = new Thread(() -> play(queue, mouse, stats), "crosspad-playout");
        player.setDaemon(true);
        player.start();

        InputFrames decoder = new InputFrames();
        Playout playout = new Playout(2 * MS, CATCH_UP_SPACING, DELAY_WINDOW);
        InputStream input = client.getInputStream();
        byte[] buffer = new byte[4096];
        int read;
        while ((read = input.read(buffer)) != -1) {
            long arrival = System.nanoTime();
            stats.arrived(arrival);
            stats.report(arrival);
            for (InputFrames.Frame frame : decoder.feed(buffer, read)) {
                if (frame.type == InputFrames.TYPE_CONFIG) {
                    playout = new Playout(frame.bufferMillis * MS, CATCH_UP_SPACING, DELAY_WINDOW);
                    System.out.println("Jitter buffer " + frame.bufferMillis + " ms");
                } else if (frame.type == InputFrames.TYPE_HEARTBEAT) {
                    playout.observe(frame.sentMicros * 1000, arrival);
                } else {
                    queue.add(new Scheduled(playout.schedule(frame.sentMicros * 1000, arrival), frame.report));
                    stats.scheduled(playout.lastLateness());
                }
            }
        }
    }

    /** Plays reports in order at their scheduled time; times never go backwards, so a FIFO suffices. */
    private static void play(LinkedBlockingQueue<Scheduled> queue, Uhid mouse, Stats stats) {
        try {
            while (true) {
                Scheduled next = queue.take();
                long wait;
                while ((wait = next.at - System.nanoTime()) > 0) {
                    LockSupport.parkNanos(wait);
                }
                stats.woke(System.nanoTime() - next.at);
                mouse.input(next.report);
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (ErrnoException e) {
            System.err.println("Mouse write failed: " + e);
        }
    }
}
