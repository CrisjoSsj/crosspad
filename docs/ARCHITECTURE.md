# Architecture

Crosspad has two parts: a macOS menu bar app (`mac/`) and a small Android helper (`android/`). The Mac owns the decisions; the tablet reports where its pointer is and performs gestures.

## The bridge state machine

`mac/Sources/CrosspadCore/Bridge.swift` is pure and fully tested.

| State                  | Meaning                                                                           | Ways out                                                                                             |
| ---------------------- | --------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| `offline`              | No link to the tablet. The Mac has the cursor.                                    | Links up → `local`, or `paused` when the tablet is switched off                                      |
| `local`                | The Mac has the cursor.                                                           | Pointer pushed against the tablet's side → `remote(armed: false)`                                    |
| `remote(armed: false)` | The tablet has the input; its pointer is being parked on the edge facing the Mac. | Pointer leaves the edge strip → `armed`; no exit within 1.5 s, emergency shortcut or lost link → Mac |
| `remote(armed: true)`  | The tablet has the input.                                                         | Pointer touches the return strip → `local` at the same height; emergency shortcut or lost link → Mac |
| `paused`               | Linked, but the person switched Crosspad off in the tablet's quick settings.      | Switched on again → `local`; lost link → `offline`                                                   |
| `off`                  | The person switched sharing off in the Mac menu. No link, no retries.             | Switched on → `offline`, which connects                                                              |

Switching off on either side while the tablet has the input returns the cursor to the Mac first. Switching off on the Mac works from any state.

Two ways back need nothing from the tablet, because its app can die while the cursor is there:

- **Heartbeat** (`LinkHeartbeat`, USB): the Mac says hello every second and the helper greets back. Three seconds of silence is a lost link. Over USB this is the only sign, since the accessory stays open in the tablet's kernel after its app is killed. Over adb the socket closes by itself.
- **Long push** (`ReturnEscape`): pushing towards the return edge for more than the parking distance, with no answer from the strip, gives the cursor back.

Every remote state has a way back to the Mac. If the event tap is disabled by macOS while remote, the cursor is released too.

## Transports

`mac/Sources/Crosspad/TabletConnection.swift` abstracts the ways to reach the tablet: the USB accessory, the helper's own Wi-Fi link and adb.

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

### Crosspad's own Wi-Fi link (no developer options)

The helper listens on TCP port 47812, on the tablet's addresses in its Wi-Fi network only, while its accessibility service runs: the IPv4 one and the link-local IPv6 one, because some routers lose the broadcasts that IPv4 needs to find a device and only IPv6 gets through. It announces `_crosspad-tablet._tcp` with the generic name `Crosspad` and no TXT data. The Mac tries the last address that worked first, with about 1.5 s to become trusted, then up to four announced helpers, and gives the whole search about 8 s. Switching the link off cancels that search, including a handshake still in progress. Android gives an app no virtual mouse without adb, so the helper draws the pointer in an accessibility overlay and turns what it receives into gestures, global actions and text. While a Mac is linked it holds a low latency Wi-Fi lock, because power saving otherwise delays packets by up to half a second.

**Channel.** TLS 1.3. The tablet presents a self-signed P-256 certificate kept in the Android Keystore; the Mac does not ask the system to trust it, and reads its SHA-256 fingerprint (of the DER bytes) for the proofs below. Then, before anything else:

1. Tablet → Mac: `CPW1`, one byte (1 has a key, 0 has none) and a fresh 32-byte tablet nonce. With 0, the tablet closes.
2. Mac → tablet: a fresh 32-byte Mac nonce and `HMAC-SHA256(key, "crosspad-wifi-mac-v1" || tablet nonce || Mac nonce || fingerprint)`.
3. Tablet → Mac, only if that proof is right: `HMAC-SHA256(key, "crosspad-wifi-tablet-v1" || tablet nonce || Mac nonce || fingerprint)`. Otherwise it closes without a word.

The key is the one given over the cable. Both proofs cover the certificate, so somebody in the middle, who needs a certificate of their own, cannot pass them on. Proofs are compared in constant time. The handshake has 5 seconds; at most four unproven connections are open at once, and a newly proven Mac replaces the previous one.

Test vector: key `00…1f`, tablet nonce `20…3f`, Mac nonce `40…5f`, fingerprint `60…7f` give the Mac proof `52c29b0e99da503e5a8743b2afdcab9130a867b687a1c6ed11d324f277afca54` and the tablet proof `5da808cfeb5f57573b86a5cc60c653643cdfd83590c435612e975b2bf88640e0`.

**Tablet → Mac** after the proofs: the helper link protocol below, unchanged, starting with the greeting.

**Mac → tablet**: frames of a type byte, a big-endian `u16` length and that many bytes. An unknown type or a wrong length closes the link.

| Type | Payload | Meaning |
| --- | --- | --- |
| 1 | 1 byte | A `HelperCommand`. `0x40` and `0x41` are refused here |
| 2 | `u64` send time in µs, 5-byte HID mouse report | Pointer motion, wheel and buttons |
| 3 | 8-byte HID keyboard report | Keys that are not typed text, and shortcuts |
| 4 | 17-byte HID touchpad report | Two-finger scrolling |
| 5 | UTF-8, up to 65,535 bytes | Text to type |
| 6 | UTF-8, up to 65,535 bytes | Text for the tablet's clipboard |
| 7 | `u64` send time in µs | Keeps the Wi-Fi radio awake |
| 8 | 1 byte | 1: the tablet has the cursor; 0: it no longer has it |
| 9 | `u16` | Motion buffer in ms |

The Mac says hello every second (`LinkHeartbeat`) and the tablet greets back. Three seconds without a byte ends the link on either side. When the link ends, on frame 8 with 0, and when the tablet is switched off, the helper lifts every finger and key, hides its pointer and gives the on-screen keyboard back.

What this link cannot do, because Android keeps it for adb or a real mouse: hover effects, a true right click (it is a long press), the tablet's clipboard on the Mac, and most keys outside a text field.

## Helper link protocol

The same bytes on both transports (`EdgeEvents.java`, `EdgeEventDecoder.swift`):

- Tablet → Mac: the greeting is the magic `PNT1` and one availability frame; it may be repeated between frames. Every frame has 3 bytes: a type and a big-endian `u16`. Types 1 enter, 2 move and 3 exit the edge strip carry the pointer height as a fraction of the screen. Type 4 is availability: 1 accepts the cursor, 0 switched off on the tablet, 2 switched on but without its accessibility service, so there is no return strip. Type 5 is the answer to a challenge and carries 32 bytes instead of 2; type 6 says the tablet has no key.
- Mac → tablet: one-byte commands (`HelperCommand`): `0x01` hello (greet again; also the heartbeat), `0x02` goodbye (USB only: the Mac stopped using the link, although the accessory stays open), `0x21`/`0x22` next/previous app, `0x23` toggle recent apps, `0x24` home screen, `0x40` key (followed by 32 bytes, accepted only over the USB accessory), `0x41` challenge (followed by a 32-byte nonce), `0x31`/`0x32` put the return strip on the left/right edge.

The Mac app and the helper must be updated together: the Mac waits for the availability frame.

## Choosing the link

`TabletLinkChooser` picks one link from the menu mode: automatic (cable first), cable only or Wi-Fi only. The USB accessory is tried before adb is even run, because starting adb's server takes the cable when USB debugging is on. Over Wi-Fi, a wireless debugging session that is already connected is used first, because it gives a real mouse; otherwise the helper's own link, and only then a known wireless debugging address. A Mac without adb installed just skips the adb steps. `adb tcpip` is never used, since it would send everything typed in the clear.

## Trusting the tablet over Wi-Fi

The helper's own link proves both sides with the same key, as described above. This section is about adb.

adb lets the tablet check the Mac, but not the other way round, and anybody on the network can announce the tablet's name. So the Mac gives the tablet a random 32-byte key over the cable, once, and over Wi-Fi asks it to prove that it has it before starting anything else: `HMAC-SHA256(key, "crosspad-tablet-auth-v1" || nonce)` with a new nonce each time (`TabletAuth`). Without the right proof the Mac does not use that tablet. The Mac keeps the key in the login keychain and the tablet in the Android Keystore. The cable itself is trusted.

## Staying alive on the tablet

While switched on, the helper runs as a foreground service (`KeepAliveService`); switched off, it removes its strips and accepts no input. HyperOS "clean all" kills foreground services too, and then marks the accessibility service as crashed. Only apps locked in recents are spared. If `WRITE_SECURE_SETTINGS` was granted over adb, the helper restores its own accessibility service after a crash or a kill, whichever component wakes the process (`CrosspadApp`): it takes itself out of the enabled list and adds itself back half a second later, because Android ignores the change when both writes arrive together. It uses the permission for nothing else; without it, the person turns it on again.

## Control Center switch

`mac/Controls/` is a WidgetKit extension with one toggle (macOS 26 or later). It is sandboxed and shares no app group, so that it needs no Apple developer account. It talks to the app with Darwin notifications (`SharingSignal`): the app publishes on or off, and the extension asks for one or the other and waits for the app to confirm. Any local process can post those names; all it can do is switch sharing on or off.

macOS may not list a new control until the widget gallery has been opened once.

## Where each device sits

Neither USB nor Wi-Fi says where a device is, so the person places it in the _Ordenar equipos_ window, beside the Mac's displays. `DeviceArrangement` keeps a side and a height for each device, in Mac display coordinates, and says which device is reached when the pointer leaves a display: only one that is drawn beside that display (sharing at least a quarter of the shorter height), so a device placed between two displays is reached from both. With several, the one at that height or the nearest wins. An unplugged display does not change the stored place.

`MacEdge` finds the push: any display edge counts where no other display continues, and the cursor returns to the display it left. `MacCrossing` joins both, and refuses to cross while a mouse button is held, because the Mac would never see it released. The helper puts its return strip on the edge that faces the Mac.

## Sharing with a Windows laptop

The protocol, the pairing and the Windows side are in [windows-client.md](windows-client.md). On the Mac:

- `CursorOwner` lets one device at a time have the Mac's cursor. `AppController` owns the tap, the cursor and the arrangement; each machine is a `SharedDevice` (`TabletDevice`, `PCDevice`).
- `PCLink` owns the TLS connection, the retries and what must outlive a connection: main computer, permission, desktop width, whether the Mac is locked. Each connection gets a new `PCLinkDriver`, a pure type that decides every frame through `PCSession` (cursor), `PCMainControl` (main computer) and `PCPairing`. However the connection ends, the session gives the cursor back and releases what is held.
- `PCController` holds the pairing window, the menu lines and the question before the laptop may control this Mac.

When the laptop is the main one, `MacInputInjector` posts its input as CGEvents. Those events pass through Crosspad's own tap, so the laptop's cursor can go on to the tablet with the Mac as the bridge, and nothing changes on Windows. For that reason ENTERED tells the laptop the width of the Mac's displays plus the tablet, and when the laptop leaves or comes in again, the tablet gives the cursor back first.

A locked Mac, or one showing another person's session, refuses to be controlled. Keys go to Windows as keys (`WindowsKeyboard`), since Windows applies its own layout.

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
