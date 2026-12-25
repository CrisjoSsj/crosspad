# Crosspad for Windows: build plan

This is the brief for the coding agent that builds the Windows app **on a Windows laptop**. Read [AGENTS.md](../AGENTS.md) and [ARCHITECTURE.md](ARCHITECTURE.md) first. This file is the source of truth for the link between the Mac and the PC.

## Start here

1. Work on branch `feat/windows-client`, up to date with GitHub. It already contains everything in `main`. Before each slice, `git pull`: the Mac side may have cleared up something in this file.
2. Read this file to the end before writing code. If something in it is wrong or cannot work on Windows, say so first.
3. Slice 1, the spike, is done; its answers are at the end. **Slices 2 and 3 have the go-ahead, one after the other, without waiting in between.** Then stop: slice 3 ends with a joint test against the real Mac.
4. After each slice: tests, a commit, the privacy search described under "Security rules", and a push of this branch only.

## Goal

One keyboard and mouse for several devices: for example the tablet on the Mac's left and a Windows laptop on its right. Push the cursor past the edge and it appears on the next device; push it back and it returns. The laptop has a keyboard and mouse of its own, so the person chooses which computer is the **main** one, the one whose keyboard and mouse are shared, and can change it at any time. It works over Wi-Fi, can be switched off, and uses almost no resources while idle.

## Decisions already made

- Crosspad's own Windows app, written in Rust. Compatibility with Deskflow was considered and rejected.
- The Mac app stays in Swift and the tablet helper in Java.
- **Either computer can be the main one**, the Mac or the PC, never both. The person chooses it in either app, and both apps show the same answer. The tablet cannot be the main one.
- There is one arrangement, placed in the Mac's _Ordenar equipos_ window. "The laptop is on the Mac's right" also means "the Mac is on the laptop's left", so it serves whichever is the main one. The PC never guesses: the Mac tells it which edge faces the Mac.
- Each computer's own keyboard and mouse always work on that computer, whatever the main one is.
- Being controlled needs consent on the computer that will be controlled. Pairing on the PC gives it for the Mac. The Mac asks separately, once, before it lets the PC control it.

## Who does what

- **Windows agent (you):** only `windows/`, a Windows job in `.github/workflows/ci.yml`, and corrections to this file. Work on branch `feat/windows-client`.
- **Mac side (done separately):** support for several devices, the network client, pairing on the Mac, Windows shortcuts, and receiving input when the PC is the main one. Do not edit `mac/` or `android/`.
- If the protocol below has to change, change this file in the same commit and say so in your report, because the Mac side is written against it.

## Tools on the laptop

- Windows 10 version 1809 or later, or Windows 11.
- Git with the author set for this repository only, to the owner's GitHub `noreply` address: `git config user.name` and `git config user.email`. The repository is public.
- Rust stable through [rustup](https://rustup.rs) with the MSVC toolchain. rustup offers to install the Visual Studio C++ Build Tools it needs.
- Ask the person before installing anything else.

## Shape

```text
windows/
  Cargo.toml              workspace
  crosspad-core/          pure logic, no Win32: framing, messages, key table, roles, states, pairing
  crosspad-windows/       the app: tray, TLS listener, input capture and injection, discovery
```

- `crosspad-core` has all the tests and must build on any OS.
- Dependencies: the `windows` crate (Microsoft), `rustls` with the `ring` provider and default features off, `rcgen` for the certificate, `mio` for one event-driven network thread. Check current versions and docs before using them. No async runtime, no GUI framework, no webview.
- Three threads at most: the network thread, which also injects input; the UI thread with the tray icon; and an input thread for the hooks, which exists only while the PC is the main one. Windows removes a hook that answers slowly, so that thread only queues.
- Nothing may poll. Idle means blocked on the OS.
- Release profile: `lto = true`, `codegen-units = 1`, `strip = true`, `opt-level = 3`. Keep `panic = "unwind"`, so held input is released if a thread panics.

## Link protocol, version 1

### Transport

- The PC listens on TCP port 47811, IPv4 and IPv6. The Mac connects. Set `TCP_NODELAY`.
- TLS 1.3 only. The PC is the server with a self-signed certificate made on first run. Its private key is stored encrypted with DPAPI for the current user.
- The Mac pins the SHA-256 of the certificate's DER bytes, called the fingerprint below.
- Discovery: the PC registers `_crosspad._tcp` over mDNS with the Win32 DNS-SD API (`DnsServiceRegister`). TXT record: `v=1` and `id=` plus the first 16 hex digits of the fingerprint, so the Mac finds a paired PC after its address changes. Discovery is only a hint; trust comes from pairing.

### Frames

Every message is `type (u8)`, `length (u16)`, `payload`. Integers are big-endian. A payload over 4096 bytes, an unknown type, a wrong length for its type, or a field with a value this document does not define (mode, edge, main, reason, availability) ends the connection. The second byte of a KEYS report is reserved: send 0 and ignore it.

The two computers are called by their job: the **main** one sends input, the **other** one receives it. Who listens and who connects does not change with the job: the PC always listens.

Only from the Mac to the PC:

| Type   | Name         | Payload                                                                                           |
| ------ | ------------ | ------------------------------------------------------------------------------------------------- |
| `0x01` | HELLO        | version `u16` = 1, then mode `u8`: 0 = pair, 1 = authenticate followed by the 32-byte token       |
| `0x02` | PAIR_NONCE   | 32 random bytes                                                                                   |
| `0x03` | PAIR_CONFIRM | empty: the person confirmed the code on the Mac                                                   |
| `0x04` | PAIR_TOKEN   | 32 random bytes, the Mac's credential from now on                                                 |
| `0x20` | PING         | empty                                                                                             |
| `0x21` | GOODBYE      | empty: closing on purpose                                                                         |
| `0x33` | PLACEMENT    | edge `u8`: the PC edge that faces the Mac, 1 = left, 2 = right. After WELCOME and on every change |

Only from the PC to the Mac:

| Type   | Name         | Payload                                        |
| ------ | ------------ | ---------------------------------------------- |
| `0x71` | PAIR_COMMIT  | 32 bytes                                       |
| `0x72` | PAIR_REVEAL  | 32 bytes                                       |
| `0x73` | PAIR_CONFIRM | empty: the person confirmed the code on the PC |
| `0x74` | PAIRED       | empty: the token is stored                     |
| `0x80` | WELCOME      | version `u16` = 2, availability `u8` |
| `0x84` | PONG         | empty                                          |
| `0x85` | GOODBYE      | empty                                          |

Input, only from the main one to the other:

| Type   | Name    | Payload                                                                                                                            |
| ------ | ------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| `0x10` | ENTER   | edge `u8` (1 = left, 2 = right: the receiver's edge that faces the main one), height `u16` as a fraction of the screen, 0 to 65535 |
| `0x11` | LEAVE   | empty: the main one took the cursor back                                                                                           |
| `0x12` | MOVE    | dx `i16`, dy `i16`, in pixels                                                                                                      |
| `0x13` | BUTTONS | `u8`, all buttons held now: 1 left, 2 right, 4 middle, 8 back, 16 forward                                                          |
| `0x14` | SCROLL  | vertical `i16`, horizontal `i16`, in 1/120 of a wheel notch; positive = up and right                                               |
| `0x15` | KEYS    | 8-byte HID boot keyboard report, all keys held now: modifiers, 0, six usages                                                       |
| `0x16` | TEXT    | valid UTF-8, 1 to 256 bytes, without control characters (U+0000 to U+001F, U+007F to U+009F). Only from the Mac, see "Text" below  |

Answers, only from the other to the main one:

| Type   | Name         | Payload                                                                                                            |
| ------ | ------------ | ------------------------------------------------------------------------------------------------------------------ |
| `0x81` | ENTERED      | width `u16` of the receiver's whole desktop, in the units of MOVE: the cursor is placed; from now on RETURN counts |
| `0x82` | RETURN       | height `u16`: the cursor was pushed back through the edge that faces the main one                                  |
| `0x83` | AVAILABILITY | `u8`: 1 = accepts the cursor, 0 = switched off or locked. Sent by whichever is not the main one                    |

Choosing the main one, in both directions:

| Type   | Name         | Payload                                                                                                                        |
| ------ | ------------ | ------------------------------------------------------------------------------------------------------------------------------ |
| `0x30` | MAIN         | change number `u32`, main `u8`: 0 = the Mac, 1 = the PC                                                                        |
| `0x31` | MAIN_OK      | change number `u32`: accepted and in force                                                                                     |
| `0x32` | MAIN_REFUSED | change number `u32`, reason `u8`: 1 = needs permission on this computer, 2 = the desktop is locked, 3 = an older change number |

A frame sent by the wrong side for the current job ends the connection. The only exception is input already on its way when the main one changes, which is ignored until MAIN_OK.

BUTTONS and KEYS carry the whole state instead of changes. The receiver compares each one with the last to find what was pressed and released, so nothing can stay out of step.

### Text

KEYS carries positions, so a symbol or an accent depends on each computer's keyboard layout: Shift+9 is `(` on a US keyboard and `)` on a Latin American one. TEXT carries the character instead.

- A PC that answers WELCOME with version 2 understands TEXT. HELLO stays at version 1. The Mac accepts versions 1 and 2, and sends TEXT only after a 2.
- The Mac sends as KEYS the plain letters, digits and space whose key gives the same character, everything with Ctrl or Command, and the special keys. Symbols, accents and letters typed with Caps Lock go as TEXT.
- The Mac repeats text itself: each repetition is another TEXT. TEXT also stops the PC's repeat of the last key.
- Outside `active` it is ignored, like KEYS. A bad length, invalid UTF-8 or a control character ends the connection.
- The PC types each UTF-16 unit with `KEYEVENTF_UNICODE`, down and up. If Alt, Ctrl or the Windows key is down, it releases them first, after tapping an unassigned key (`0xE8`) so that a lone Alt does not open the menu bar. Shift can stay down.
- Those modifiers stay up while the Mac still holds them, and go down again only for a new key, a click or the wheel. Pressing them for nothing would open the menu when they go up.

### Changing the main one

1. The person picks the main computer in either app. If the cursor is away from home, it goes back first and everything held is released.
2. The app that was used adds one to the change number and sends MAIN. It stores the choice only when MAIN_OK arrives; until then neither side sends input.
3. The receiver checks consent and the number. It stops being active, stores the change and answers MAIN_OK, or answers MAIN_REFUSED and nothing changes. The person sees why in the app where they asked.
4. Without an answer in 3 seconds the link is treated as lost and the earlier choice stays.
5. After WELCOME the two settle who is the main one, before any input:
   - Both send MAIN with the choice they have stored. The first time that is change 0 with the Mac.
   - On receiving the other's MAIN, each works out the winner: the higher number; with equal numbers and different answers, the Mac.
   - If the winner is the PC and the Mac has not allowed it, the Mac answers MAIN_REFUSED with the winning number and reason 1. In every other case the answer is MAIN_OK with the winning number.
   - A computer is settled when it has sent its answer and received the other's. If either answer was MAIN_REFUSED, the Mac is the main one with that number. Both store the result.
   - Until then nobody sends input, and input received is ignored. Without the other's answer in 3 seconds the link is treated as lost.
6. Whoever stops being the main one sends its AVAILABILITY after the change.

The change number never wraps: at the highest value a change is refused where it was asked for. If MAIN_OK is lost, the receiver has the higher number and step 5 settles it at the next connection. A refused or lost change must leave both computers with the same main one. Test every order in which the two messages can cross.

### Pairing

Pairing is accepted only for two minutes after the person chooses _Emparejar una Mac_ in the tray menu. Outside that window, HELLO with mode 0 is closed.

1. The Mac sends HELLO, mode 0. The PC creates `pcNonce` (32 random bytes) and sends PAIR_COMMIT = `SHA256("crosspad-commit-v1" || pcNonce)`.
2. The Mac sends PAIR_NONCE = `macNonce`, 32 random bytes made for this attempt.
3. The PC sends PAIR_REVEAL = `pcNonce`. The Mac checks it against the commitment and closes the connection if it does not match.
4. Both compute `digest = SHA256("crosspad-pair-v1" || fingerprint || macNonce || pcNonce)`. The code is the first 8 bytes of the digest as a big-endian `u64`, modulo 1,000,000, padded to six digits.
5. Both screens show the code. The person confirms on both that it is the same. Each side sends its PAIR_CONFIRM.
6. After sending and receiving a confirmation, the Mac sends PAIR_TOKEN. The PC stores `SHA256(token)`, answers PAIRED and closes the pairing window. The Mac stores the token and the fingerprint in the Keychain.

The order matters: the PC commits before it sees the Mac's nonce, so somebody in the middle cannot search for a matching code. Never accept PAIR_NONCE before sending the commitment, or a second PAIR_NONCE in one attempt. Each answer the other computer owes has 60 seconds, and the whole attempt has two minutes, including the time the person takes to compare the code. Cancelling, a mismatch, a message out of order or either limit ends the attempt with nothing stored on both sides. Version 1 keeps one paired Mac; a completed new pairing replaces it.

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
| ENTERED, desktop 1920 wide         | `8100020780`             |
| RETURN, height 0                   | `8200020000`             |
| MAIN, change 7, the PC             | `3000050000000701`       |
| MAIN_OK, change 7                  | `31000400000007`         |
| MAIN_REFUSED, change 7, permission | `3200050000000701`       |
| PLACEMENT, the Mac on the left     | `33000101`               |
| TEXT "("                           | `16000128`               |
| TEXT "ñ"                           | `160002c3b1`             |
| TEXT "€"                           | `160003e282ac`           |

Pairing, with fingerprint = 32 × `0x11`, macNonce = 32 × `0x22`, pcNonce = 32 × `0x33`:

- commitment `c34c55150e3bcdb7a49bb766a428f862b29412c43392e2146a79a4c5f6eca933`
- digest `b7e79c59ba8f37e088746cd981662d21ab6953112ed14609849c83f56a65f6ef`
- code `944352`

## States on the PC

| State     | Meaning                                                          | Ways out                                                                                                                                 |
| --------- | ---------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `off`     | Switched off in the tray. The listener and discovery are closed. | Switched on → `waiting`                                                                                                                  |
| `waiting` | Listening; no Mac connected.                                     | Valid HELLO → `idle`; pairing chosen → `pairing`                                                                                         |
| `pairing` | Two-minute pairing window.                                       | Paired → `idle`; cancelled, mismatch or timeout → `waiting`                                                                              |
| `idle`    | Connected; each computer has its own cursor.                     | ENTER → `active`; the PC is the main one and its cursor leaves → `remote`; link lost → `waiting`                                         |
| `active`  | The Mac is the main one and its input is applied here.           | Pushed back through the edge, LEAVE, main one changed, locked, link lost or switched off                                                 |
| `remote`  | The PC is the main one and its input goes to the Mac.            | RETURN, no ENTERED within 1.5 s, long push back, emergency shortcut, main one changed, AVAILABILITY 0, locked, link lost or switched off |

- **Every way out of `active` or `remote` releases all held buttons and keys**, including a panic and quitting the app. Write one test per exit.
- **The PC always gets its cursor back.** In `remote`, no way out may depend only on the Mac: the Mac app can die while it has the cursor. This happened with the tablet; see `LinkHeartbeat` and `ReturnEscape` in `mac/Sources/CrosspadCore/` and copy the behaviour.
- The emergency shortcut is Ctrl + Alt + Esc, the same keys as on the Mac.
- After sending RETURN, the PC ignores input until the next ENTER.
- The main one ignores RETURN until it receives ENTERED, so a late one from an earlier crossing does nothing.
- While connected the Mac sends PING every second. The PC answers PONG and treats 3 seconds of silence as a lost link. The Mac does the same.
- When Windows locks, sleeps or shows an administrator prompt, send RETURN if active, then AVAILABILITY 0. Send AVAILABILITY 1 when the desktop is back.
- An administrator window in front is treated like a lock, because input does not reach it and the hooks go blind. When one gets the focus (`EVENT_SYSTEM_FOREGROUND` and the elevation of its process), leave `active` with RETURN or `remote` with LEAVE, then send AVAILABILITY 0; send AVAILABILITY 1 when another window has the focus. The status text says why: "Windows no deja controlar esta ventana de administrador".
- Switching off in the tray sends RETURN if active, then GOODBYE, then closes.

## Receiving input: the Mac is the main one

- Make the process per-monitor DPI aware (version 2) in the manifest; otherwise coordinates are wrong on scaled screens.
- **Entering:** place the cursor just inside the edge that faces the Mac, at the given height. Use the leftmost or rightmost monitor for that edge, the tallest if several share it.
- **Moving:** the Mac already applied its acceleration, and relative `SendInput` moves would be accelerated again. Take the current position, add the delta, keep it inside a real monitor, and inject an absolute move over the virtual desktop.
- **Returning:** when the cursor is at the edge facing the Mac and a move pushes further out, send RETURN. Do not return while a button is held, so a drag is not cut.
- **Keys:** map HID usages to set 1 scan codes and inject with `KEYEVENTF_SCANCODE`, plus the extended flag where it applies. The laptop's own keyboard layout then decides the characters. Take the table from Microsoft's keyboard scan code specification, and test every usage from 0x04 to 0x65 and the eight modifiers. The Mac already turns ⌘ into Ctrl; apply the report as it comes.
- **Key repeat:** check in the spike whether injected keys repeat when held. If they do not, repeat the last key pressed with the delay and speed set in Windows.
- **Scrolling:** pass the values straight to `MOUSEEVENTF_WHEEL` and `MOUSEEVENTF_HWHEEL`. Values under 120 are what makes it smooth.
- **Known limit:** a normal app cannot control administrator windows or the lock screen. Do not run Crosspad as administrator to get around it. Give the cursor back to the Mac and explain it in the README.

## Sending input: the PC is the main one

- Capture with low-level mouse and keyboard hooks. They are installed only while the PC is the main one, and swallow input only in `remote`. No hook at any other time: a keyboard hook that is always on looks like a keylogger and costs power.
- **Leaving:** the cursor is pushed against the edge that faces the Mac, with no button held, on any monitor where no other monitor continues. Freeze and hide the PC cursor, send ENTER with the height, and wait for ENTERED.
- **Moving:** send what Windows would have moved the cursor, after its own acceleration, and keep the real cursor still.
- **Buttons and keys:** send whole states. Skip the repeats Windows generates; the receiver repeats by itself.
- **Keys:** HID usages by physical position, from scan codes. In the default mode Ctrl becomes ⌘ and the Windows key becomes Control, so Ctrl+C copies on the Mac. The main one translates; the receiver applies the report as it comes.
- **AltGr:** with a layout that has it (Spanish, Latin American), Windows reports a left Ctrl nobody pressed before the right Alt, and hooks see it. Drop that Ctrl before building the report; otherwise AltGr+Q, which types `@`, reaches the Mac as ⌘⌥Q and closes the app. A left Ctrl the person really holds must still count. The hook usually marks the false one with scan code `0x21D`: log it on the laptop and use what you see. Send AltGr as right Alt (modifier `0x40`). Test: AltGr alone gives `0x40`, and AltGr with a real left Ctrl gives `0x48` after the translation.
- **Long push back:** in `remote`, a push towards home longer than the other desktop (the larger of 4000 units and the width in ENTERED plus 1000), without moving the other way, with no button held and with no RETURN, gives the cursor back and sends LEAVE.
- **Coming back:** at RETURN, put the cursor just inside the edge at that height.
- **Known limit:** hooks see nothing while an administrator window has the focus. Check in the spike what happens if one appears in `remote`, and make sure the cursor comes back.
- **The tablet from the PC:** it stays connected to the Mac, and the Mac is the bridge. The PC's cursor crosses to the Mac, and at the Mac's edge beside the tablet the Mac passes the same input on to it. The PC does nothing special: for it the cursor is still on the Mac until RETURN. The width in ENTERED already includes the tablet.

## What the person sees

- A tray icon, no main window. The menu has: the status text; _Compartir con la Mac_ with a check mark; _Equipo principal_ with _Esta laptop_ and the Mac's name, a mark on the current one; _Emparejar una Mac_; _Abrir al iniciar Windows_, off by default; _Salir_.
- The icon looks different when switched off. Text in Spanish or English by the Windows display language.
- The status text says who is the main one and what to do: "La Mac es la principal", "Lleva el cursor al borde izquierdo para pasar a la Mac". If the Mac refuses because it needs permission: "Permite el control desde la Mac".
- Pairing uses a native dialog with the code in large text and two buttons, _Coincide_ and _Cancelar_. It must work with the keyboard and with Narrator.
- Starting with Windows uses the current user's `Run` key. Only one instance runs at a time.
- Windows Firewall asks when the app first listens, and its question covers public and private networks together. The pairing dialog explains it before listening. If the current network is marked as public (`INetworkListManager`), the dialog says so, links to the Windows setting to mark it as private, and does not listen until it is. If a Block rule for the app exists because the person answered _Cancelar_, say it and link to the firewall's allowed apps. Never turn the firewall off or add rules silently.

## Security rules

- Never log keys, typed text, codes, tokens or keys to the certificate. Log states and errors only.
- Nothing is accepted without TLS and, outside pairing, a valid token.
- Input is accepted only from the main one, and only after consent on the computer that receives it. A paired PC cannot make itself the main one of a Mac that has not allowed it.
- The repository is public. No real names, email addresses, serial numbers, network addresses, computer names or home paths in code, tests, screenshots, this file or commits. Use made-up values (`192.0.2.10`, `0123456789ab`). Before each push, search the new commits for them as a separate step that stops the push.
- Input arrives from the network: the frame parser must never panic. Add a test that feeds it random and truncated bytes.
- Never disable certificate checks "to make it work", in the probe either.

## Slices

Do them in order. Each one ends with a commit and its evidence. Stop and report if a spike answer breaks the plan.

1. **Spike, thrown away afterwards.** Answer with evidence: do absolute moves land correctly with display scaling and two monitors; do injected keys repeat; what happens with the lock screen and an administrator prompt; does the firewall prompt appear and can another computer reach the port on a private network; do low-level hooks swallow mouse and keys while another app has the focus, and what do they miss with an administrator window in front. Write the answers at the end of this file.
2. **Core.** Framing, messages, key table in both directions, main-one changes, PC state machine and pairing, tests first, with the vectors above.
3. **Walking skeleton.** Tray, listener, TLS, pairing, and the cursor moving. Since the Mac side is not ready, write `crosspad-probe`, a small Rust example that acts as the Mac: it pairs, enters, draws a square with the cursor and leaves. None of these slices needs the real Mac app.
4. **Everything you touch.** Buttons, drag, keys, repeat and smooth scrolling.
5. **Every way back.** Edge return, lock, sleep, Wi-Fi lost, switched off, quit.
6. **The PC as the main one.** Capture, crossing out, every way back from `remote`, changing the main one from either side. The probe also plays the Mac as the other computer.
7. **Finish.** Discovery, start with Windows, Windows CI job (`cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo test`), README section, measurements.

## Targets to measure

These are goals, not results. Report the real numbers and how you took them.

| What                                       | Goal                              |
| ------------------------------------------ | --------------------------------- |
| Processor while idle and connected         | 0.1 % or less over 5 minutes      |
| Private memory while idle                  | 15 MB or less                     |
| Size of the `.exe`                         | 5 MB or less                      |
| From receiving MOVE to calling `SendInput` | under 1 ms at the 99th percentile |

## Not in version 1

Clipboard, file drag, typing with the other computer's layout, several paired Macs, a signed installer, and changing the main one by itself when somebody touches a keyboard.

## Done means

- Every state reaches each of its ways out in a test that ran.
- The probe pairs, moves, clicks, types and returns on the real laptop, with each computer as the main one.
- Changing the main one while the cursor is away, and killing the other program in `remote`, both leave the laptop with its cursor.
- After every way back, nothing is left pressed.
- The measurements are written here, with anything that could not be checked.

## Spike answers

Measured on one Windows 11 laptop (build 26300), one built-in screen of 1920 × 1080 at 125 % scaling, with throwaway C# probes calling the same Win32 functions the Rust app will call. The probes are not in the repository.

| Question | Answer | Evidence |
| --- | --- | --- |
| Absolute moves with display scaling | Exact, once the process is per-monitor DPI aware (v2). Normalise with `ceil(p × 65536 / size)` over the virtual desktop and `MOUSEEVENTF_VIRTUALDESK`. Without DPI awareness Windows reports 1536 × 864 instead of 1920 × 1080. | 7 targets including all four corners and both side edges, and 200 "position + delta" moves: 0 px error. |
| Absolute moves with two monitors | **Not checked**: the laptop has one screen. Check it in slice 3 with a second monitor. | — |
| Do injected keys repeat when held | **No.** Crosspad repeats the last key itself, with the delay and speed set in Windows (`SPI_GETKEYBOARDDELAY`, `SPI_GETKEYBOARDSPEED`). | F13 injected and held 1.5 s: one key-down event, seen by a pass-through low-level hook. |
| Scan codes and the extended flag | Work as expected: `0x4D` gives right arrow with the flag and keypad 6 without; `0x1D` gives right Ctrl with it and left Ctrl without. | Virtual keys reported by the hook. |
| Administrator prompt (UAC) | `SendInput` fails with error 5, `GetCursorPos` fails, and low-level hooks receive nothing while the secure desktop is up. `EVENT_SYSTEM_DESKTOPSWITCH` (`SetWinEventHook`) fires when it opens and closes, so the app can react without polling. | Measured while a real UAC prompt was open. |
| Lock screen | `WM_WTSSESSION_CHANGE` brings `WTS_SESSION_LOCK` and `WTS_SESSION_UNLOCK`, and the desktop-switch event fires around both. `SendInput` while locked was not measured separately; it is expected to fail as with UAC, because both use a secure desktop. Either way the app gives the cursor back on the lock event. | Session and desktop-switch events in the log. |
| Administrator window in front (not a prompt) | `SendInput` returns success but the input does not reach that window (UIPI drops it silently), and low-level hooks see none of the person's keys or mouse while it has the focus. In `remote`, the PC's own input then goes to that window, not to the Mac. In slice 6 treat the foreground window becoming elevated (`EVENT_SYSTEM_FOREGROUND`, then the token's elevation) as a way back from `remote`, and from `active` too. | Typing and moving over an elevated PowerShell for about 14 s: 0 events in the hooks. |
| Hooks swallow input while another app has the focus | Yes. Returning 1 from the hook stops the cursor; the slowest hook call took 0.024 ms. | 480 physical mouse moves swallowed, the cursor stayed still. |
| Firewall prompt | Appears when the listener opens. **On Windows 11 it cannot be limited to private networks**: it asks about public and private networks together, with only _Permitir_ and _Cancelar_. _Cancelar_ adds inbound Block rules for the program. The laptop's Wi-Fi was marked as a Public network. See "Correction" below. | Screenshot of the prompt, and the rules it left. |
| Can another computer reach the port | **Not checked**: no other computer on that network answered, and the prompt was cancelled. Check it in slice 3 with the probe on another computer. | — |

### Correction to this plan

"Ask only for private networks" cannot be done with the Windows 11 prompt. Proposal for slice 3: the pairing dialog explains, before listening, that Windows will ask, and that the network must be marked as private in Windows Settings. If the current network is public (`INetworkListManager`), the dialog says so and links to the setting instead of listening. The app never adds firewall rules itself.

### Answers from the Mac side

- The firewall correction is accepted and is now part of "What the person sees".
- An administrator window as a way back is accepted, from `active` and from `remote`. It is in "States on the PC".
- The long push: accepted, for both directions, because the laptop can also have several screens. The width goes in ENTERED, sent by whichever receives the cursor, so it is always current.
- **Go ahead with slices 2 and 3, one after the other.** Use the test vectors: the Mac's side is already written and tested against the same ones.
- **Joint test at the end of slice 3.** Push, and leave under "Ready for the joint test" what the Mac side needs: the commit, how to start the app, what it shows, and what is known not to work. No computer names or addresses there; the person passes them on.

### Joint tests

Each one is done with the real devices, and the result is written here with the date. All of them on the same private Wi-Fi network.

| # | Between | What must work |
| --- | --- | --- |
| 1 | Mac and laptop | The Mac finds the laptop by itself; both show the same code; paired; reconnects alone after closing either app, sleeping and changing address |
| 2 | Mac main, laptop | Cross and return at the same height, move, click, drag, type, shortcuts, smooth scrolling |
| 3 | Laptop main, Mac | The Mac asks for permission once; the same list as test 2 the other way round |
| 4 | Mac main, both sides | Tablet on one side and laptop on the other, each reached from its own edge, never both at once |
| 5 | Laptop main, tablet | Laptop to Mac to tablet and all the way back, typing and clicking on the tablet |
| 6 | Every way back | With the cursor away: close the other app, turn off its Wi-Fi, lock it, sleep it, press Ctrl + Alt + Esc, push home. The cursor returns in 3 seconds or less and nothing stays pressed |
| 7 | Cost | Memory and processor of both apps while idle and while moving; delay felt over Wi-Fi |

### Ready for the joint test

Slice 3 is in commit `897f560` on this branch (`feat(windows): add the walking skeleton of the Windows app`). Checked on the laptop on 2026-12-21, with `crosspad-probe` playing the Mac over loopback.

**How to start it**

```bash
cd windows
cargo build --release --bin crosspad
target/release/crosspad.exe        # tray app, one instance at a time
```

`cargo run --example crosspad-probe -- pair` and `-- square` play the Mac. A debug build started with `--test-pairing` opens pairing on loopback only, without the network or the firewall.

**What it shows**

- A blue tray icon, grey when switched off. The menu: status text, _Compartir con la Mac_, _Equipo principal_ (only the Mac can be chosen in this slice), _Emparejar una Mac_, _Marcar la red como privada…_ while the network is public, _Salir_.
- _Emparejar una Mac_ explains the firewall question first. On a public network it does not listen and links to the Windows setting. On a private one it listens on the network, registers `_crosspad._tcp` and accepts pairing for two minutes.
- The code dialog: _Código: 123 456_, _Coincide_ and _Cancelar_. _Coincide_ is the default button, so Enter confirms. In MSAA both are push buttons with the default action "press", which Narrator reads as buttons.
- Until a Mac is paired, and whenever the network is public, the app listens on loopback only.

**Measured with the probe**

| What | Result |
| --- | --- |
| Pairing | Same code on both sides, confirmed with Enter on the dialog, token stored, the probe pins the certificate. |
| Reconnecting | HELLO mode 1, WELCOME, both settle with MAIN and MAIN_OK, then PLACEMENT left. |
| Enter | ENTERED in 2 ms, width 1920; the cursor lands at the left edge, mid-height. |
| Square of 4 × 300 px in 10 px moves | 0 px error at every corner, in three runs. A fourth run drifted because the laptop's own touchpad was used meanwhile, which is expected: moves are added to the real position. |
| Return | RETURN when pushed past the left edge; entered at 32768, returned at 32798 (half a pixel of rounding on a 1080-pixel screen). |
| Release build | `crosspad.exe` 1.48 MB; 2.4 MB private memory and 0 % processor over 30 s, waiting without a connection. |

**For the Mac side**

- Send PING only after WELCOME. Before WELCOME any frame other than the handshake closes the connection; the probe first did it wrong.
- The laptop's Wi-Fi is marked as public. Before the joint test, the person marks it as private in Windows Settings, then chooses _Emparejar una Mac_ and answers _Permitir_ to the firewall.

**Known not to work yet, or not checked**

- Not checked: reaching the port from another computer, the mDNS record seen from the Mac, and absolute moves with two monitors (the laptop has one screen).
- Clicks, keys and scrolling are wired to `SendInput` but were not exercised by the probe; that is slice 4, together with key repeat.
- Lock and sleep give the cursor back; an administrator window in front and the UAC prompt do not yet (slice 5).
- The PC cannot be the main one yet: no hooks (slice 6).
- _Abrir al iniciar Windows_ is not in the menu yet (slice 7).

### After slice 3

The Mac's real code and `crosspad-core` pass every scenario together over loopback, and on 2026-12-25 the real Mac and laptop paired, connected, and the cursor crossed and came back.

Two fixes came first: at most eight connections at a time, counting the Mac's link, and a dialog when the pairing cannot be saved. PAIRED is sent only once the token hash is on disk, so a failed save leaves nothing stored on either side and the earlier pairing keeps working.

**Slice 4, everything you touch.** Checked on the laptop with `crosspad-probe input`, which sends what the Mac sends and reads it back from a window of its own:

| What | Result |
| --- | --- |
| Five buttons, double click, drag | Each arrives once; a 100 px drag ends exactly there, and a drag against the edge stays on the PC. |
| Scrolling | 120, 7, -15, and 30 and -3 sideways arrive unchanged. |
| Keys | Every usage from A to Application arrives with its scan code, except five not sent on purpose: Print Screen, Pause and the three lock keys. Shift+A, Ctrl+C and AltGr+Q (`@` on a Latin American layout) type what they should. |
| Key repeat | 30 repeats in 1.6 s with this laptop's settings, marked as repeats, stopping on release. |

A held key stops repeating after 1.5 seconds without a frame from the Mac, because its release may be stuck in the network. PING every second keeps it going.

**Slice 5, every way back.** Checked on the laptop with a mouse button, Shift and a letter held through `crosspad-probe hold`:

| Way out of `active` | Everything released after |
| --- | --- |
| Lock and sleep (the messages Windows sends, posted to the app; the laptop was not locked) | 0.02 s |
| The Mac app killed | 0.08 s |
| The Mac app hangs with the connection open | 3.0 s |
| Signing out of Windows, which now quits the app in order | 0.03 s |

- An administrator window in front and the secure desktop (UAC, lock screen) count as blocked. The app compares the integrity level of the process that owns the window with its own, on `EVENT_SYSTEM_FOREGROUND` and `EVENT_SYSTEM_DESKTOPSWITCH`. The status text names the administrator window.
- The app notices by itself when the network is marked as private or public and when an address changes. It then listens where it should and announces `_crosspad._tcp` again; before, it only looked when it started or its menu opened.
- Switching off and on again used to leave it listening on loopback only, so the Mac could not come back. Fixed.

**Not checked, because it needs the person or would disturb the laptop:** a real UAC prompt, a real administrator window, a real lock and sleep, and a real change of network or address.

**Slice 6, the PC as the main one.** Checked on the laptop with `crosspad-probe away`, which plays the Mac and also injects the person's mouse and keys, so the app's hooks handle them like real ones:

- Crossing out, the hidden cursor, moves, clicks, fine scrolling, Ctrl+C as ⌘C, the Windows key as Control and AltGr+Q as `0x40` alone all arrive, and nothing reaches Windows.
- The cursor comes back after RETURN (at the same height), Ctrl + Alt + Esc, a long push home, no ENTERED, the Mac locking, the Mac taking over as the main one, the Mac hanging (3.1 s) and Crosspad itself being killed.
- Windows 11 marks the left Ctrl it invents before AltGr with scan code `0x21D`, as expected. It marks every key it invents with `0x200`, so the app drops all of those.
- A low-level hook sees the position the cursor would have, even past the edge of the screen, so the cursor stays where it left and nothing is recentred. An almost invisible window of 9 pixels under it hides it; if Crosspad dies, the cursor is back by itself.
- A key or button belongs to the computer where it went down until it goes up. A Shift held while crossing is released on both sides, and a letter held while coming back does not type on the PC.
- While the network is slower than the mouse, moves are added up, so the cursor jumps instead of lagging behind.

**Not checked:** the real touchpad, above all whether Windows gives its two-finger scrolling to the hooks, a second monitor, and an administrator window appearing with the cursor on the Mac.

**TEXT.** Checked with `crosspad-probe text` in a window of its own: symbols of another layout, `(` with Shift down, `é` twice with Alt down, `ñ` with Ctrl and with the Windows key down, an emoji of two units, and a letter after text. The menu stayed closed and nothing stayed pressed; in the same window a lone Alt does open it, so the check can fail. The log holds none of it.

**Slice 7, started.** _Abrir al iniciar Windows_ is in the menu, off by default. It writes the current user's `Run` key and follows Task Manager's own switch, so the mark shows what will really happen. Still to do: the Windows CI job, the README section and the measurements.

### Long push back

Settled: the width travels in ENTERED, and the threshold is the larger of 4000 and that width plus 1000. Both sides do it.
