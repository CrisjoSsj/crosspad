# AGENTS.md

Guidance for coding agents working on Crosspad (Universal-Control-style mouse and keyboard sharing from a Mac to an Android tablet).

## Map

| Path                               | What it is                                                                                                                                                       |
| ---------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `mac/Sources/CrosspadCore/`        | Pure Swift logic, no system APIs: bridge state machine, HID descriptors and reports, AOA requests, wire protocols, input translation. Every file here has tests. |
| `mac/Sources/Crosspad/`            | The macOS app: event tap, cursor control, USB (`IOUSBHost`) and adb transports, menu bar.                                                                        |
| `mac/Sources/CrosspadArrange/`     | SwiftUI view of the _Ordenar equipos_ window, where devices are placed beside the Mac's displays.                                                                |
| `mac/Controls/`                    | Control Center switch: a sandboxed WidgetKit extension that `build-app.sh` embeds. Its icon and the tablet tile share one drawing.                               |
| `assets/brand/`, `mac/Icon/`       | App icon master and its Icon Composer layers. `android/res/drawable/ic_launcher_*.xml` is the same drawing.                                                      |
| `mac/Tests/CrosspadCoreTests/`     | Swift Testing suites for `CrosspadCore`.                                                                                                                         |
| `android/src/app/crosspad/tablet/` | The tablet helper: accessibility service with the edge strips, USB accessory link, adb edge link, and `InputServer` (adb Wi-Fi mode only).                       |
| `android/test/`                    | Plain-Java tests run on the JVM by `android/test.sh`.                                                                                                            |
| `docs/ARCHITECTURE.md`             | States, transports, wire protocols and the reasons behind them. Read it before changing a protocol.                                                              |
| `docs/windows-client.md`           | Build plan and network protocol for the Windows app (`windows/`, in Rust). Start here when working on Windows.                                                   |

## Commands

```bash
cd mac && swift test          # Mac logic tests
cd android && ./test.sh       # Tablet logic tests (JDK 17+)
cd mac && ./build-app.sh      # Package mac/build/Crosspad.app (local certificate if there is one, else ad-hoc)
cd mac && ./signing-identity.sh create   # Once per Mac: keeps the Accessibility permission between builds
cd android && ./build.sh      # Build android/build/crosspad-tablet.apk (Android SDK, no Gradle)
```

`android/build.sh` reads `ANDROID_HOME`, `CROSSPAD_BUILD_TOOLS` and `CROSSPAD_PLATFORM`; it signs with the debug keystore unless `CROSSPAD_KEYSTORE` is set.

## Rules that keep Crosspad safe to use

- **The Mac always gets its cursor back.** Any new remote state needs an exit to `local` or `offline` on timeout, lost link and the emergency shortcut. Add a test in `BridgeTests` for each exit.
- **Never leave input stuck on the tablet.** When control returns to the Mac, release mouse buttons, keys and touchpad contacts.
- **The tablet app can die at any moment.** No way back to the Mac may depend only on it; keep the heartbeat and the long push working.
- **Protocol bytes are shared** between Swift and Java. Change both sides and both test suites together, and keep `docs/ARCHITECTURE.md` in sync.
- **The helper reads no screen content.** Its accessibility service only owns overlays and performs gestures; keep `canRetrieveWindowContent="false"`.
- **The repository is public.** No real names, email addresses, serial numbers, network addresses or home paths in code, tests, docs or commits; use made-up values. Search new commits for them before pushing, as a separate step that stops the push.
- **Do not log typed text or clipboard contents**, and never commit keystores or signing material.

## Conventions

- Test first for logic in `CrosspadCore` and the Java helpers; system glue (IOKit, AppKit, Android framework) is verified on a device.
- Swift 6 language mode, Swift Testing (`@Test`, `#expect`).
- Conventional commits (`feat:`, `fix:`, `docs:`…).
- Comments explain why, not what.
