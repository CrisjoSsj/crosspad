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
  "$HERE/src/app/crosspad/tablet/AvailabilityValue.java"
  "$HERE/src/app/crosspad/tablet/AccessibilityServices.java"
  "$HERE/src/app/crosspad/tablet/LinkStatus.java"
  "$HERE/src/app/crosspad/tablet/TileTap.java"
  "$HERE/src/app/crosspad/tablet/HomeStatus.java"
  "$HERE/src/app/crosspad/tablet/ServiceRecover.java"
  "$HERE/src/app/crosspad/tablet/CommandParser.java"
  "$HERE/src/app/crosspad/tablet/TabletAuth.java"
  "$HERE/src/app/crosspad/tablet/WifiProtocol.java"
  "$HERE/src/app/crosspad/tablet/WifiFrames.java"
  "$HERE/src/app/crosspad/tablet/WifiServer.java"
  "$HERE/src/app/crosspad/tablet/WifiPointer.java"
  "$HERE/src/app/crosspad/tablet/GestureMachine.java"
  "$HERE/src/app/crosspad/tablet/GestureQueue.java"
  "$HERE/src/app/crosspad/tablet/KeyboardTranslator.java"
  "$HERE/src/app/crosspad/tablet/HidKeys.java"
  "$HERE/src/app/crosspad/tablet/WifiRetry.java"
  "$HERE/src/app/crosspad/tablet/WifiAddresses.java"
  "$HERE/src/app/crosspad/tablet/DockVisit.java"
  "$HERE/src/app/crosspad/tablet/SessionGate.java"
  "$HERE/src/app/crosspad/tablet/KeyboardMode.java"
  "$HERE/test/app/crosspad/tablet/PlayoutTest.java"
  "$HERE/test/app/crosspad/tablet/InputFramesTest.java"
  "$HERE/test/app/crosspad/tablet/EdgeEventsTest.java"
  "$HERE/test/app/crosspad/tablet/AvailabilityValueTest.java"
  "$HERE/test/app/crosspad/tablet/AccessibilityServicesTest.java"
  "$HERE/test/app/crosspad/tablet/LinkStatusTest.java"
  "$HERE/test/app/crosspad/tablet/TileTapTest.java"
  "$HERE/test/app/crosspad/tablet/HomeStatusTest.java"
  "$HERE/test/app/crosspad/tablet/ServiceRecoverTest.java"
  "$HERE/test/app/crosspad/tablet/CommandParserTest.java"
  "$HERE/test/app/crosspad/tablet/TabletAuthTest.java"
  "$HERE/test/app/crosspad/tablet/WifiProtocolTest.java"
  "$HERE/test/app/crosspad/tablet/WifiFramesTest.java"
  "$HERE/test/app/crosspad/tablet/WifiServerTest.java"
  "$HERE/test/app/crosspad/tablet/WifiPointerTest.java"
  "$HERE/test/app/crosspad/tablet/GestureMachineTest.java"
  "$HERE/test/app/crosspad/tablet/GestureQueueTest.java"
  "$HERE/test/app/crosspad/tablet/KeyboardTranslatorTest.java"
  "$HERE/test/app/crosspad/tablet/HidKeysTest.java"
  "$HERE/test/app/crosspad/tablet/WifiRetryTest.java"
  "$HERE/test/app/crosspad/tablet/WifiAddressesTest.java"
  "$HERE/test/app/crosspad/tablet/DockVisitTest.java"
  "$HERE/test/app/crosspad/tablet/SessionGateTest.java"
  "$HERE/test/app/crosspad/tablet/KeyboardModeTest.java"
  "$HERE/test/app/crosspad/tablet/WifiHarness.java"
)
javac --release 17 -encoding UTF-8 -d "$OUT" "${sources[@]}"
java -cp "$OUT" app.crosspad.tablet.PlayoutTest
java -cp "$OUT" app.crosspad.tablet.InputFramesTest
java -cp "$OUT" app.crosspad.tablet.EdgeEventsTest
java -cp "$OUT" app.crosspad.tablet.AvailabilityValueTest
java -cp "$OUT" app.crosspad.tablet.AccessibilityServicesTest
java -cp "$OUT" app.crosspad.tablet.LinkStatusTest
java -cp "$OUT" app.crosspad.tablet.TileTapTest
java -cp "$OUT" app.crosspad.tablet.HomeStatusTest
java -cp "$OUT" app.crosspad.tablet.ServiceRecoverTest
java -cp "$OUT" app.crosspad.tablet.CommandParserTest
java -cp "$OUT" app.crosspad.tablet.TabletAuthTest
java -cp "$OUT" app.crosspad.tablet.WifiProtocolTest
java -cp "$OUT" app.crosspad.tablet.WifiFramesTest
java -cp "$OUT" app.crosspad.tablet.WifiServerTest
java -cp "$OUT" app.crosspad.tablet.WifiPointerTest
java -cp "$OUT" app.crosspad.tablet.GestureMachineTest
java -cp "$OUT" app.crosspad.tablet.GestureQueueTest
java -cp "$OUT" app.crosspad.tablet.KeyboardTranslatorTest
java -cp "$OUT" app.crosspad.tablet.HidKeysTest
java -cp "$OUT" app.crosspad.tablet.WifiRetryTest
java -cp "$OUT" app.crosspad.tablet.WifiAddressesTest
java -cp "$OUT" app.crosspad.tablet.DockVisitTest
java -cp "$OUT" app.crosspad.tablet.SessionGateTest
java -cp "$OUT" app.crosspad.tablet.KeyboardModeTest
