# Architecture

Crosspad has two parts: a macOS menu bar app (`mac/`) and a small Android helper (`android/`). The Mac owns the decisions; the tablet reports where its pointer is and performs gestures.

## The bridge state machine

`mac/Sources/CrosspadCore/Bridge.swift` is pure and fully tested.

| State                  | Meaning                                                                 | Ways out                                                                                                    |
| ---------------------- | ----------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| `offline`              | No link to the tablet. The Mac has the cursor.                          | Links up → `local`                                                                                          |
| `local`                | The Mac has the cursor.                                                 | Pointer pushed against the right edge → `remote(armed: false)`                                              |
| `remote(armed: false)` | The tablet has the input; its pointer is being parked on its left edge. | Pointer leaves the edge strip → `armed`; no exit within 1.5 s, emergency shortcut or lost link → Mac        |
| `remote(armed: true)`  | The tablet has the input.                                               | Pointer touches the tablet's left strip → `local` at the same height; emergency shortcut or lost link → Mac |

Every remote state has a way back to the Mac. If the event tap is disabled by macOS while remote, the cursor is released too.

## Transports

`mac/Sources/Crosspad/TabletConnection.swift` abstracts the two ways to reach the tablet. Crosspad tries USB first and falls back to adb only when no tablet is on USB or adb holds it.

### USB accessory (default, no developer options)

`UsbAccessoryConnection.swift`, using Apple's `IOUSBHost` framework:

1. Find an Android device on USB (`AndroidUSB.isCandidate`: known Android and tablet-chip vendor ids).
2. `ACCESSORY_GET_PROTOCOL` (51) must answer ≥ 2. Send the identification strings (52): manufacturer and model `Crosspad`, version `1`. `ACCESSORY_START` (53).
3. The tablet re-enumerates as `18d1:2d00…2d05`. Open it and register three HID devices with `ACCESSORY_REGISTER_HID` (54) and `ACCESSORY_SET_HID_REPORT_DESC` (56):
   - id 1: relative mouse (5 buttons, wheel, pan), as scrcpy's;
   - id 2: boot keyboard (6-key rollover);
   - id 3: precision touchpad (two contacts) for smooth scrolling.
4. Reports go with `ACCESSORY_SEND_HID_EVENT` (57) control transfers.
5. Interface 0 has two bulk endpoints: the data link with the helper. Android opens `AccessoryActivity` for the accessory (the user ticks _Always_ once).

If the tablet is already in accessory mode but the helper does not answer (its app restarted), Crosspad resets the USB device, at most every 30 s, so Android attaches the accessory again.

### adb (Wi-Fi, developer mode)

`TabletLinks.swift`: three connections over one adb device:

- `EdgeLinkClient`: the helper's edge events through `adb forward … localabstract:crosspad_edge`;
- `ScrcpySession`: the user's scrcpy-server for the HID keyboard, text injection and clipboard;
- `InputSession`: Crosspad's own `InputServer` (run from the helper APK with `app_process`), which owns the mouse and replays timed reports through a jitter buffer (`Playout.java`), with heartbeats to keep the tablet's Wi-Fi radio awake.

## Helper link protocol

The same bytes on both transports (`EdgeEvents.java`, `EdgeEventDecoder.swift`):

- Tablet → Mac: the magic `PNT1`, then 3-byte frames: type (1 enter, 2 move, 3 exit the edge strip) and the pointer height as a big-endian `u16` fraction of the screen.
- Mac → tablet: one-byte commands (`HelperCommand`): `0x01` hello (send `PNT1` again), `0x21`/`0x22` next/previous app, `0x23` toggle recent apps.

## Input translation

- **Motion**: Mac deltas scaled by the chosen pointer speed (`MotionScaler`), since Android accelerates them again.
- **Keys**: macOS key codes to HID usages by physical position, with the ISO swap (`MacKeyMap`). In Mac mode ⌘ is Ctrl for app shortcuts and Mac system shortcuts become the tablet's Meta shortcuts (`HIDKeyboard.hyperOSShortcut`).
- **Scrolling**: trackpad scroll phases move two virtual fingers on the touchpad (`TwoFingerScroll`); macOS momentum is dropped because Android flings by itself. Mouse wheels stay wheels.
- **Gestures**: macOS "DockSwipe" events (CG type 30, private fields 110/123/124/132) become helper commands; they are swallowed so the Mac does not switch spaces meanwhile.

## Clipboard (adb mode)

- Mac → tablet: when the cursor crosses, the latest Mac copy is sent once (`ClipboardSync.textToSend`). Entries that password managers mark as concealed or transient are skipped.
- Tablet → Mac: scrcpy-server reports tablet clipboard changes. They are applied only while the tablet has the cursor or within `ClipboardSync.returnGrace` (2 s) after it comes back, so a tablet app cannot write into the Mac pasteboard while the Mac is in use. A clipboard message longer than scrcpy's limit ends the session.

## Why not…

- **Bluetooth HID**: macOS does not let apps advertise the HID service.
- **A virtual pen with absolute coordinates** (as in leap-scrcpy): many tablets hide the stylus hover pointer.
- **A high-resolution mouse wheel**: Android's mouse path applies the wheel in steps; the touchpad path is smooth.
- **UDP over Wi-Fi**: measured no better than the adb tunnel on a home network; the latency came from the radio sleeping, fixed with heartbeats.
