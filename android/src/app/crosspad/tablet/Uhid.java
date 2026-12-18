package app.crosspad.tablet;

import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;

import java.io.Closeable;
import java.io.FileDescriptor;
import java.io.InterruptedIOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

/**
 * A virtual HID device through the kernel's /dev/uhid (linux/uhid.h, little-endian structs).
 * Unlike scrcpy-server, it answers the kernel's feature-report requests, which input
 * features such as touchpads and high-resolution wheels need.
 */
final class Uhid implements Closeable {
    private static final int UHID_DESTROY = 1;
    private static final int UHID_GET_REPORT = 9;
    private static final int UHID_GET_REPORT_REPLY = 10;
    private static final int UHID_CREATE2 = 11;
    private static final int UHID_INPUT2 = 12;
    private static final int UHID_SET_REPORT = 13;
    private static final int UHID_SET_REPORT_REPLY = 14;
    private static final int EVENT_SIZE = 4380;
    private static final int BUS_VIRTUAL = 6;
    /** name[128], phys[64] and uniq[64] precede the create2 numeric fields. */
    private static final int CREATE2_STRINGS = 128 + 64 + 64;

    private final FileDescriptor fd;
    private final Object writeLock = new Object();

    Uhid(String name, int vendor, int product, byte[] descriptor) throws ErrnoException {
        fd = Os.open("/dev/uhid", OsConstants.O_RDWR, 0);
        ByteBuffer create = ByteBuffer.allocate(4 + CREATE2_STRINGS + 2 + 2 + 4 * 4 + descriptor.length)
                .order(ByteOrder.LITTLE_ENDIAN);
        create.putInt(UHID_CREATE2);
        byte[] nameBytes = name.getBytes(StandardCharsets.UTF_8);
        create.put(nameBytes, 0, Math.min(nameBytes.length, 127));
        create.position(4 + CREATE2_STRINGS);
        create.putShort((short) descriptor.length).putShort((short) BUS_VIRTUAL)
                .putInt(vendor).putInt(product).putInt(0).putInt(0);
        create.put(descriptor);
        write(create.array());
        Thread requests = new Thread(this::answerRequests, "crosspad-uhid-requests");
        requests.setDaemon(true);
        requests.start();
    }

    void input(byte[] report) throws ErrnoException {
        ByteBuffer input = ByteBuffer.allocate(4 + 2 + report.length).order(ByteOrder.LITTLE_ENDIAN);
        input.putInt(UHID_INPUT2).putShort((short) report.length).put(report);
        write(input.array());
    }

    @Override
    public void close() {
        try {
            write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(UHID_DESTROY).array());
        } catch (ErrnoException e) {
            System.err.println("uhid destroy failed: " + e);
        }
        try {
            Os.close(fd);
        } catch (ErrnoException e) {
            System.err.println("uhid close failed: " + e);
        }
    }

    /** Feature requests get an empty success answer; without it the kernel waits 5 s per request. */
    private void answerRequests() {
        byte[] buffer = new byte[EVENT_SIZE];
        try {
            while (true) {
                int read = Os.read(fd, buffer, 0, buffer.length);
                if (read < 8) {
                    return;
                }
                ByteBuffer event = ByteBuffer.wrap(buffer, 0, read).order(ByteOrder.LITTLE_ENDIAN);
                int type = event.getInt();
                int id = event.getInt();
                if (type == UHID_GET_REPORT) {
                    write(ByteBuffer.allocate(4 + 4 + 2 + 2).order(ByteOrder.LITTLE_ENDIAN)
                            .putInt(UHID_GET_REPORT_REPLY).putInt(id).putShort((short) 0).putShort((short) 0).array());
                } else if (type == UHID_SET_REPORT) {
                    write(ByteBuffer.allocate(4 + 4 + 2).order(ByteOrder.LITTLE_ENDIAN)
                            .putInt(UHID_SET_REPORT_REPLY).putInt(id).putShort((short) 0).array());
                }
            }
        } catch (ErrnoException | InterruptedIOException e) {
            // The device was closed.
        }
    }

    private void write(byte[] data) throws ErrnoException {
        synchronized (writeLock) {
            try {
                Os.write(fd, data, 0, data.length);
            } catch (InterruptedIOException e) {
                throw new ErrnoException("write", OsConstants.EINTR);
            }
        }
    }
}
