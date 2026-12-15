#!/usr/bin/env bash
set -euo pipefail
[[ "$RUNNER_ENVIRONMENT" == github-hosted && "$GITHUB_REF" == refs/heads/nekoium/allium-ui-v2 ]] || exit 1
export PATH="$PWD/.tools/flutter/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
image="system-images;android-35;google_apis;x86_64"
yes | sdkmanager --licenses >/dev/null || true
sdkmanager "platforms;android-37.0" "build-tools;36.0.0" emulator "$image"
sudo chown "$USER" /dev/kvm
printf "no\n" | avdmanager create avd --name Inbox25 --package "$image" --device pixel_5
emulator -avd Inbox25 -no-window -noaudio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -cores 2 >.tmp/emulator.log 2>&1 &
trap "adb emu kill || true" EXIT
flutter pub get
timeout 180 adb wait-for-device
for _ in {1..100}; do
  if adb shell getprop sys.boot_completed | grep -q 1; then break; fi
  sleep 2
done
adb shell wm size 1080x2400
adb shell wm density 360
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
pkg=dev.nekoium.allium
function install_client {
  flutter build apk --debug --no-pub --target-platform android-x64 "--dart-define=BASELINE=$2" -t "$1"
  adb install -r build/app/outputs/flutter-apk/app-debug.apk
  adb shell pm clear "$pkg"
  adb shell pm revoke "$pkg" android.permission.POST_NOTIFICATIONS
  adb shell pm set-permission-flags "$pkg" android.permission.POST_NOTIFICATIONS user-set user-fixed
  adb shell cmd appops set "$pkg" RUN_ANY_IN_BACKGROUND ignore
  adb shell am start -W -n "$pkg/.MainActivity"
}
function capture {
  install_client ".tmp/$2.dart" "$3"
  for _ in {1..120}; do
    if adb shell run-as "$pkg" test -f files/shots/finished; then break; fi
    sleep 2
  done
  mkdir -p "evidence/$1"
  adb exec-out run-as "$pkg" tar -C files/shots -cf - . | tar -xf - -C "evidence/$1"
  grep -E "DONE|ERROR|systemState|height|inbox" "evidence/$1/results.txt" || true
  adb shell am force-stop "$pkg"
}
capture current client false
adb shell ls -l /sdcard/Download > evidence/downloads.txt
capture baseline previous true
# Stock entrypoint and OS-driven navigation. These captures are not fixtures.
install_client lib/main.dart false
sleep 6
adb exec-out screencap -p > evidence/native-inbox.png
adb shell input tap 1005 140
sleep 2
adb exec-out screencap -p > evidence/native-settings.png
adb shell input keyevent KEYCODE_BACK
sleep 2
adb exec-out screencap -p > evidence/native-back.png
grep -q DONE evidence/current/results.txt
if grep -E "ERROR|inbox: false" evidence/current/results.txt; then exit 1; fi
