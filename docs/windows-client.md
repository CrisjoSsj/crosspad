# Crosspad for Windows: build plan

This is the brief for the coding agent that builds the Windows app **on a Windows laptop**. Read [AGENTS.md](../AGENTS.md) and [ARCHITECTURE.md](ARCHITECTURE.md) first. This file is the source of truth for the link between the Mac and the PC.

## Goal

One Mac keyboard, mouse and trackpad for several devices: for example the tablet on the Mac's left and a Windows laptop on its right. Push the cursor past the Mac's edge and it appears on the laptop; push it back and it returns. It works over Wi-Fi, can be switched off, and uses almost no resources while idle.

## Decisions already made

- Crosspad's own Windows app, written in Rust. Compatibility with Deskflow was considered and rejected.
- The Mac app stays in Swift and the tablet helper in Java.
- The person chooses each device's side in the Mac app. The PC never guesses: every crossing tells it which edge faces the Mac.
- The PC is a receiver only. It does not capture its own mouse or keyboard to control the Mac.

## Who does what

- **Windows agent (you):** only `windows/`, a Windows job in `.github/workflows/ci.yml`, and corrections to this file. Work on branch `feat/windows-client`.
- **Mac side (done separately):** support for several devices, the network client, pairing on the Mac, Windows shortcuts. Do not edit `mac/` or `android/`.
- If the protocol below has to change, change this file in the same commit and say so in your report, because the Mac side is written against it.

## Tools on the laptop

- Windows 10 version 1809 or later, or Windows 11.
- Git, and Rust stable through [rustup](https://rustup.rs) with the MSVC toolchain. rustup offers to install the Visual Studio C++ Build Tools it needs.
- Ask the person before installing anything else.

## Shape

```text
windows/
  Cargo.toml              workspace
  crosspad-core/          pure logic, no Win32: framing, messages, key table, state, pairing
  crosspad-windows/       the app: tray, TLS listener, SendInput, discovery
```

- `crosspad-core` has all the tests and must build on any OS.
- Dependencies: the `windows` crate (Microsoft), `rustls` with the `ring` provider and default features off, `rcgen` for the certificate, `mio` for one event-driven network thread. Check current versions and docs before using them. No async runtime, no GUI framework, no webview.
- Two threads are enough: the network thread, which also injects input, and the UI thread with the tray icon.
- Nothing may poll. Idle means blocked on the OS.
- Release profile: `lto = true`, `codegen-units = 1`, `strip = true`, `opt-level = 3`. Keep `panic = "unwind"`, so held input is released if a thread panics.

## Link protocol, version 1

### Transport

- The PC listens on TCP port 47811, IPv4 and IPv6. The Mac connects. Set `TCP_NODELAY`.
- TLS 1.3 only. The PC is the server with a self-signed certificate made on first run. Its private key is stored encrypted with DPAPI for the current user.
- The Mac pins the SHA-256 of the certificate's DER bytes, called the fingerprint below.
- Discovery: the PC registers `_crosspad._tcp` over mDNS with the Win32 DNS-SD API (`DnsServiceRegister`). TXT record: `v=1` and `id=` plus the first 16 hex digits of the fingerprint, so the Mac finds a paired PC after its address changes. Discovery is only a hint; trust comes from pairing.

### Frames

Every message is `type (u8)`, `length (u16)`, `payload`. Integers are big-endian. A payload over 4096 bytes, an unknown type, or a wrong length for its type ends the connection.

Mac to PC:

| Type   | Name         | Payload                                                                                                               |
| ------ | ------------ | --------------------------------------------------------------------------------------------------------------------- |
| `0x01` | HELLO        | version `u16` = 1, then mode `u8`: 0 = pair, 1 = authenticate followed by the 32-byte token                           |
| `0x02` | PAIR_NONCE   | 32 random bytes                                                                                                       |
| `0x03` | PAIR_CONFIRM | empty: the person confirmed the code on the Mac                                                                       |
| `0x04` | PAIR_TOKEN   | 32 random bytes, the Mac's credential from now on                                                                     |
| `0x10` | ENTER        | edge `u8` (1 = left, 2 = right: the PC edge that faces the Mac), height `u16` as a fraction of the screen, 0 to 65535 |
| `0x11` | LEAVE        | empty: the Mac took the cursor back                                                                                   |
| `0x12` | MOVE         | dx `i16`, dy `i16`, in pixels                                                                                         |
| `0x13` | BUTTONS      | `u8`, all buttons held now: 1 left, 2 right, 4 middle, 8 back, 16 forward                                             |
| `0x14` | SCROLL       | vertical `i16`, horizontal `i16`, in 1/120 of a wheel notch; positive = up and right                                  |
| `0x15` | KEYS         | 8-byte HID boot keyboard report, all keys held now: modifiers, 0, six usages                                          |
| `0x20` | PING         | empty                                                                                                                 |
| `0x21` | GOODBYE      | empty: closing on purpose                                                                                             |

PC to Mac:

| Type   | Name         | Payload                                                                      |
| ------ | ------------ | ---------------------------------------------------------------------------- |
| `0x71` | PAIR_COMMIT  | 32 bytes                                                                     |
| `0x72` | PAIR_REVEAL  | 32 bytes                                                                     |
| `0x73` | PAIR_CONFIRM | empty: the person confirmed the code on the PC                               |
| `0x74` | PAIRED       | empty: the token is stored                                                   |
| `0x80` | WELCOME      | version `u16`, availability `u8`                                             |
| `0x81` | ENTERED      | empty: the cursor is placed; from now on RETURN counts                       |
| `0x82` | RETURN       | height `u16`: the cursor was pushed back through the edge that faces the Mac |
| `0x83` | AVAILABILITY | `u8`: 1 = accepts the cursor, 0 = switched off or locked                     |
| `0x84` | PONG         | empty                                                                        |
| `0x85` | GOODBYE      | empty                                                                        |

BUTTONS and KEYS carry the whole state instead of changes. The PC compares each one with the last to find what was pressed and released, so nothing can stay out of step.

### Pairing

Pairing is accepted only for two minutes after the person chooses _Emparejar una Mac_ in the tray menu. Outside that window, HELLO with mode 0 is closed.

1. The Mac sends HELLO, mode 0. The PC creates `pcNonce` (32 random bytes) and sends PAIR_COMMIT = `SHA256("crosspad-commit-v1" || pcNonce)`.
2. The Mac sends PAIR_NONCE = `macNonce`, 32 random bytes made for this attempt.
3. The PC sends PAIR_REVEAL = `pcNonce`. The Mac checks it against the commitment and closes the connection if it does not match.
4. Both compute `digest = SHA256("crosspad-pair-v1" || fingerprint || macNonce || pcNonce)`. The code is the first 8 bytes of the digest as a big-endian `u64`, modulo 1,000,000, padded to six digits.
5. Both screens show the code. The person confirms on both that it is the same. Each side sends its PAIR_CONFIRM.
6. After sending and receiving a confirmation, the Mac sends PAIR_TOKEN. The PC stores `SHA256(token)`, answers PAIRED and closes the pairing window. The Mac stores the token and the fingerprint in the Keychain.

The order matters: the PC commits before it sees the Mac's nonce, so somebody in the middle cannot search for a matching code. Never accept PAIR_NONCE before sending the commitment, or a second PAIR_NONCE in one attempt. Cancelling, a mismatch or 60 seconds without an answer ends the attempt with nothing stored. Version 1 keeps one paired Mac; a completed new pairing replaces it.

Later connections use HELLO, mode 1. Compare `SHA256(token)` in constant time, answer WELCOME, or close after one second when it is wrong. Before WELCOME, any message other than the handshake closes the connection. Allow one authenticated connection; a newer authenticated one replaces it.

### Test vectors

Use these in `crosspad-core`; the Mac tests use the same ones.

| Case                               | Bytes                    |
| ---------------------------------- | ------------------------ |
| ENTER, right edge, height `0x8000` | `100003028000`           |
| MOVE +5, -3                        | `1200040005fffd`         |
| BUTTONS, left                      | `13000101`               |
| SCROLL -120, 0                     | `140004ff880000`         |
| KEYS, left Shift + A               | `1500080200040000000000` |
| LEAVE                              | `110000`                 |
| RETURN, height 0                   | `8200020000`             |

Pairing, with fingerprint = 32 × `0x11`, macNonce = 32 × `0x22`, pcNonce = 32 × `0x33`:

- commitment `c34c55150e3bcdb7a49bb766a428f862b29412c43392e2146a79a4c5f6eca933`
- digest `b7e79c59ba8f37e088746cd981662d21ab6953112ed14609849c83f56a65f6ef`
- code `944352`

## States on the PC

| State     | Meaning                                                          | Ways out                                                               |
| --------- | ---------------------------------------------------------------- | ---------------------------------------------------------------------- |
| `off`     | Switched off in the tray. The listener and discovery are closed. | Switched on → `waiting`                                                |
| `waiting` | Listening; no Mac connected.                                     | Valid HELLO → `idle`; pairing chosen → `pairing`                       |
| `pairing` | Two-minute pairing window.                                       | Paired → `idle`; cancelled, mismatch or timeout → `waiting`            |
| `idle`    | Connected; the Mac has the cursor.                               | ENTER → `active`; link lost → `waiting`                                |
| `active`  | The Mac's input is applied here.                                 | Pushed back through the edge, LEAVE, locked, link lost or switched off |

- **Every way out of `active` releases all held buttons and keys**, including a panic and quitting the app. Write one test per exit.
- After sending RETURN, the PC ignores input until the next ENTER.
- The Mac ignores RETURN until it receives ENTERED, so a late one from an earlier crossing does nothing.
- While connected the Mac sends PING every second. The PC answers PONG and treats 3 seconds of silence as a lost link. The Mac does the same.
- When Windows locks, sleeps or shows an administrator prompt, send RETURN if active, then AVAILABILITY 0. Send AVAILABILITY 1 when the desktop is back.
- Switching off in the tray sends RETURN if active, then GOODBYE, then closes.

## Input on Windows

- Make the process per-monitor DPI aware (version 2) in the manifest; otherwise coordinates are wrong on scaled screens.
- **Entering:** place the cursor just inside the edge that faces the Mac, at the given height. Use the leftmost or rightmost monitor for that edge, the tallest if several share it.
- **Moving:** the Mac already applied its acceleration, and relative `SendInput` moves would be accelerated again. Take the current position, add the delta, keep it inside a real monitor, and inject an absolute move over the virtual desktop.
- **Returning:** when the cursor is at the edge facing the Mac and a move pushes further out, send RETURN. Do not return while a button is held, so a drag is not cut.
- **Keys:** map HID usages to set 1 scan codes and inject with `KEYEVENTF_SCANCODE`, plus the extended flag where it applies. The laptop's own keyboard layout then decides the characters. Take the table from Microsoft's keyboard scan code specification, and test every usage from 0x04 to 0x65 and the eight modifiers. The Mac already turns ⌘ into Ctrl; apply the report as it comes.
- **Key repeat:** check in the spike whether injected keys repeat when held. If they do not, repeat the last key pressed with the delay and speed set in Windows.
- **Scrolling:** pass the values straight to `MOUSEEVENTF_WHEEL` and `MOUSEEVENTF_HWHEEL`. Values under 120 are what makes it smooth.
- **Known limit:** a normal app cannot control administrator windows or the lock screen. Do not run Crosspad as administrator to get around it. Give the cursor back to the Mac and explain it in the README.

## What the person sees

- A tray icon, no main window. The menu has: the status text; _Compartir con la Mac_ with a check mark; _Emparejar una Mac_; _Abrir al iniciar Windows_, off by default; _Salir_.
- The icon looks different when switched off. Text in Spanish or English by the Windows display language.
- Pairing uses a native dialog with the code in large text and two buttons, _Coincide_ and _Cancelar_. It must work with the keyboard and with Narrator.
- Starting with Windows uses the current user's `Run` key. Only one instance runs at a time.
- Windows Firewall asks about the first connection. Explain it in the pairing dialog before it appears, ask only for private networks, and show a clear status when the PC cannot be reached. Never turn the firewall off or add rules silently.

## Security rules

- Never log keys, codes, tokens or keys to the certificate. Log states and errors only.
- Nothing is accepted without TLS and, outside pairing, a valid token.
- Input arrives from the network: the frame parser must never panic. Add a test that feeds it random and truncated bytes.
- Never disable certificate checks "to make it work", in the probe either.

## Slices

Do them in order. Each one ends with a commit and its evidence. Stop and report if a spike answer breaks the plan.

1. **Spike, thrown away afterwards.** Answer with evidence: do absolute moves land correctly with display scaling and two monitors; do injected keys repeat; what happens with the lock screen and an administrator prompt; does the firewall prompt appear and can the Mac reach the port on a private network. Write the answers at the end of this file.
2. **Core.** Framing, messages, key table, PC state machine and pairing, tests first, with the vectors above.
3. **Walking skeleton.** Tray, listener, TLS, pairing, and the cursor moving. Since the Mac side is not ready, write `crosspad-probe`, a small Rust example that acts as the Mac: it pairs, enters, draws a square with the cursor and leaves.
4. **Everything you touch.** Buttons, drag, keys, repeat and smooth scrolling.
5. **Every way back.** Edge return, lock, sleep, Wi-Fi lost, switched off, quit.
6. **Finish.** Discovery, start with Windows, Windows CI job (`cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo test`), README section, measurements.

## Targets to measure

These are goals, not results. Report the real numbers and how you took them.

| What                                       | Goal                              |
| ------------------------------------------ | --------------------------------- |
| Processor while idle and connected         | 0.1 % or less over 5 minutes      |
| Private memory while idle                  | 15 MB or less                     |
| Size of the `.exe`                         | 5 MB or less                      |
| From receiving MOVE to calling `SendInput` | under 1 ms at the 99th percentile |

## Not in version 1

Clipboard, file drag, typing with the Mac's layout, several paired Macs, a signed installer, and controlling the Mac from the laptop.

## Done means

- Every state reaches each of its ways out in a test that ran.
- The probe pairs, moves, clicks, types and returns on the real laptop.
- After every way back, nothing is left pressed.
- The measurements are written here, with anything that could not be checked.

## Spike answers

_To be filled in by the Windows agent._
