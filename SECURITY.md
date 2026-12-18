# Security

Crosspad forwards everything you type while the cursor is on the tablet, so its links are kept narrow:

- **USB mode** talks only to a device that opened the Crosspad accessory after you allowed it on the tablet.
- **Wi-Fi mode** goes through adb wireless debugging, which is encrypted (TLS) and paired with your Mac. The helper's sockets accept only the adb shell user.
- The tablet helper's accessibility service reads no screen content.
- Typed text and clipboard contents are never logged. Clipboard entries that password managers mark as concealed are never shared.
- Text copied on the tablet reaches the Mac only while you are using the tablet or within 2 seconds of coming back, so an app on the tablet cannot fill the Mac clipboard while you work on the Mac. Clipboard messages larger than scrcpy's own limit (256 KiB) end the connection.

## Reporting a vulnerability

Please report it privately through [GitHub security advisories](https://github.com/CrisjoSsj/crosspad/security/advisories/new) instead of a public issue.
