#!/usr/bin/env bash
# Runs the helper's plain-Java tests on the Mac's JVM. They cover logic without Android APIs.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/build/test-classes"
rm -rf "$OUT"
mkdir -p "$OUT"

sources=(
  "$HERE/src/app/crosspad/tablet/Playout.java"
  "$HERE/src/app/crosspad/tablet/InputFrames.java"
  "$HERE/src/app/crosspad/tablet/EdgeEvents.java"
  "$HERE/test/app/crosspad/tablet/PlayoutTest.java"
  "$HERE/test/app/crosspad/tablet/InputFramesTest.java"
  "$HERE/test/app/crosspad/tablet/EdgeEventsTest.java"
)
javac --release 17 -encoding UTF-8 -d "$OUT" "${sources[@]}"
java -cp "$OUT" app.crosspad.tablet.PlayoutTest
java -cp "$OUT" app.crosspad.tablet.InputFramesTest
java -cp "$OUT" app.crosspad.tablet.EdgeEventsTest
