#!/bin/bash
# Only run in a fresh git archive, never a checkout.
set -euo pipefail
[[ -f .live-archive && ! -e .git && ! -e "$PWD/../.git" ]]
if [[ ! -f .live-id ]]; then
  uuidgen | tr A-Z a-z > .live-id
  python3 tools/apple_live/isolate.py
fi
perl -pi -e 's/\r$//' ios/Podfile.lock macos/Podfile.lock
export XCODE_XCCONFIG_FILE="$PWD/live.xcconfig"
echo 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = $(inherited) ALLIUM_ACCEPTANCE' > live.xcconfig
swiftc tools/apple_live/focus.swift -o focus
flutter --no-version-check pub get --offline
flutter --no-version-check build ios --simulator --debug --no-pub -t tools/apple_live/client.dart
flutter --no-version-check build macos --release --no-pub -t tools/apple_live/client.dart
