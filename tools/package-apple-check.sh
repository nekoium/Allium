#!/bin/bash
# Run only with an exclusive Apple host slot, in a disposable, offline-ready
# checkout. The sole argument is an approved, pre-existing Finder destination.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 && $1 == /* && -d $1 && ! -L $1 ]]
if pgrep -x Simulator >/dev/null; then echo 'Simulator.app is active; refusing.'; exit 1; fi
base=$(cd "$1" && pwd -P)
delivery="$base/Allium"
# A constrained host may allow only this project directory. In that case
# accept our own freshly created hidden checkout as its sole initial entry.
if [[ -e $delivery || -L $delivery ]]; then
  [[ ! -L $delivery && -d $delivery && $PWD == "$delivery"/.work-*/source ]]
  [[ $(dirname "$(dirname "$PWD")") == "$delivery" ]]
  shopt -s dotglob nullglob
  contents=("$delivery"/*)
  shopt -u dotglob nullglob
  [[ ${#contents[@]} == 1 && ${contents[0]} == "$(dirname "$PWD")" && ! -L ${contents[0]} ]]
else
  mkdir "$delivery"
fi
mkdir -p .tmp/apple
work=$(mktemp -d "$PWD/.tmp/apple/acceptance.XXXXXX")
log="$work/check.log"
export CI=true FLUTTER_SUPPRESS_ANALYTICS=true COCOAPODS_DISABLE_STATS=true
bundle=dev.nekoium.allium.acceptance.$(uuidgen | tr '[:upper:]' '[:lower:]')
config=macos/Runner/Configs/AppInfo.xcconfig
cp "$config" "$work/original"
cp ios/Runner/Info.plist "$work/Info.plist"
finish() {
  cp "$work/original" "$config"
  cp "$work/Info.plist" ios/Runner/Info.plist
  if [[ -n ${udid:-} ]]; then
    xcrun simctl shutdown "$udid" 2>/dev/null || true
    if [[ ${keep:-0} != 1 ]]; then xcrun simctl delete "$udid"; fi
  fi
}
trap finish EXIT
printf '\nPRODUCT_BUNDLE_IDENTIFIER = %s\n' "$bundle" >> "$config"
printf '%s\n' 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = $(inherited) ALLIUM_ACCEPTANCE' > "$work/demo.xcconfig"
export XCODE_XCCONFIG_FILE="$work/demo.xcconfig"
flutter build macos --release --no-pub -t tools/apple_acceptance.dart > "$work/mac-build.log" 2>&1
cp "$work/original" "$config"
# Only the disposable simulator exposes a sample Documents directory in Files.
/usr/libexec/PlistBuddy -c 'Add :UIFileSharingEnabled bool true' ios/Runner/Info.plist
/usr/libexec/PlistBuddy -c 'Add :LSSupportsOpeningDocumentsInPlace bool true' ios/Runner/Info.plist
flutter build ios --simulator --debug --no-codesign --no-pub -t tools/apple_acceptance.dart > "$work/ios-build.log" 2>&1
cp "$work/Info.plist" ios/Runner/Info.plist
unset XCODE_XCCONFIG_FILE
mac=build/macos/Build/Products/Release/allium.app
ios=build/ios/iphonesimulator/Runner.app
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }
[[ $(plist "$mac/Contents/Info.plist" CFBundleIdentifier) == "$bundle" ]]
[[ $(plist "$ios/Info.plist" CFBundleIdentifier) == dev.nekoium.allium ]]
[[ -d $ios/PlugIns/Share.appex ]]
strings "$mac/Contents/MacOS/allium" > "$work/symbols.txt"
grep -q ALLIUM_HEADLESS "$work/symbols.txt"
grep -q ALLIUM_CHECK_LAUNCH "$work/symbols.txt"
for name in 'Allium.app' 'Allium iOS Simulator.app' 'Samples' '快速验收.txt' '构建检查.txt'; do
  [[ ! -e $delivery/$name && ! -L $delivery/$name ]]
done
mkdir "$delivery/Samples"
printf 'Saturday walk\nRiverwalk 10:00\n' > "$delivery/Samples/Route.txt"
app="$delivery/Allium.app"
ditto "$mac" "$app"
inspect() {
  local metadata=$1 binary=$2 target=$3
  printf '%s %s (%s) %s\n' "$target" "$(plist "$metadata" CFBundleShortVersionString)" "$(plist "$metadata" CFBundleVersion)" "$(lipo -archs "$binary")"
  lipo "$binary" -verify_arch arm64
  codesign -dv "$binary" 2>&1 | grep -E '^(Signature=|TeamIdentifier=|.*not signed)' || true
}
inspect "$app/Contents/Info.plist" "$app/Contents/MacOS/allium" macOS >> "$log"
inspect "$ios/Info.plist" "$ios/Runner" iOS-Simulator >> "$log"
inspect "$ios/PlugIns/Share.appex/Info.plist" "$ios/PlugIns/Share.appex/Share" Share >> "$log"
codesign --verify --deep --strict "$app"
for state in new reopen; do
  ALLIUM_CHECK_LAUNCH=1 perl -e 'alarm 45; exec { $ARGV[0] } @ARGV or die' \
    "$app/Contents/MacOS/allium" 2>&1 | tee "$work/mac-$state.log" >/dev/null
  grep ALLIUM_HEADLESS "$work/mac-$state.log" >/dev/null
  grep "^ALLIUM_ACCEPTANCE_OK $state frame cards=1 peers=0" "$work/mac-$state.log" >> "$log"
done
udid=$(xcrun simctl create "Allium Check ${bundle##*.}" com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-5)
[[ $udid =~ ^[A-Fa-f0-9-]{36}$ ]]
for state in new reopen; do
  if pgrep -x Simulator >/dev/null; then exit 1; fi
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b > "$work/boot-$state.log"
  if [[ $state == new ]]; then xcrun simctl install "$udid" "$ios"; fi
  data=$(xcrun simctl get_app_container "$udid" dev.nekoium.allium data)
  [[ -d $data/tmp && $data == *"$udid"* ]]
  if [[ $state == new ]]; then
    [[ -d $data/Documents && ! -e $data/Documents/Route.txt ]]
    cp -n "$delivery/Samples/Route.txt" "$data/Documents/Route.txt"
  fi
  cmp "$delivery/Samples/Route.txt" "$data/Documents/Route.txt"
  marker="$data/tmp/acceptance.log"
  if [[ -f $marker ]]; then mv "$marker" "$work/first-launch.txt"; fi
  xcrun simctl launch "$udid" dev.nekoium.allium > "$work/launch-$state.log"
  for i in {1..40}; do
    if grep -qs "^ALLIUM_ACCEPTANCE_OK $state frame cards=1 peers=0" "$marker"; then break; fi
    sleep 1
  done
  grep "^ALLIUM_ACCEPTANCE_OK $state frame cards=1 peers=0" "$marker" >> "$log"
  xcrun simctl io "$udid" screenshot "$work/ios-$state.png"
  xcrun simctl shutdown "$udid"
done
# Compile, never run, the Finder entry. Its shell is non-interactive. It will
# only ever target this new device and cannot fall back to a default device.
cat > "$work/open.applescript" <<EOF
on run
  set device to "$udid"
  if (do shell script "/usr/bin/pgrep -x Simulator >/dev/null && echo yes || echo no") is "yes" then
    display alert "请先退出 Simulator，再打开 Allium 模拟器。"
    return
  end if
  do shell script "/usr/bin/xcrun simctl bootstatus " & device & " -b && /usr/bin/xcrun simctl launch " & device & " dev.nekoium.allium && /usr/bin/open -a Simulator --args -CurrentDeviceUDID " & device
end run
EOF
osacompile -o "$delivery/Allium iOS Simulator.app" "$work/open.applescript"
cp tools/apple-guide.zh.md "$delivery/快速验收.txt"
cp "$log" "$delivery/构建检查.txt"
printf '%s\n' "$udid" > "$work/device.txt"
keep=1
printf 'ALLIUM_DELIVERY_OK %s\n' "$work"
