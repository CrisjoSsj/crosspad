package app.crosspad.tablet;

import android.content.Context;
import android.hardware.usb.UsbAccessory;
import android.hardware.usb.UsbManager;
import android.os.ParcelFileDescriptor;
import android.util.Log;

import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * The Mac's link over the USB accessory (AOA) connection: no adb or developer options needed.
 * Same wire format as {@link EdgeLink}: edge events and the greeting go to the Mac, one-byte
 * commands come back.
 */
final class AccessoryLink {
    private static final String TAG = "CrosspadAccessory";
    /** Accessory reads must offer at least 16 KiB or the USB stack may drop data. */
    private static final int READ_SIZE = 16384;

    private static final Object LOCK = new Object();
    private static final ExecutorService WRITER = Executors.newSingleThreadExecutor();
    private static Context appContext;
    private static ParcelFileDescriptor descriptor;
    private static FileOutputStream output;
    /**
     * The accessory can stay open after the Mac app stops reading. Presence follows hello,
     * goodbye and a new open, not the file descriptor.
     */
    private static boolean macPresent;

    private AccessoryLink() {
    }

    static void open(Context context, UsbAccessory accessory) {
        ParcelFileDescriptor opened = context.getSystemService(UsbManager.class).openAccessory(accessory);
        if (opened == null) {
            Log.w(TAG, "Could not open the accessory");
            return;
        }
        Context app = context.getApplicationContext();
        ParcelFileDescriptor previous;
        synchronized (LOCK) {
            appContext = app;
            previous = descriptor;
            descriptor = opened;
            output = new FileOutputStream(opened.getFileDescriptor());
            macPresent = true;
        }
        if (previous != null) {
            closeQuietly(previous);
        }
        Log.i(TAG, "Mac connected over USB");
        send(Availability.greeting(app));
        CrosspadTileService.refresh(app);
        Thread reader = new Thread(() -> readCommands(app, opened), "crosspad-accessory");
        reader.setDaemon(true);
        reader.start();
    }

    static void send(byte[] frame) {
        synchronized (LOCK) {
            // A write nobody reads can block the writer; skip before the frame is queued.
            if (output == null || !macPresent) {
                return;
            }
        }
        WRITER.execute(() -> {
            FileOutputStream current;
            synchronized (LOCK) {
                current = macPresent ? output : null;
            }
            if (current == null) {
                return;
            }
            try {
                current.write(frame);
            } catch (IOException e) {
                Log.i(TAG, "Mac disconnected: " + e.getMessage());
            }
        });
    }

    static boolean isConnected() {
        synchronized (LOCK) {
            return output != null && macPresent;
        }
    }

    /** Greeting after hello is allowed because the Mac is reading again. */
    private static void markPresent(Context context) {
        boolean changed;
        synchronized (LOCK) {
            changed = !macPresent;
            macPresent = true;
        }
        send(Availability.greeting(context));
        if (changed) {
            CrosspadTileService.refresh(context);
        }
    }

    private static void markAbsent(Context context) {
        boolean changed;
        synchronized (LOCK) {
            changed = macPresent;
            macPresent = false;
        }
        if (changed) {
            CrosspadTileService.refresh(context);
        }
    }

    private static void readCommands(Context context, ParcelFileDescriptor opened) {
        try (FileInputStream input = new FileInputStream(opened.getFileDescriptor())) {
            byte[] buffer = new byte[READ_SIZE];
            int read;
            while ((read = input.read(buffer)) > 0) {
                for (int i = 0; i < read; i++) {
                    int command = buffer[i] & 0xFF;
                    if (command == EdgeEvents.COMMAND_HELLO) {
                        markPresent(context);
                    } else if (command == EdgeEvents.COMMAND_GOODBYE) {
                        markAbsent(context);
                    } else if (ReturnEdge.isStripCommand(command)) {
                        // USB can deliver this while the accessibility service is down.
                        ReturnEdge.applyCommand(context, command);
                    } else {
                        EdgeService.deliverCommand(command);
                    }
                }
            }
        } catch (IOException e) {
            Log.i(TAG, "USB link ended: " + e.getMessage());
        } finally {
            Context refreshContext;
            synchronized (LOCK) {
                if (descriptor == opened) {
                    descriptor = null;
                    output = null;
                    macPresent = false;
                }
                refreshContext = appContext;
            }
            closeQuietly(opened);
            if (refreshContext != null) {
                CrosspadTileService.refresh(refreshContext);
            }
        }
    }

    private static void closeQuietly(ParcelFileDescriptor toClose) {
        try {
            toClose.close();
        } catch (IOException e) {
            Log.w(TAG, "Closing the accessory failed: " + e.getMessage());
        }
    }
}
