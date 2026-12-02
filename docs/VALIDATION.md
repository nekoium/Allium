# Validation results

The v1 development checks below were completed on 2026-12-01. Build success does not imply that all device interactions have been manually accepted.

## Toolchain

- Windows x64, Flutter stable 3.50.1, Dart 3.14.0.
- Android Gradle Plugin 9.3.1, Gradle 9.5.0, Kotlin 2.4.20, Android Studio JBR 25.
- Android compile SDK 37, target SDK 36, minimum API 29, NDK 28.2.13676358, CMake 3.22.1.

## Development checks

| Check | Result |
| --- | --- |
| `dart analyze` | Passed, no issues |
| `dart format --output=none --set-exit-if-changed lib test` | Passed, all 12 files already formatted |
| `flutter test --no-pub` | Passed, 9 tests |
| `flutter build windows --release --no-pub` | Passed |
| `flutter build apk --debug --no-pub` | Passed |
| `apksigner verify --verbose` | Passed, APK v2 signature, one signer |
| `aapt dump badging` | Package, version, API 29 minimum, target 36 and compile 37 matched project settings |

Tests cover JSON recovery, editing without renewing expiry, 24-hour boundaries, single-card ordering, concurrent convergence, deletion permanence, malformed records, path/image-hash validation, multiple peers, offline nodes, HTTP authentication, folder sync, search creation and inline editing.

## Build findings

Settings widget tests explicitly wait for Windows `DragToMoveArea` gesture recognition, whose double-click timer can outlast `pumpAndSettle`. The edit test confirms that Settings opens before continuing.

Regenerated Windows plugin registration no longer includes the removed notification plugin. Windows notifications use native `Shell_NotifyIconW`, and the Release build does not need ATL.

The first Android build spent substantial time downloading Gradle, SDK/NDK, Maven dependencies and debug engines for three architectures. The Gradle archive was checked against its official SHA-256. `file_picker` needed explicit Kotlin Gradle Plugin enablement and a consistent JVM 17 target under AGP 9. Compile SDK 37 satisfies the share plugin requirement.

Gradle still warns that `file_picker` and `pasteboard` use legacy KGP configuration. The pinned build passes; recheck built-in Kotlin compatibility before upgrading Flutter or AGP.

## Artifacts

- Windows: `build/windows/x64/runner/Release/allium.exe`. Distribution must include its DLLs and `data/`, not just the executable.
- Android: `build/app/outputs/flutter-apk/app-debug.apk`, approximately 165 MiB with multiple ABIs. This is a debug development package and is not published as a production release.

## Public release checks

The Windows 0.1.0 package was rebuilt with split debug information through a neutral drive mapping. Analysis, formatting and all 9 tests passed again. An extracted-archive smoke check kept the application running, confirmed its own listener returned HTTP 401 for an unauthenticated request, and confirmed that Flutter, tray, shortcut, clipboard and Microsoft C++ runtime DLLs loaded from the package.

The archive includes the entire Release runtime, application and dependency licenses, and a SHA-256 sidecar. Source/history pattern checks and image metadata inspection identified private provenance and machine-specific examples in the unpublished history. Those were removed from the published tree; the public history starts from a new root using the GitHub noreply identity. The original local history and debug symbols are excluded from publication. Binary scanning identified a generated absolute path, which the neutral build removed. Pattern scanning and metadata review cannot guarantee that every form of private information has been found.

An isolated Scoop root installed from the public `nekoium/scoop-bucket` using `scoop bucket add nekoium https://github.com/nekoium/scoop-bucket` and `scoop install nekoium/allium`. SHA-256 verification, extraction, the `allium` GUI command shim, Start menu shortcut target, and the installed application's dependency/authentication smoke check passed. Launching the shim from a working directory outside the installation also passed. The test installation, shortcut and temporary shim PATH entry were removed, preserving existing Scoop apps and buckets.

The [public Windows 0.1.0 release](https://github.com/nekoium/Allium/releases/tag/v0.1.0) contains `Allium-0.1.0-windows-x64.zip` (13,185,212 bytes) and its checksum sidecar. An anonymous download matched SHA-256 `5b01a8fd201cd5c696b93f1cfedd38e20a7b75643e7808228474a3bf0588d5e6`; extraction and startup checks passed again. Windows version metadata reports CompanyName `nekoium`, ProductName/FileDescription `Allium`, and filename `allium.exe`. The executable is unsigned; Android retains application ID `dev.nekoium.allium`.

The [shared-bucket manifest](https://github.com/nekoium/scoop-bucket/blob/main/bucket/allium.json) is in the same personal bucket documented by Myosotis. The [bucket workflow](https://github.com/nekoium/scoop-bucket/actions/runs/46568836311) passed its synchronization tests and public-source/hash checks.

The [hosted Windows workflow](https://github.com/nekoium/Allium/actions/runs/46569566575) passed source analysis, formatting, tests and complete Release packaging on the Windows/Visual Studio 2022 image. This validation ran on `main` and skipped publication, retaining the existing release assets.

## UI, pairing trial and Android startup follow-up (2026-12-02)

The search row now centers the icon, multiline input and action buttons instead of bottom-aligning controls of different heights. Notifications appears before Sync, outside the variable-height mode-specific controls. LAN Settings now contains This device, Nearby and Peers, with consistent device-name/IP rows, inline QR and pairing confirmations, and no manual Port, Key or Peers + controls. Android reports its model; Windows uses its host name. LAN and Tailscale IPv4 addresses use the same style.

Discovery uses key-free UDP announcements on port 9528, refreshes interface addresses, and expires stale devices. HTTP listens on 9527 or falls back to an available port; discovery and QR advertise the actual port. A two-minute token/nonce handshake displays the same six-digit code on both devices and exchanges keys after receiver Allow. Reject, Cancel and expiry cannot save a peer. QR is a versioned pairing capability: Android scans it, shows an inline Cancel/Connect confirmation, and Connect saves both devices. Peers retain names and candidate addresses; sync retries another candidate if the first is unreachable. Existing address/key-only peer records remain readable. QR rendering uses pure-Dart `qr`; `mobile_scanner` 7.5.0 supplies Android camera/ML Kit decoding. No native scanner is registered on Windows.

A clean Android debug build reproduced the startup crash: `GeneratedPluginRegistrant` was absent and `jni_flutter` aborted with `JNI is not initialized`. On Windows without symlink privileges, the first `flutter pub get` stops while preparing desktop plugins, before generating Android registration. Bootstrap previously created junctions but did not finish `pub get`; subsequent `--no-pub` builds could package an APK without registration. Bootstrap now reruns `pub get` after creating junctions and fails if that retry fails. No plugin downgrade, manual registrant or Gradle change was needed.

Verification with Flutter 3.50.1 / Dart 3.14.0:

- `flutter clean`, removal of the ignored Android registrant, and `tools/Bootstrap.ps1` regenerated registration containing `JniPlugin`, `JniFlutterPlugin` and `MobileScannerPlugin`.
- `dart analyze`: no issues. `flutter test --no-pub`: all 23 tests passed. Formatting passed across all 15 Dart files.
- Windows release and Android debug builds passed. Exact trial paths from this worktree are `build/windows/x64/runner/Release/allium.exe` and `build/app/outputs/flutter-apk/app-debug.apk`. Run the Windows executable beside its generated DLLs and `data/`; do not copy the executable alone.
- The Windows release executable launched and remained running. No Scoop-managed Allium process was running when checked, no Scoop files were overwritten, and all Windows test instances from this worktree were stopped after verification. Allium hides on blur, so background inspection could not capture the new Windows Settings screen; foreground computer control was not authorized. Aria will test the trial personally.
- Android debug APK installed successfully with `adb -s QV780N5H8U install -r`, then cold-launched `dev.nekoium.allium/.MainActivity`. The final process remained alive during verification (PID 19156); its filtered logcat contained no registrant error, JNI initialization failure, native crash or Dart exception.
- Native Android screenshots confirmed aligned search/card controls and clean Settings with device name plus both LAN and Tailscale IPs. Earlier physical checks covered Settings in both modes and text creation; the final screen confirms the redesigned LAN sections.
- Seven focused protocol tests cover legacy/new peers, malformed/versioned QR/device payloads, discovery filtering/expiry, equal six-digit codes, bidirectional Allow exchange plus subsequent sync, wrong-token/Reject/Cancel/expiry behavior, capability-authorized QR exchange, port fallback and candidate-address retry. Widget tests cover Windows/Android theme targets at widths 320/420, empty/multiline search alignment, stationary Notifications, inline QR, long peer names/IPs, card/preview layout and inline editing.

Final evidence is retained in the ignored worktree `.tmp/`: `pairing-android-settings-final.png`, `pairing-android-main.png`, `pairing-final-checks.log`, `pairing-bootstrap-final.log`, `pairing-android-final-build.log`, `pairing-windows-final-build.log`, and `pairing-android-final-process.log`. The earlier `windows-empty.png` confirms native Windows search alignment before the pairing redesign. QR screenshots contain pairing capabilities and must not be published.

Physical camera scanning, live Windows-to-phone pairing/discovery and arbitrary firewall/network permutations remain unverified. The machine and phone had different LAN subnets during inspection; broadcast discovery may not cross that boundary, while reachable Tailscale addresses can be used through QR. The first trial required both devices in LAN Settings; trial 2 removes that requirement as described below. LAN HTTP remains plaintext; the displayed code confirms the handshake values and does not provide transport encryption. No firewall rules were changed. The pinned build still warns about legacy Kotlin Gradle Plugin usage in `file_picker` and `pasteboard`.

## Trial 2: activation, previews and passive pairing (2026-12-02)

- `dart analyze`: no issues; `dart format --output=none --set-exit-if-changed lib test`: 17 files unchanged; `flutter test --no-pub`: 31 passed.
- Added tests cover whitespace/URL/image summaries, the 255 UTF-16-unit limit without splitting graphemes, burst coalescing/cancellation, passive UDP response without scanning, independent pairing expiry, pairing after closing Settings, root Allow/Reject on the main screen and Settings without duplication, and informational repeat-launch feedback.
- Windows release and obfuscated `tools/Package.ps1` packaging passed; the local Scoop installation is `0.1.0-trial.2` and its executable SHA-256 matches the release build. No remote bucket or release was changed.
- A native Windows smoke check verified secondary exit code 0, one surviving process, restoration of the hidden primary, and passive UDP plus HTTP request/status/cancel while Settings was closed and the window hidden. No peer was saved and all Windows test processes were stopped. The headless launch did not gain foreground focus under Windows foreground restrictions; Start-menu activation and visible notification presentation still need a user check.
- Android's ignored registrant was regenerated through Bootstrap with JNI/scanner registration before the successful debug build. The APK installed on `QV780N5H8U`; launch returned `Status: ok`, the process remained alive, and filtered logcat showed no fatal, registrant, JNI or Dart startup errors. Live main-screen HTTP pairing request/status/cancel passed without saving a peer or releasing a key.
- An additional Android background request reached the live app, but its pairing notification was not observed before `QV780N5H8U` disconnected from ADB; notification delivery/activation remains unverified on hardware. No other attached device was substituted. Android keeps passive sockets only while its process and network remain available, with no foreground service or guarantee against Doze/OEM suspension.

Trial evidence and install manifest remain local under `.tmp/trial2-*` and `.tmp/allium.json`; no verification credentials or pairing capabilities are included in this document.

## Remaining manual checks

- Windows shortcut, blur/Escape hiding, staying open after creation, and tray Exit.
- Windows text/image clipboard exchange, notification display/activation, and Do Not Disturb behavior.
- Android cold/warm share delivery for text, links, single images and multiple images.
- Android 13+ notification permission granted/denied, preference toggle and activation.
- Android Downloads and document-tree permission persistence after restart.
- Hardware input methods, Windows Enter/Shift+Enter, Android newlines, link activation, edit dimensions and drag-based expiry.
- LAN / Tailscale across multiple physical devices, real Syncthing, sleep/resume, interruption and image transfer.
- Windows 380×548 and narrow Android layouts, keyboards, font scaling and icons against the prototype.

LAN HTTP is plaintext. Android continuous background sync, production signing and store distribution remain outside the validated release scope.
