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
    private static ParcelFileDescriptor descriptor;
    private static FileOutputStream output;

    private AccessoryLink() {
    }

    static void open(Context context, UsbAccessory accessory) {
        ParcelFileDescriptor opened = context.getSystemService(UsbManager.class).openAccessory(accessory);
        if (opened == null) {
            Log.w(TAG, "Could not open the accessory");
            return;
        }
        ParcelFileDescriptor previous;
        synchronized (LOCK) {
            previous = descriptor;
            descriptor = opened;
            output = new FileOutputStream(opened.getFileDescriptor());
        }
        if (previous != null) {
            closeQuietly(previous);
        }
        Log.i(TAG, "Mac connected over USB");
        send(EdgeEvents.MAGIC);
        Thread reader = new Thread(() -> readCommands(opened), "crosspad-accessory");
        reader.setDaemon(true);
        reader.start();
    }

    static void send(byte[] frame) {
        WRITER.execute(() -> {
            FileOutputStream current;
            synchronized (LOCK) {
                current = output;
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

    private static void readCommands(ParcelFileDescriptor opened) {
        try (FileInputStream input = new FileInputStream(opened.getFileDescriptor())) {
            byte[] buffer = new byte[READ_SIZE];
            int read;
            while ((read = input.read(buffer)) > 0) {
                for (int i = 0; i < read; i++) {
                    int command = buffer[i] & 0xFF;
                    if (command == EdgeEvents.COMMAND_HELLO) {
                        send(EdgeEvents.MAGIC);
                    } else {
                        EdgeService.deliverCommand(command);
                    }
                }
            }
        } catch (IOException e) {
            Log.i(TAG, "USB link ended: " + e.getMessage());
        } finally {
            synchronized (LOCK) {
                if (descriptor == opened) {
                    descriptor = null;
                    output = null;
                }
            }
            closeQuietly(opened);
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
