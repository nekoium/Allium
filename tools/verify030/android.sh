#!/usr/bin/env bash
set -euo pipefail
[[ "$RUNNER_ENVIRONMENT" == github-hosted && "$GITHUB_REF" == refs/heads/nekoium/verify-0.3.0 ]] || exit 1
export PATH="$PWD/.tools/flutter/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
export ANDROID_AVD_HOME="$RUNNER_TEMP/avd030"
mkdir -p "$ANDROID_AVD_HOME"
image='system-images;android-36;google_apis;x86_64'
yes | sdkmanager --licenses >/dev/null || true
sdkmanager 'platforms;android-37.0' 'build-tools;36.0.0' emulator "$image"
sudo chown "$USER" /dev/kvm
printf 'no\n' | avdmanager create avd --name Verify030 --package "$image" --device pixel_5
flutter --version
pkg=dev.nekoium.allium
for stage in before ten after; do
  (
    cd "$RUNNER_TEMP/$stage"
    flutter pub get
    flutter build apk --debug --no-pub --target-platform android-x64 --dart-define="STAGE=$stage" -t lib/verify030.dart
  )
done
adb start-server
export ANDROID_SERIAL=emulator-5554
emulator -avd Verify030 -port 5554 -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader -feature -Vulkan -memory 2048 -cores 2 >"$RUNNER_TEMP/emulator.log" 2>&1 &
pid=$!
trap 'timeout 10 adb emu kill || true' EXIT
for _ in {1..150}; do
  if ! kill -0 "$pid" 2>/dev/null; then tail -50 "$RUNNER_TEMP/emulator.log"; exit 1; fi
  if timeout 5 adb shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then break; fi
  sleep 2
done
adb shell getprop sys.boot_completed | grep -q 1
adb shell wm size 1080x2400
adb shell wm density 360
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
for stage in before ten after; do
  apk="$RUNNER_TEMP/$stage/build/app/outputs/flutter-apk/app-debug.apk"
  sha256sum "$apk" >> evidence/builds.txt
  adb install -r "$apk"
  adb shell dumpsys package "$pkg" | grep -E 'versionCode=|versionName=' >> evidence/builds.txt
  adb shell am start -W -n "$pkg/.MainActivity"
  for _ in {1..90}; do
    if adb shell run-as "$pkg" ls "files/shots/$stage/finished" >/dev/null 2>&1; then break; fi
    sleep 2
  done
  mkdir -p "evidence/$stage"
  adb exec-out run-as "$pkg" tar -C "files/shots/$stage" -cf - . | tar -xf - -C "evidence/$stage"
  grep -E 'DONE|ERROR|Migration|logical' "evidence/$stage/results.txt" || true
  grep -qx 'DONE' "evidence/$stage/results.txt"
  adb shell am force-stop "$pkg"
done
