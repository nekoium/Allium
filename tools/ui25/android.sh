#!/usr/bin/env bash
set -euo pipefail
[[ "$RUNNER_ENVIRONMENT" == github-hosted && "$GITHUB_REF" == refs/heads/nekoium/allium-ui-v2 ]] || exit 1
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
  if [ "$?" != 0 ]; then
    tail -100 .tmp/emulator.log
    adb devices
    timeout 10 adb logcat -d -s AndroidRuntime:E flutter:E | tail -60 || true
  fi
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
  adb shell pm clear "$pkg"
  adb shell pm revoke "$pkg" android.permission.POST_NOTIFICATIONS
  adb shell pm set-permission-flags "$pkg" android.permission.POST_NOTIFICATIONS user-set user-fixed
  adb shell cmd appops set "$pkg" RUN_ANY_IN_BACKGROUND ignore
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
capture current client false
adb shell dumpsys activity activities | grep -E "mResumedActivity|topResumedActivity|android.intent.action.VIEW" > evidence/open-activity.txt || true
adb exec-out screencap -p > evidence/native-open.png
adb shell ls -l /sdcard/Download > evidence/downloads.txt
adb shell am force-stop "$pkg"
capture baseline previous true
adb shell am force-stop "$pkg"
# Stock entrypoint and OS-driven navigation. These captures are not fixtures.
install_client lib/main.dart false
sleep 6
adb exec-out screencap -p > evidence/native-inbox.png
adb shell input tap 1005 140
sleep 2
adb exec-out screencap -p > evidence/native-settings.png
adb shell uiautomator dump /sdcard/settings.xml
adb pull /sdcard/settings.xml evidence/native-settings.xml
adb shell input keyevent KEYCODE_BACK
sleep 2
adb exec-out screencap -p > evidence/native-back.png
adb shell uiautomator dump /sdcard/inbox.xml
adb pull /sdcard/inbox.xml evidence/native-inbox.xml
grep -q "Open settings" evidence/native-settings.xml
grep -q "Paste" evidence/native-inbox.xml
grep -q "Attach" evidence/native-inbox.xml
grep -q "Settings" evidence/native-inbox.xml
grep -q DONE evidence/current/results.txt
grep -q "Android Open invoked via snackbar" evidence/current/results.txt
grep -q "android.intent.action.VIEW dat=content://media/external/downloads/" evidence/open-activity.txt
if grep -E "ERROR|inbox: false" evidence/current/results.txt; then exit 1; fi
