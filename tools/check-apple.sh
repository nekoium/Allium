#!/bin/bash
# Use only in a disposable, isolated checkout with Flutter and CocoaPods on PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .tmp/apple
out=$PWD/.tmp/apple
export CI=true FLUTTER_SUPPRESS_ANALYTICS=true COCOAPODS_DISABLE_STATS=true
flutter pub get --offline --enforce-lockfile
dart analyze lib test tools/apple_smoke.dart tools/apple_transfer.dart tools/apple_acceptance.dart
flutter test --no-pub --reporter expanded > "$out/tests.log"
flutter build macos --release --no-pub > "$out/mac-build.log" 2>&1
flutter build ios --simulator --debug --no-codesign --no-pub > "$out/ios-build.log" 2>&1
# Explicitly opt into a native run. Never open Simulator.app or use a personal device.
if [[ ${ALLIUM_RUN_SMOKE:-0} != 1 ]]; then exit 0; fi
printf '%s\n' 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = $(inherited) ALLIUM_SMOKE' > "$out/smoke.xcconfig"
# A non-production bundle ID isolates Cocoa defaults and the App Sandbox.
config=macos/Runner/Configs/AppInfo.xcconfig
delegate=ios/Runner/AppDelegate.swift
backup=$(mktemp -d "$out/originals.XXXXXX")
cp "$config" "$delegate" "$backup/"
restore() {
  cp "$backup/AppInfo.xcconfig" "$config"
  cp "$backup/AppDelegate.swift" "$delegate"
}
trap restore EXIT
printf '\nPRODUCT_BUNDLE_IDENTIFIER = dev.nekoium.allium.smoke.%s\n' "$(uuidgen)" >> "$config"
XCODE_XCCONFIG_FILE="$out/smoke.xcconfig" flutter build macos --debug --no-pub -t tools/apple_smoke.dart > "$out/mac-smoke-build.log" 2>&1
mac=build/macos/Build/Products/Debug/allium.app
# Refuse to launch if Xcode ignored the window suppression build setting.
strings "$mac/Contents/MacOS/allium" > "$out/symbols.txt"
if [[ -f "$mac/Contents/MacOS/allium.debug.dylib" ]]; then strings "$mac/Contents/MacOS/allium.debug.dylib" >> "$out/symbols.txt"; fi
grep -q 'ALLIUM_HEADLESS' "$out/symbols.txt"
# Exercise the same extension controller in-process, not an imitation. This
# disposable build injects providers; it cannot attest a host-to-appex launch.
printf '\n' >> "$delegate"
cat ios/Share/ShareViewController.swift >> "$delegate"
XCODE_XCCONFIG_FILE="$out/smoke.xcconfig" flutter build ios --simulator --debug --no-codesign --no-pub -t tools/apple_smoke.dart > "$out/ios-smoke-build.log" 2>&1
restore
trap - EXIT
if pgrep -x Simulator >/dev/null; then echo 'Close Simulator.app before the headless run.'; exit 1; fi
udid=$(xcrun simctl create AlliumCheck com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-5)
finish() {
  if [[ -n ${client:-} ]]; then kill "$client" 2>/dev/null || true; fi
  xcrun simctl shutdown "$udid" || true
  xcrun simctl delete "$udid"
}
trap finish EXIT
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" build/ios/iphonesimulator/Runner.app
fixture=$(uuidgen)
ALLIUM_FIXTURE=$fixture perl -e 'alarm 130; exec @ARGV' "$mac/Contents/MacOS/allium" > "$out/mac-smoke.log" 2>&1 &
client=$!
for i in {1..20}; do
  if grep -q '^ALLIUM_FIXTURE ' "$out/mac-smoke.log"; then break; fi
  kill -0 "$client"
  sleep 1
done
endpoint=$(awk '/^ALLIUM_FIXTURE / {print $2, $3, $4}' "$out/mac-smoke.log")
[[ -n $endpoint ]]
container=$(xcrun simctl get_app_container "$udid" dev.nekoium.allium data)
[[ -d "$container/tmp" ]]
printf '%s\n%s\n' "$fixture" "$endpoint" > "$container/tmp/allium-fixture.txt"
xcrun simctl launch --stdout="$out/ios-smoke.log" --stderr="$out/ios-stderr.log" "$udid" dev.nekoium.allium
for i in {1..110}; do
  if [[ -f "$container/tmp/allium-result.txt" ]]; then
    cp "$container/tmp/allium-result.txt" "$out/ios-result.log"
    if grep -s ALLIUM_SMOKE_FAILED "$out/ios-result.log"; then exit 1; fi
  fi
  if grep -s ALLIUM_SMOKE_OK "$container/tmp/allium-result.txt"; then
    wait "$client"
    client=''
    for log in "$out/ios-result.log" "$out/mac-smoke.log"; do
      for stage in DISCONNECT RESUME CROSS NATIVE_REOPEN SMOKE; do
        grep "ALLIUM_${stage}_OK" "$log"
      done
    done
    grep ALLIUM_PICKER_OK "$out/ios-result.log"
    grep ALLIUM_PROVIDER_OK "$out/ios-result.log"
    grep ALLIUM_WINDOW_OK "$out/mac-smoke.log"
    grep ALLIUM_PRIVATE_BOARD_OK "$out/mac-smoke.log"
    sleep 1
    xcrun simctl io "$udid" screenshot "$out/iphone.png"
    exit 0
  fi
  sleep 1
done
exit 1
