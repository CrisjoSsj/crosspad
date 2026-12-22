#!/usr/bin/env bash
# Builds build/Crosspad.app: a menu bar app (no Dock icon).
# Opening it with `open` makes macOS ask for Accessibility for Crosspad itself, not for the terminal.
# It is signed with the local certificate from signing-identity.sh when there is one. Without it the
# signature is ad-hoc and changes with every build, so macOS asks for the permission again.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/build/Crosspad.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

xcconfig_value() {
  awk -F ' *= *' -v key="$1" '$1 == key { print $2; exit }' "$HERE/Version.xcconfig"
}
MARKETING_VERSION="$(xcconfig_value MARKETING_VERSION)"
CURRENT_PROJECT_VERSION="$(xcconfig_value CURRENT_PROJECT_VERSION)"

swift build --package-path "$HERE" -c release
BIN="$(swift build --package-path "$HERE" -c release --show-bin-path)/Crosspad"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Crosspad"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>es</string>
    <key>CFBundleIdentifier</key>
    <string>app.crosspad.mac</string>
    <key>CFBundleIconFile</key>
    <string>Crosspad</string>
    <key>CFBundleIconName</key>
    <string>Crosspad</string>
    <key>CFBundleName</key>
    <string>Crosspad</string>
    <key>CFBundleDisplayName</key>
    <string>Crosspad</string>
    <key>CFBundleExecutable</key>
    <string>Crosspad</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${MARKETING_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${CURRENT_PROJECT_VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Crosspad busca tu tablet y tu laptop en tu red local para compartir el mouse y el teclado.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_crosspad._tcp</string>
        <string>_crosspad-tablet._tcp</string>
    </array>
</dict>
</plist>
PLIST

# The icon's layers are in Icon/Crosspad.icon (Icon Composer format); actool comes with Xcode.
add_icon() {
  if ! xcrun --find actool >/dev/null 2>&1; then
    echo "Xcode is not installed; the app icon was left out"
    return 0
  fi
  local resources="$APP/Contents/Resources"
  mkdir -p "$resources"
  xcrun actool "$HERE/Icon/Crosspad.icon" --compile "$resources" --app-icon Crosspad \
    --output-partial-info-plist "$HERE/build/icon-info.plist" \
    --platform macosx --target-device mac --minimum-deployment-target 15.0 >/dev/null
  if [[ ! -f "$resources/Crosspad.icns" ]]; then
    echo "The app icon did not build" >&2
    exit 1
  fi
}

embed_controls() {
  if ! xcodebuild -version >/dev/null 2>&1; then
    echo "Xcode is not installed; the Control Center button was left out"
    return 0
  fi
  local derived="$HERE/build/ControlsDerived"
  xcodebuild \
    -project "$HERE/Controls/CrosspadControls.xcodeproj" \
    -scheme CrosspadControls \
    -configuration Release \
    -derivedDataPath "$derived" \
    CODE_SIGNING_ALLOWED=NO \
    MARKETING_VERSION="$MARKETING_VERSION" \
    CURRENT_PROJECT_VERSION="$CURRENT_PROJECT_VERSION" \
    build
  local appex
  appex="$(find "$derived/Build/Products" -name CrosspadControls.appex -type d | head -n 1)"
  if [[ -z "$appex" ]]; then
    echo "The Control Center extension did not build" >&2
    exit 1
  fi
  mkdir -p "$APP/Contents/PlugIns"
  cp -R "$appex" "$APP/Contents/PlugIns/CrosspadControls.appex"
}

sign_adhoc() {
  local appex="$APP/Contents/PlugIns/CrosspadControls.appex"
  if [[ -d "$appex" ]]; then
    codesign --force --sign - --entitlements "$HERE/Controls/CrosspadControls.entitlements" \
      --identifier app.crosspad.mac.controls "$appex"
  fi
  codesign --force --sign - --identifier app.crosspad.mac "$APP"
}

forget_local_copy() {
  # A second copy with the same bundle id confuses Control Center and Accessibility.
  [[ -x "$LSREGISTER" ]] || return 0
  "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
  local derived="$HERE/build/ControlsDerived"
  if [[ -d "$derived" ]]; then
    "$LSREGISTER" -u "$derived" >/dev/null 2>&1 || true
  fi
}

add_icon
embed_controls

status=0
"$HERE/signing-identity.sh" sign "$APP" || status=$?
if [[ $status -eq 3 ]]; then
  sign_adhoc
elif [[ $status -ne 0 ]]; then
  echo "Signing with the local certificate failed" >&2
  exit "$status"
fi
codesign --verify "$APP"
forget_local_copy
echo "$APP"
