package app.crosspad.tablet;

import android.app.Activity;
import android.hardware.usb.UsbAccessory;
import android.hardware.usb.UsbManager;
import android.os.Bundle;

/** Opened by Android when the Mac connects as the "Crosspad" USB accessory; hands it over and closes. */
public final class AccessoryActivity extends Activity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        UsbAccessory accessory = getIntent().getParcelableExtra(UsbManager.EXTRA_ACCESSORY, UsbAccessory.class);
        if (accessory != null) {
            AccessoryLink.open(this, accessory);
        }
        finish();
    }
}
