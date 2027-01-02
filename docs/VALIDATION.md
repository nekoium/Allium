# Validation results

The v1 development checks below were completed on 2026-12-01. Build success does not imply that all device interactions have been manually accepted.

## Release screenshot checks

Apply the [screenshot requirements](DESIGN.md#release-screenshots) manually before tagging. A successful hosted run does not verify the comparison, render scale or PNG dimensions.

1. Check the revisions. On `nekoium/allium-ui-v2`, `.github/workflows/ui25.yml` prepares `.tmp/client.dart` and `.tmp/previous.dart` from `tools/ui25/client.dart.in`. The latter imports archived Dart sources from a fixed commit, not necessarily the previous release. Confirm the baseline and candidate match the intended versions before using `tools/ui25/windows.ps1` evidence.
2. Configure the hosted capture source **before** generating both entrypoints. In `shot()`, `render.toImage(pixelRatio:android?2:1)` currently renders Windows at 1×. For release captures, change that call in the hosted template to `render.toImage(pixelRatio: 2)` for 380 × 548, or use `pixelRatio: 3` on Windows for 340 × 400 (1020 × 1200; 2× gives only 680 pixels wide). There is no scale flag. Windows display DPI and the filename's second number (text scale) do not set this ratio.
3. For each scene in `evidence/baseline/` and `evidence/current/`, record the configured ratio and the actual logical `render.size` from the matching `results.txt` entry. Read the original PNG's physical width and height from its IHDR, for example with `magick identify -format "%wx%h" file.png` where ImageMagick is available. Divide each pixel dimension by its logical counterpart. Both ratios must match the configured render scale and be at least 2×; width must also be at least 760 pixels. For the README, verify 760 × 1096 against 380 × 548.
4. Reject missing, unverifiable, mismatched or undersized evidence. Correct the capture setup and recapture from the client, never by resizing a PNG. Review the labeled pairs, benefit, privacy and image links in the Release Notes.

## Windows Share decision (issue #1)

Windows Share was evaluated from the API and Flutter plugin documentation, not by opening a share sheet on this host. Microsoft exposes [`IDataTransferManagerInterop::ShowShareUIForWindow`](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/nf-shobjidl_core-idatatransfermanagerinterop-showshareuiforwindow) for a window handle. [`share_plus`](https://pub.dev/packages/share_plus) supports system sharing on modern Windows, uses a `mailto:` fallback on older versions, and has an [upstream report of the PDF share sheet not opening on some systems](https://github.com/fluttercommunity/plus_plugins/issues/3826). The installed share targets depend on the machine and the payload, whereas Copy works with Explorer and ordinary paste destinations and Download leaves a usable file regardless of installed share targets. The additional per-card command and share-window focus handling are not justified for Allium's compact hide-on-blur Windows window. Windows keeps Copy/Download; Android uses the native chooser.

Myosotis's checked-in fallback shortcut is Ctrl+Alt+S; Allium uses the requested Ctrl+Alt+Q with the same Win32 registration/no-repeat mechanism. Allium uses the same per-user Run registry approach, adding `--startup` to keep the inbox hidden. A portable install moved to a different path may need its startup entry refreshed by switching it off and back on.

## Issues #1–#6 verification

Flutter 3.50.1 / Dart 3.14.0 on Windows, with Android Studio JBR 25 and the local Android SDK:

| Command | Result |
| --- | --- |
| `flutter analyze` | Exit 0, no issues (7.8 s) |
| `dart format --output=none --set-exit-if-changed lib test` | Exit 0, 20 files, no changes |
| `flutter test --reporter expanded` | Exit 0, all 65 tests passed |
| `flutter build windows` | Exit 0, `build/windows/x64/runner/Release/allium.exe` (76.3 s) |
| `flutter build apk` | Exit 1, expected release-signing guard at `:app:preReleaseBuild` because `ALLIUM_SIGNING_*` was not supplied |
| `flutter build apk --debug --no-pub` | Exit 0, `build/app/outputs/flutter-apk/app-debug.apk` (47.4 s); existing `file_picker` and `pasteboard` legacy Kotlin Gradle Plugin warning |

Formatting `.` also traversed generated Android Gradle paths and hit a Windows directory-listing error; `lib test` covers all source Dart files. New tests exercise file validation, hashing, size bounds, expiry, LAN transfer with a legacy-client check, folder sync, Explorer clipboard bridge dispatch, Android Share payloads and download notice, note layout, startup preference, and native hotkey event routing. Windows registry/logon behavior, real key presses, Explorer clipboard round-trip and drop, Android share/picker/clipboard/drop and MediaStore behavior remain manual acceptance checks. No global Scoop files or Android devices were changed. Android SAF file sync requires a document provider that can rename a temporary sibling file.

## Version 0.1.1 verification (2026-12-02)

- `dart analyze` passed with no issues; formatting passed across all 19 Dart files; `flutter test --no-pub` passed all 42 tests.
- Tests cover exact 24-hour file/memory purge, bounded manual-deletion tombstones that reject stale edits, expired incoming records/tombstones in merge and scan, stale Syncthing folder cleanup, and skipping unchanged cold-open configuration writes while persisting automatic configuration changes once.
- `tools/Package.ps1` passed under PowerShell 7, including the obfuscated Windows release build and package checks. The host's Windows PowerShell inherited incompatible PowerShell 7 module paths, so its first packaging attempt could not resolve `Get-FileHash`; rerunning with PowerShell 7 succeeded.
- `flutter build apk --release --no-pub` passed (67.6 MB). The pinned plugins still emit their existing legacy Kotlin configuration warning. The APK uses the existing development signing key; production signing remains outside this release.
- Both screenshots show the running 0.1.1 release with isolated text, link and image samples in Plum & Lilac. The Windows floating window and Android capture from the test phone were visually inspected before inclusion; the Android screenshot is cropped to balance the two-column README. Original Windows and Android application-support files were restored and every file hash matched.
- The test phone received the release APK with `adb install -r`; package metadata reports `versionName=0.1.1`, `versionCode=2`, and no `DEBUGGABLE` flag. A temporary matching debug build enabled app-private data backup/restoration; all original app data file hashes matched before final release installation. Test cards and temporary device files were removed.
- After the phone was unlocked and original data restored, Android cold launch returned `Status: ok`, `LaunchState: COLD`, `TotalTime: 283 ms`, and `WaitTime: 287 ms`; the process remained alive and its clean startup logcat had no fatal, Dart, JNI or registrant errors. The app was force-stopped after verification.
- Android splash resources were not modified.
- The [tagged Windows release workflow](https://github.com/nekoium/Allium/actions/runs/46882000823) passed source checks, all 42 tests, packaging and publication. [Release v0.1.1](https://github.com/nekoium/Allium/releases/tag/v0.1.1) contains `Allium-0.1.1-windows-x64.zip` (13,256,303 bytes) and its `.sha256` sidecar; the downloaded ZIP matches SHA-256 `db4d641b4828c8160bf50aca661e557f7a29321acd7e89d41b729eef013fd61b`.
- The shared Scoop bucket update is commit `df02c47`. The local installation was reinstalled through Windows PowerShell from `nekoium/allium`; `scoop list allium` reports `0.1.1` with source `nekoium`. Installed and published executable hashes both equal `29e0aa74fa5b622a365ff02dedb8b3e8fc68138c8f2c8382ed2bdf970db332ee`; Windows product/file versions report `0.1.1+2`.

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

Tests cover JSON recovery, editing without renewing expiry, 24-hour boundaries, single-card ordering, concurrent convergence, bounded deletion tombstones, malformed records, path/image-hash validation, multiple peers, offline nodes, HTTP authentication, folder sync, search creation and inline editing.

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
- The Windows release executable launched and remained running. No Scoop-managed Allium process was running when checked, no Scoop files were overwritten, and all Windows test instances from this worktree were stopped after verification. Allium hides on blur, so background inspection could not capture the new Windows Settings screen; foreground computer control was not authorized. The tester will verify the trial manually.
- Android debug APK installed successfully with `adb -s <serial> install -r`, then cold-launched `dev.nekoium.allium/.MainActivity`. The final process remained alive during verification (PID 19156); its filtered logcat contained no registrant error, JNI initialization failure, native crash or Dart exception.
- Native Android screenshots confirmed aligned search/card controls and clean Settings with device name plus both LAN and Tailscale IPs. Earlier physical checks covered Settings in both modes and text creation; the final screen confirms the redesigned LAN sections.
- Seven focused protocol tests cover legacy/new peers, malformed/versioned QR/device payloads, discovery filtering/expiry, equal six-digit codes, bidirectional Allow exchange plus subsequent sync, wrong-token/Reject/Cancel/expiry behavior, capability-authorized QR exchange, port fallback and candidate-address retry. Widget tests cover Windows/Android theme targets at widths 320/420, empty/multiline search alignment, stationary Notifications, inline QR, long peer names/IPs, card/preview layout and inline editing.

Final evidence is retained in the ignored worktree `.tmp/`: `pairing-android-settings-final.png`, `pairing-android-main.png`, `pairing-final-checks.log`, `pairing-bootstrap-final.log`, `pairing-android-final-build.log`, `pairing-windows-final-build.log`, and `pairing-android-final-process.log`. The earlier `windows-empty.png` confirms native Windows search alignment before the pairing redesign. QR screenshots contain pairing capabilities and must not be published.

Physical camera scanning, live Windows-to-phone pairing/discovery and arbitrary firewall/network permutations remain unverified. The machine and phone had different LAN subnets during inspection; broadcast discovery may not cross that boundary, while reachable Tailscale addresses can be used through QR. The first trial required both devices in LAN Settings; trial 2 removes that requirement as described below. LAN HTTP remains plaintext; the displayed code confirms the handshake values and does not provide transport encryption. No firewall rules were changed. The pinned build still warns about legacy Kotlin Gradle Plugin usage in `file_picker` and `pasteboard`.

## Trial 2: activation, previews and passive pairing (2026-12-02)

- `dart analyze`: no issues; `dart format --output=none --set-exit-if-changed lib test`: 17 files unchanged; `flutter test --no-pub`: 31 passed.
- Added tests cover whitespace/URL/image summaries, the 255 UTF-16-unit limit without splitting graphemes, burst coalescing/cancellation, passive UDP response without scanning, independent pairing expiry, pairing after closing Settings, root Allow/Reject on the main screen and Settings without duplication, and informational repeat-launch feedback.
- Windows release and obfuscated `tools/Package.ps1` packaging passed; the local Scoop installation is `0.1.0-trial.2` and its executable SHA-256 matches the release build. No remote bucket or release was changed.
- A native Windows smoke check verified secondary exit code 0, one surviving process, restoration of the hidden primary, and passive UDP plus HTTP request/status/cancel while Settings was closed and the window hidden. No peer was saved and all Windows test processes were stopped. The headless launch did not gain foreground focus under Windows foreground restrictions; Start-menu activation and visible notification presentation still need a user check.
- Android's ignored registrant was regenerated through Bootstrap with JNI/scanner registration before the successful debug build. The APK installed on the test phone; launch returned `Status: ok`, the process remained alive, and filtered logcat showed no fatal, registrant, JNI or Dart startup errors. Live main-screen HTTP pairing request/status/cancel passed without saving a peer or releasing a key.
- An additional Android background request reached the live app, but its pairing notification was not observed before the test phone disconnected from ADB; notification delivery/activation remains unverified on hardware. No other attached device was substituted. Android keeps passive sockets only while its process and network remain available, with no foreground service or guarantee against Doze/OEM suspension.

Trial evidence and install manifest remain local under `.tmp/trial2-*` and `.tmp/allium.json`; no verification credentials or pairing capabilities are included in this document.

## Trial 3: image import and Android foreground sync (2026-12-02)

- Unsupported local image imports now use Flutter's decoder and become PNG before hashing; PNG/JPEG/GIF/WebP imports retain their original bytes and synchronized blobs retain strict hash/format validation. Both encoded input and normalized PNG are limited to 20 MiB. Windows copied image files are tried before plain text. Codec availability is platform-dependent: HEIC/AVIF/TIFF are supported only where Flutter's native decoder accepts them; non-whitelisted animations import their first frame.
- Windows secondary activation now emits the normal open event with no informational snackbar; the existing per-user mutex and show/restore/focus implementation remain intact.
- Android Settings adds Background sync below Notifications. Configuration saves auto-enable it after peer/folder setup unless the user explicitly chose a value. A native dataSync foreground service retains the existing cached Flutter engine in process and uses a low-importance, sound/vibration-free channel. Both timeout callback variants immediately remove the notification and stop the service. Android background-start restrictions, Doze/OEM scheduling, force-stop/process death and Android 15+ dataSync time budgets still apply; this is not an unlimited/restarting background daemon.
- `dart analyze`: no issues; `dart format --output=none --set-exit-if-changed lib test`: 19 files unchanged; `flutter test --no-pub`: 37 passed. New coverage includes BMP-to-PNG import, invalid/oversized rejection, original-format preservation, Windows copied-file fallback, fresh/migrated configuration defaults, first-peer/folder auto-enable and persisted manual override. One initial parallel run hit the pre-existing UDP discovery test's external-peer interference; rerunning after stopping the local Allium instance passed.
- Clean/Bootstrap regenerated the Android registrant with JNI/JNI Flutter/scanner entries. Windows release packaging and Android debug builds passed; the existing file_picker/pasteboard legacy Kotlin plugin warning remains. Package output is now selectable through `tools/Package.ps1 -OutputDirectory`, retaining `dist` as its default.
- Local Scoop installation is `0.1.0-trial.3`; installed executable and release executable SHA-256 both equal `42fb6cce4b9aa6207d49862c2fb2cece439923d24f9bfa7642bbfcbba444d897`. The packaged ZIP under `.tmp/trial3-package/` has SHA-256 `966db8582499cbebdda8956b9520b3cf5364dbd516bd1ede28541d7b961ea71e`. No remote bucket/release changed; no Windows Allium process was left running.
- The debug APK installed on Android 14 phone `QV7708SZCK` (target SDK 36) and launched cleanly; app-PID logcat had no fatal/Dart/JNI errors. The Settings screenshot confirms the Android-only switch is below Notifications and initially off with no peers. A temporary localhost-only test peer triggered automatic foreground-service startup even with POST_NOTIFICATIONS denied; dumpsys confirmed `isForeground=true`, dataSync type `00000001`, channel `background_sync`, `sound=null`, `vibrate=null` and `defaults=0`.
- Another worker owned foreground phone acceptance during this run. On the coordinator's instruction, further UI toggle, notification-tap and Activity/task-retention checks were skipped rather than contending for the device. The original private Allium configuration was restored, the temporary peer/backup removed, and Allium was force-stopped without taking foreground UI. Service timeout behavior is implemented/compiled but not time-budget-tested on Android 15+ hardware.

Evidence remains local under `.tmp/trial3-*` and `.tmp/allium.json`; no app keys or pairing capabilities are included here.

## Android Send acceptance (0.3.1)

**Release gate:** use an empty app profile, a disposable Android emulator/device and a separate Windows inbox with test-only TLS identities. Do not use an existing user's cards, ADB server, pairing credentials or downloads. Verify the same task against 0.3.0 and the candidate. A settings toggle, notification or successful HTTP response is not proof of receipt.

1. Pair the test devices. Add an unrelated card, a different file and an equal-content alias. Confirm **Send** once for a new file larger than 20 MiB. Do not tap Settings → Start. Try Home immediately after Send, then repeat midway with Home, another app and sleep. Delay the connection beyond 15 seconds. Leave the phone alone until the computer finishes. Test both a receiver GET and a sender PUT.
2. Inspect the test peer's authenticated records and file responses. Only the selected IDs and their bytes should be available during the Send pass, including overlapping explicit sends. Do not import peer records into the sender. Later grants must not gain access. Check the ongoing notification, both Stop actions, app/system denial, idle expiry, OS timeout and no service resurrection on foreground return or restart.
3. Verify progress past 900 seconds **while bytes are still moving**. Also throttle the receiving disk so the socket buffers fill. Duplicate record polls must not count as work. Include a 0.3.0 peer which sends no write hints. If Android or the network stops the pass, preserve the sender's card and the receiver's checkpoint. Retry after reconnecting and reopening. Record the first 206 Range or PUT Content-Range, compare it with the last contiguous valid MiB, and check the final SHA-256 independently. No Copy, Share or Download before verification. The originals and sender copy must be intact; only the verified file, not `.part` or `.blocks`, should remain on the receiver after completion.
4. Confirm the service exits on acknowledgement and stays off after setup, pairing, reboot and idle relaunch. Test manual Start separately. Never use the old `--cap` HTTP driver as a Send acceptance gate.

```sh
flutter test test/send_scope_test.dart test/resume_test.dart test/large_files_test.dart test/disconnected_reads_test.dart test/inbox_features_test.dart test/import_background_test.dart
flutter test --dart-define=ALLIUM_SLOW_DISK=true test/send_scope_test.dart --plain-name 'a slow receiver'
```

The first command exercises isolated TLS, checkpoint recovery, card selection, acknowledgement and UI states; the second paces the first 4 MiB in 128 KiB batches at 4.25 seconds per batch. These tests do not replace device lifecycle or notification checks. See [platform limits and recovery](ANDROID-SESSIONS.md).

## Remaining manual checks

- Windows shortcut, blur/Escape hiding, staying open after creation, and tray Exit.
- Windows text/image clipboard exchange, notification display/activation, and Do Not Disturb behavior.
- Android cold/warm share delivery for text, links, single images and multiple images.
- Android 13+ notification permission granted/denied, preference toggle and activation.
- Android Downloads and document-tree permission persistence after restart.
- Hardware input methods, Windows Enter/Shift+Enter, Android newlines, link activation, edit dimensions and drag-based expiry.
- LAN / Tailscale across multiple physical devices, real Syncthing, sleep/resume, interruption and image transfer.
- Windows 380×548 and narrow Android layouts, keyboards, font scaling and icons against the prototype.

LAN HTTP is plaintext. Unlimited Android continuous background execution, foreground-service Activity recreation/timeout hardware checks, production signing and store distribution remain outside the validated release scope.
