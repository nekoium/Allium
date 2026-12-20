#!/usr/bin/env bash
set -euo pipefail
[[ "$RUNNER_ENVIRONMENT" == github-hosted && "$GITHUB_REF" == refs/heads/nekoium/notes-024-capture ]] || exit 1
export PATH="$PWD/.tools/flutter/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
export ANDROID_AVD_HOME="$RUNNER_TEMP/avd25"
mkdir -p "$ANDROID_AVD_HOME"
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends libpulse0 libgl1 libxkbcommon-x11-0 libxcb-cursor0 libnss3
image="system-images;android-35;google_apis;x86_64"
yes | sdkmanager --licenses >/dev/null || true
sdkmanager "platforms;android-37.0" "build-tools;36.0.0" emulator "$image"
sudo chown "$USER" /dev/kvm
printf "no\n" | avdmanager create avd --name Inbox25 --package "$image" --device pixel_5
flutter pub get
emu="$ANDROID_HOME/emulator/emulator"
"$emu" -accel-check
"$emu" -list-avds | grep -Fx Inbox25
df -h "$ANDROID_AVD_HOME"
adb start-server
export ANDROID_SERIAL=emulator-5554
"$emu" -avd Inbox25 -port 5554 -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader -feature -Vulkan -memory 2048 -cores 2 >.tmp/emulator.log 2>&1 &
pid=$!
function finish {
  timeout 10 adb emu kill || true
}
trap finish EXIT
booted=false
for _ in {1..150}; do
  if ! kill -0 "$pid" 2>/dev/null; then echo "Emulator exited before boot"; exit 1; fi
  if timeout 5 adb shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then booted=true; break; fi
  sleep 2
done
if [[ $booted != true ]]; then echo "Android did not finish booting"; exit 1; fi
adb shell wm size 1080x2400
adb shell wm density 360
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
pkg=dev.nekoium.allium
function install_client {
  flutter build apk --debug --no-pub --target-platform android-x64 "--dart-define=BASELINE=$2" -t "$1"
  adb install -r build/app/outputs/flutter-apk/app-debug.apk

  adb shell pm revoke "$pkg" android.permission.POST_NOTIFICATIONS
  adb shell pm set-permission-flags "$pkg" android.permission.POST_NOTIFICATIONS user-set user-fixed

  adb shell am start -W -n "$pkg/.MainActivity"
}
function capture {
  install_client ".tmp/$2.dart" "$3"
  for _ in {1..120}; do
    if adb shell run-as "$pkg" ls files/shots/finished >/dev/null 2>&1; then break; fi
    sleep 2
  done
  mkdir -p "evidence/$1"
  adb exec-out run-as "$pkg" tar -C files/shots -cf - . | tar -xf - -C "evidence/$1"
  grep -E "DONE|ERROR|systemState|height|inbox" "evidence/$1/results.txt" || true
}
capture android client "$1"
grep -q DONE evidence/android/results.txt
! grep -q ERROR evidence/android/results.txt
