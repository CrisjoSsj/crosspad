#!/usr/bin/env bash
# Builds the Crosspad tablet helper APK with the Android SDK tools only (no Gradle, works offline).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BUILD_TOOLS="$SDK/build-tools/${CROSSPAD_BUILD_TOOLS:-36.1.0}"
PLATFORM_JAR="$SDK/platforms/${CROSSPAD_PLATFORM:-android-36.1}/android.jar"
KEYSTORE="${CROSSPAD_KEYSTORE:-$HOME/.android/debug.keystore}"
OUT="$HERE/build"

for required in "$BUILD_TOOLS/aapt2" "$BUILD_TOOLS/d8" "$BUILD_TOOLS/apksigner" "$PLATFORM_JAR" "$KEYSTORE"; do
  if [[ ! -e "$required" ]]; then
    echo "Missing $required" >&2
    exit 1
  fi
done

rm -rf "$OUT"
mkdir -p "$OUT/gen" "$OUT/classes" "$OUT/dex"

"$BUILD_TOOLS/aapt2" compile --dir "$HERE/res" -o "$OUT/res.zip"
"$BUILD_TOOLS/aapt2" link -o "$OUT/resources.apk" -I "$PLATFORM_JAR" \
  --manifest "$HERE/AndroidManifest.xml" --java "$OUT/gen" "$OUT/res.zip"

# Arrays instead of @argfiles: the project path may contain spaces.
sources=()
while IFS= read -r -d '' file; do sources+=("$file"); done < <(find "$HERE/src" "$OUT/gen" -name '*.java' -print0)
# java.* comes from the JDK (--release 17) and android.* from the platform jar; d8 desugars for the device.
javac --release 17 -Xlint:deprecation -encoding UTF-8 \
  -classpath "$PLATFORM_JAR" -d "$OUT/classes" "${sources[@]}"

classes=()
while IFS= read -r -d '' file; do classes+=("$file"); done < <(find "$OUT/classes" -name '*.class' -print0)
"$BUILD_TOOLS/d8" --min-api 30 --lib "$PLATFORM_JAR" --output "$OUT/dex" "${classes[@]}"

cp "$OUT/resources.apk" "$OUT/unaligned.apk"
(cd "$OUT/dex" && zip -q "$OUT/unaligned.apk" classes.dex)
"$BUILD_TOOLS/zipalign" -f 4 "$OUT/unaligned.apk" "$OUT/aligned.apk"
# The Android debug keystore uses the well-known public password "android".
"$BUILD_TOOLS/apksigner" sign --ks "$KEYSTORE" --ks-pass pass:android \
  --ks-key-alias androiddebugkey --key-pass pass:android \
  --out "$OUT/crosspad-tablet.apk" "$OUT/aligned.apk"
"$BUILD_TOOLS/apksigner" verify "$OUT/crosspad-tablet.apk"

echo "$OUT/crosspad-tablet.apk"
