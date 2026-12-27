#!/usr/bin/env bash
# Run at the Flutter project root after a clean build. See docs/ANDROID-SCANNER.md.
set -euo pipefail
export LC_ALL=C
mode=${1:?Expected debug or release}
case "$mode" in debug|release) ;; *) exit 2 ;; esac
graph=${2:?Expected Gradle runtime dependency report (UTF-8)}
app=build/app
apk=$app/outputs/flutter-apk/app-$mode.apk
reports=("$graph" "$app"/intermediates/merged_manifests/"$mode"/*/AndroidManifest.xml)
if [[ $mode == release ]]; then reports+=("$app/outputs/mapping/release/mapping.txt"); fi
for file in "$apk" "${reports[@]}"; do [[ -s $file ]] || { echo "Missing $file" >&2; exit 1; }; done
if grep -wq FAILED "$graph"; then echo 'Unresolved runtime dependency' >&2; exit 1; fi
for dep in "${mode}RuntimeClasspath" 'project :qr_code_scanner_plus' 'com.journeyapps:zxing-android-embedded:' 'com.google.zxing:core:'; do
  grep -Fq "$dep" "$graph" || { echo "Missing $dep in $graph" >&2; exit 1; }
done
# Inspect all entries, including DEX, native libraries and model files. AndroidX
# Activity has two photo picker intent strings, not linked Play services code.
markers='com[./]google[./](mlkit|android[./](gms|datatransport)|firebase)[./][:A-Za-z0-9_.$/]*|com.google.android.gms:|play-services-|mlkit|mobile_scanner|barhopper|barcode[-_]scanning|\.tflite'
scan() {
  grep -aEio "$markers" "$@" || [[ $? == 1 ]]
}
unzip -tq "$apk"
entries=$(unzip -Z1 "$apk")
printf '%s\n' "$entries" | grep -E '^(classes[0-9]*\.dex|lib/|assets/)'
findings=$({
  scan "${reports[@]}"
  printf '%s\n' "$entries" | scan
  unzip -p "$apk" | scan | {
    grep -Fxv -e 'com.google.android.gms.provider.action.PICK_IMAGES' \
      -e 'com.google.android.gms.provider.extra.PICK_IMAGES_MAX' || [[ $? == 1 ]]
  }
})
if [[ -n $findings ]]; then
  printf '%s\n' "$findings" | sort -u >&2
  exit 1
fi
echo "No ML Kit or Play services markers in $mode beyond the AndroidX picker allowlist."
