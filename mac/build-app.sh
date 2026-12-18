#!/usr/bin/env bash
# Builds build/Crosspad.app: a menu bar app (no Dock icon), ad-hoc signed.
# Opening it with `open` makes macOS ask for Accessibility for Crosspad itself, not for the terminal.
# Ad-hoc signing changes with every build, so macOS asks for the permission again after a rebuild.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/build/Crosspad.app"

swift build --package-path "$HERE" -c release
BIN="$(swift build --package-path "$HERE" -c release --show-bin-path)/Crosspad"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Crosspad"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>app.crosspad.mac</string>
    <key>CFBundleName</key>
    <string>Crosspad</string>
    <key>CFBundleDisplayName</key>
    <string>Crosspad</string>
    <key>CFBundleExecutable</key>
    <string>Crosspad</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Crosspad se conecta a tu tablet por Wi‑Fi en tu red local para compartir el mouse y el teclado.</string>
</dict>
</plist>
PLIST
codesign --force --sign - --identifier app.crosspad.mac "$APP"
codesign --verify "$APP"
echo "$APP"
