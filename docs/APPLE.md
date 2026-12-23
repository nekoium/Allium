# Apple clients (source builds)

The iOS 15+ and macOS 12+ targets use the same Flutter inbox, on-disk records, attachment verification, expiry, peer authentication and sync code as Windows and Android. No migration or re-pairing step is introduced. These are not signed distribution packages.

- **iOS:** Attach from Files, drag items in, or select Allium in the system share sheet. The extension stages copies in an App Group, not in the inbox database. Open Allium to finish importing; existing size checks and confirmations apply. The original share time counts toward expiry. Download uses Save to Files; dismissing the picker does not report success. Use Scan QR if Nearby broadcasts are unavailable.
- **macOS:** Attach, drop or paste files, images and text. Command-V pastes into the inbox when no editor is focused. Enter creates a note, Shift-Enter adds a line. Click the menu bar icon or use Control-Option-Q if registered to toggle the window. Closing the last window quits the app. No login item or additional background service is installed.
- **Both:** Notifications require an explicit switch action; Settings reflects OS authorization. Folder sync uses a system-selected directory and a device-local security-scoped bookmark; reselect if access expires. Use only a dedicated folder you trust. The existing shared configuration can include pairing keys. LAN HTTP remains plaintext; use trusted networks or Tailscale. iOS has no continuous background mode; existing sync runs again on resume. See [#45](https://github.com/nekoium/Allium/issues/45) and [#46](https://github.com/nekoium/Allium/issues/46) for separate protocol and credential work.

## Build and verify

Use Flutter 3.50.1 / Dart 3.14, Xcode 26.6 and CocoaPods 1.16.2. CocoaPods is selected per project so the desktop picker does not pull in an unused iOS photo browser. For an offline run prepopulate Flutter, Pub and the CocoaPods spec cache first. Each test checkout needs its own caches, temporary directory and build output. Physical iOS devices require signing and the same `group.dev.nekoium.allium` App Group on Runner and Share. LAN discovery via broadcast may require Apple's multicast entitlement on device; QR pairing still requires a reachable network path.

```sh
flutter pub get --enforce-lockfile
flutter build macos --release --no-pub
flutter build ios --simulator --debug --no-codesign --no-pub
```

`bash tools/check-apple.sh` runs the offline dependency check, analysis, tests and both builds. `ALLIUM_RUN_SMOKE=1 bash tools/check-apple.sh` also builds the synthetic entry point, boots a fresh iPhone 17 / iOS 26.5 simulator without opening Simulator.app, and launches the desktop app with its window suppressed. Run only in an isolated checkout: the smoke builds replace debug artifacts. The script deletes its simulator and writes logs and a synthetic screenshot under `.tmp/apple/`. Do not publish raw logs or debug packages.

The two processes use actual pairing and sync on loopback with a one-time fixture name, not automatic approval in the production application. Each checks the other side's text and file contents, closes and reopens its store, and checks identity and peer credentials. Both must emit `ALLIUM_CROSS_OK` and `ALLIUM_SMOKE_OK`. This is not a physical LAN, camera, notification, or background test. The iOS screenshot is a native simulator capture of fixture cards; a hidden desktop frame is not a desktop screenshot.

## Regression record

- Apple Silicon, Xcode 26.6 (17F113): macOS Release and unsigned iOS Simulator Debug built from the normal entry point; Share.appex embedded. Analysis clean, 98 Flutter tests passed. The headless macOS and iOS 26.5 smoke builds passed both process-to-process checks. Simulator capture: iPhone 17, 1206 × 2622, default text scale, fixture inbox.
- Windows x64: Release built. Android: Debug APK built. Both ran the synthetic entry point separately and verified storage capacity, identity and peer persistence, a local loopback exchange, attachment content and a first Flutter frame. Windows used a temporary runner copy with isolated window and mutex names (`tools/Check-DesktopSmoke.ps1`). Android used a disposable, offline API 36 x86_64 emulator (`tools/check-android-smoke.cjs` after building a debug APK with `-t tools/apple_smoke.dart`), not a personal device. Neither test launches the normal user profile.
- Still manual: signed device and App Group handoff, camera, LAN/Tailscale and broadcast discovery, actual system prompts, file-provider access across launches, clipboard and drag/drop, native share/export UI, menu shortcut conflicts, and real desktop screenshot comparison. No permission, signing, distribution or release decision is implied.
