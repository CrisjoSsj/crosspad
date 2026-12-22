# Crosspad — Universal Control for Android tablets

**Use your Mac's mouse, trackpad and keyboard on your Android tablet. Push the cursor past the edge of your Mac's screen and it appears on the tablet; push it back and it returns. One cable, no root, no developer options.**

[![CI](https://github.com/CrisjoSsj/crosspad/actions/workflows/ci.yml/badge.svg)](https://github.com/CrisjoSsj/crosspad/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black)
![Android 11+](https://img.shields.io/badge/Android-11%2B-3DDC84)

**Cross** the edge, land on your **pad**. Apple's Universal Control only works between Macs and iPads; Crosspad brings the same feeling to Android tablets. It relies on standard Android features (USB accessory mode and accessibility), so it should work on most tablets; it has been tested on the devices listed under [Tested on](#tested-on).

[Español más abajo](#español)

## What it does

|                                   |                                                                                                                                                                      |
| --------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 🖱️ **Edge crossing**              | Push the pointer against the edge of your Mac where the tablet sits, left or right, and it continues on the tablet. Push it back and it returns at the same height. |
| ⏯️ **On and off**                 | Switch sharing off from the Mac menu bar, from Control Center (macOS 26 or later) or from a tile in the tablet's quick settings. If the tablet has the cursor, it goes back to the Mac. |
| ⌨️ **One keyboard**               | Type on the tablet with the Mac keyboard. Mac shortcuts keep their meaning: ⌘C/⌘V/⌘Z/⌘A, ⌘Tab for recent apps, ⌘H for home, ⌘Q to close the app.                     |
| 🫳 **Smooth scrolling**           | Two-finger scrolling on the trackpad drives a virtual touchpad, so Android scrolls smoothly with its own inertia (a mouse wheel would scroll in steps).              |
| 👆 **Trackpad gestures**          | Three fingers left/right switch apps, three fingers up shows all apps, three fingers down goes home, resting the pointer on the bottom edge shows the dock.                                        |
| 🔌 **No developer options**       | Uses the Android Open Accessory (AOA v2) protocol over USB: the Mac appears to the tablet as a real USB mouse, keyboard and touchpad.                                |
| 🛟 **Always gives your Mac back** | If the cable is unplugged or the tablet app stops answering, the cursor returns to the Mac within about 3 seconds. Pushing the mouse firmly towards the Mac also works. <kbd>Control</kbd>+<kbd>Option</kbd>+<kbd>Esc</kbd> also brings it back. |

## How Crosspad compares

| | Moves your cursor across screens | Mac → Android | No developer options | Smooth trackpad scrolling | Mac shortcuts on the tablet |
|---|:-:|:-:|:-:|:-:|:-:|
| Apple Universal Control | ✅ | ❌ iPad only | ✅ | ✅ | ✅ |
| Deskflow, Synergy, Input Leap, Barrier | ✅ | ❌ computers only | — | — | — |
| InputShare | ✅ | ❌ Windows only | ❌ needs adb | ❌ | ❌ |
| leap-scrcpy (Deskflow client) | ✅ | ⚠️ early, mouse only | ❌ needs adb | ❌ | ❌ |
| scrcpy `--otg` | ❌ click a window | ✅ | ✅ | ❌ | ❌ |
| Tablet screen extension apps | ✅ (Mac screen on the tablet) | ⚠️ vendor-specific | ✅ | ✅ | — |
| **Crosspad** | ✅ | ✅ | ✅ | ✅ virtual touchpad | ✅ |

Crosspad stands on ideas from several of them: Universal Control's push-through-the-edge feel, InputShare's edge strip that reports the tablet pointer, scrcpy's HID devices, and Deskflow's way of hiding the Mac cursor. What it adds is doing it from a Mac, over USB with no developer options, with a virtual touchpad for scrolling and with Mac shortcuts translated for Android.

## How it works

```mermaid
flowchart LR
    subgraph Mac["Crosspad.app (menu bar)"]
        Tap["Event tap<br/>(edge, mouse, keys, gestures)"] --> Bridge["Bridge state machine"]
    end
    subgraph Tablet["Android tablet"]
        HID["Kernel HID devices<br/>mouse · keyboard · touchpad"]
        Helper["Crosspad helper app<br/>(edge strips, gestures)"]
    end
    Bridge -- "AOA HID reports (USB control)" --> HID
    Bridge <-- "accessory data link (USB bulk)" --> Helper
```

- **Mac app** (`mac/`, Swift): watches the edge next to the tablet, freezes and hides the Mac cursor while the tablet has it, and forwards input. It talks to the tablet with Apple's `IOUSBHost` framework only.
- **Tablet helper** (`android/`, Java, ~20 KB): a 1-pixel strip on the edge next to the Mac tells it when the pointer returns; it also performs gestures (dock, recent apps, app switching) through an accessibility service. It reads no screen content.
- **Wi-Fi** with no developer options: after connecting once by cable, so that each side can recognise the other, the helper app accepts your Mac over an encrypted connection on the local network. Android gives an app no real mouse, so the helper draws the pointer and turns what it receives into touches and text; see the [limitations](#limitations-honest-list).
- **Developer Wi-Fi mode**: if wireless debugging is already on and connected, Crosspad uses it instead, with [scrcpy](https://github.com/Genymobile/scrcpy)'s server, because it provides a real mouse and keyboard.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the protocols and design decisions.

## Requirements

- A Mac with macOS 15 or later.
- An Android tablet (or phone) with Android 11+ that supports AOA v2 (almost all do).
- A USB cable between them. For Wi-Fi it is needed only the first time, and typing over Wi-Fi needs Android 13+.

## Install (from source)

Prebuilt, signed downloads are on the [roadmap](#roadmap). For now:

```bash
# Mac app (needs Xcode or the Command Line Tools with Swift 6.2+)
cd mac && ./build-app.sh            # → mac/build/Crosspad.app

# Tablet helper (needs the Android SDK: build-tools and a platform)
cd android && ./build.sh            # → android/build/crosspad-tablet.apk
```

Copy `crosspad-tablet.apk` to the tablet and install it, or use `adb install`.

## First run

1. **On the tablet:** open _Settings → Accessibility → Crosspad_ and turn it on (it places the edge strips, performs gestures and, over Wi-Fi, draws the pointer and types in the focused field; it does not read the screen or the field).
2. **On the Mac:** open `Crosspad.app`. Allow it in _System Settings → Privacy & Security → Accessibility_. It lives in the menu bar.
3. **Connect the cable.** The tablet asks _"Open Crosspad to use Crosspad for Mac?"_: tick _Always_ and accept.
4. In the menu bar, open _Ordenar equipos…_ and drag the tablet to the side where you have it. It starts on the right.
5. Push the pointer past that edge. 🎉

Open the Crosspad app on the tablet to see the connection and what is still missing (autostart, battery, notifications). On Xiaomi tablets, also **lock Crosspad in recent apps** (long press its card, then the lock): otherwise "clean all" closes it.

To switch Crosspad from the tablet, edit its quick settings and add the _Crosspad_ tile. To switch it from the Mac's Control Center, choose _Edit Controls_ and add _Crosspad_; if it is not listed, right-click the desktop, open _Edit Widgets_ once and try again.

From then on, plug the cable in and it works. Without the cable, keep Crosspad switched on in the tablet and both devices on the same Wi-Fi network: the Mac finds it by itself.

## Shortcuts on the tablet (Mac mode)

| Mac                  | On the tablet                            |
| -------------------- | ---------------------------------------- |
| ⌘C ⌘X ⌘V, ⌘Z ⌘⇧Z, ⌘A | Copy, cut, paste, undo, redo, select all |
| ⌘Tab                 | Recent apps                              |
| ⌘H                   | Home screen                              |
| ⌘Q                   | Close the app                            |
| ⌃⌘Q                  | Lock the tablet                          |
| ⌘⇧3 / ⌘⇧4            | Full / partial screenshot                |
| fn N / fn C          | Notifications / control center           |
| ⌃⌥Esc                | Give the cursor back to the Mac          |

The menu bar icon also chooses the connection (automatic, cable only or Wi‑Fi only), the pointer speed, Wi-Fi smoothness and the Command-key mode.

## Limitations (honest list)

- **USB mode types physical keys**, so the tablet's keyboard layout applies; choose the layout that matches your Mac keyboard in Android's _Physical keyboard_ settings. Typing with the Mac's own layout over USB is on the roadmap.
- **Over Wi-Fi without developer options** there are no hover effects, a right click is a long press, and most keys do nothing outside a text field. The cable has none of these limits.
- **Clipboard sharing**: from the Mac to the tablet over Wi-Fi; in both directions only in the developer Wi-Fi mode; not over USB yet.
- **The tablet sits to the left or right** of the Mac; above and below are not supported yet.
- **Update both apps together**: this version of the Mac app does not work with an older tablet helper.
- With **USB debugging on and an `adb` server running**, `adb` takes the USB connection and Crosspad falls back to its adb mode.
- `Crosspad.app` is ad-hoc signed: on first open, right-click → _Open_, and macOS asks again for Accessibility after each rebuild. If you build it often, run `mac/signing-identity.sh create` once: it makes a local certificate (no Apple account), so the permission is kept. macOS asks before each use of it; choose _Allow_.

## Tested on

| Tablet          | Android        | Mac                   | Result                                                              |
| --------------- | -------------- | --------------------- | ------------------------------------------------------------------- |
| Redmi Pad 2 Pro | 16 (HyperOS 3) | MacBook Air, macOS 27 | USB: edge crossing, keyboard, shortcuts, smooth scroll, gestures ✅ |

Please add your device in an issue or a pull request.

## Roadmap

- [ ] Signed and notarized Mac app; release APK.
- [ ] Type with the Mac's layout over USB (helper reports the tablet's key map).
- [ ] Clipboard over the USB link.
- [ ] Place the tablet above or below the Mac.
- [ ] Several devices at once, each on its side.
- [ ] Windows client (AOA works with a WinUSB driver).
- [ ] English menu bar on the Mac (the menu is in Spanish today; the tablet app is already bilingual).

## Contributing

Issues and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). Coding agents: start with [AGENTS.md](AGENTS.md).

## Acknowledgements

- [scrcpy](https://github.com/Genymobile/scrcpy) (Apache-2.0) for the HID descriptors and the control protocol used by the developer Wi-Fi mode.
- [InputShare](https://github.com/InputShare/InputShare) for the idea of an edge strip that reports the pointer.
- [Deskflow](https://github.com/deskflow/deskflow) for documenting how to hide the cursor from a background app on macOS.

## License

[Apache-2.0](LICENSE). See [NOTICE](NOTICE).

---

## Español

**Usa el mouse, el trackpad y el teclado de tu Mac en tu tablet Android. Lleva el cursor más allá del borde de la pantalla de la Mac y aparece en la tablet; llévalo de vuelta y regresa. Un cable, sin root y sin opciones de desarrollador.**

**Cross** (cruza el borde) + **pad** (tu tablet). El Control Universal de Apple solo funciona entre Macs y iPads. Crosspad da esa misma experiencia con tablets Android. Usa funciones estándar de Android, así que debería andar en la mayoría; los equipos probados están en la tabla *Tested on*.

**Qué hace**

- Eliges si la tablet está a la izquierda o a la derecha de la Mac. Cruzas por ese borde y vuelves a la misma altura.
- Lo apagas y lo prendes desde la barra de menús de la Mac o desde los ajustes rápidos de la tablet.
- Escribes con el teclado de la Mac, y los atajos significan lo mismo que en la Mac (⌘C, ⌘V, ⌘Tab, ⌘H…).
- Scroll suave con dos dedos, con la inercia de Android.
- Gestos de 3 dedos: a los lados cambias de app, arriba ves todas y abajo vas al inicio; el dock aparece al dejar la flecha abajo.
- Por USB con el protocolo AOA: la tablet ve a la Mac como un mouse, un teclado y un touchpad de verdad.
- Si se desconecta el cable o algo falla, el cursor vuelve a la Mac. <kbd>Control</kbd>+<kbd>Opción</kbd>+<kbd>Esc</kbd> también.

**Primera vez**

1. En la tablet: _Ajustes → Accesibilidad → Crosspad_ → actívalo.
2. En la Mac: abre `Crosspad.app` y permítelo en _Configuración del Sistema → Privacidad y seguridad → Accesibilidad_.
3. Conecta el cable. Cuando la tablet pregunte _"¿Deseas abrir Crosspad…?"_, marca _Abrir siempre_ y acepta.
4. En la barra de menús, abre _Ordenar equipos…_ y arrastra la tablet al lado donde la tienes. Al inicio está a la derecha.
5. Lleva el cursor más allá de ese borde. 🎉

Abre la app Crosspad en la tablet para ver la conexión y lo que falta activar. En tablets Xiaomi, **fija Crosspad en las apps recientes** (mantén presionada su tarjeta y toca el candado); si no, "limpiar todo" la cierra.

Para apagarlo desde la tablet, edita sus ajustes rápidos y agrega el botón _Crosspad_. En la Mac, abre el Centro de control, elige _Editar controles_ y agrega _Crosspad_; si no aparece, haz clic derecho en el escritorio, abre _Editar widgets_ una vez y vuelve a intentar.

Las limitaciones y el plan están arriba, en inglés. ¡Se aceptan issues y pull requests en español!
