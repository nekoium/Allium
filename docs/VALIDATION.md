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
