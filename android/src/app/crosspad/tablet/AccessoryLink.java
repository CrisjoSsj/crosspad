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
     * The accessory can stay open while the Mac app is closed. Presence follows hello and
     * goodbye, not the file descriptor; the Mac always says hello when it connects.
     */
    private static boolean macPresent;
    /** Tile listen and service start can both try to reopen the same attached accessory. */
    private static boolean opening;

    private AccessoryLink() {
    }

    /**
     * After HyperOS kills the helper the accessory can still be attached. Reopening it with
     * the permission the user already granted brings the USB link back without the cable.
     */
    static void reopenAttached(Context context) {
        synchronized (LOCK) {
            if (output != null || opening) {
                return;
            }
            opening = true;
        }
        try {
            UsbManager usb = context.getSystemService(UsbManager.class);
            UsbAccessory[] attached = usb.getAccessoryList();
            if (attached == null) {
                return;
            }
            for (UsbAccessory accessory : attached) {
                if (isCrosspad(accessory) && usb.hasPermission(accessory)) {
                    open(context, accessory);
                    return;
                }
            }
        } finally {
            synchronized (LOCK) {
                opening = false;
            }
        }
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
            macPresent = false;
        }
        if (previous != null) {
            closeQuietly(previous);
        }
        Log.i(TAG, "USB accessory open; waiting for the Mac's hello");
        KeepAliveService.sync(app);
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
            CommandParser parser = new CommandParser(new CommandParser.Listener() {
                @Override
                public void onCommand(int command) {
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

                @Override
                public void onKey(byte[] key) {
                    TabletKeys.replace(context, key);
                }

                @Override
                public void onChallenge(byte[] nonce) {
                    // Identity, not availability: answer even when sharing is off.
                    send(TabletKeys.answer(context, nonce));
                }
            });
            int read;
            while ((read = input.read(buffer)) > 0) {
                parser.feed(buffer, 0, read);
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

    private static boolean isCrosspad(UsbAccessory accessory) {
        return "Crosspad".equals(accessory.getManufacturer())
                && "Crosspad".equals(accessory.getModel());
    }

    private static void closeQuietly(ParcelFileDescriptor toClose) {
        try {
            toClose.close();
        } catch (IOException e) {
            Log.w(TAG, "Closing the accessory failed: " + e.getMessage());
        }
    }
}
