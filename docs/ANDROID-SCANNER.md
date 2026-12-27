# Android pairing scanner

All Android channels use the same offline QR reader. There is no flavor switch, second application ID or model download. Build `flutter build apk --debug` for development; use the normal [release build](ANDROID-RELEASE.md) for distribution or the [unsigned verification export](../tools/android_verify/README.md) for packaging experiments. The application ID remains `dev.nekoium.allium`. Updating in place requires a compatible signing certificate and version code. A differently signed distributor build cannot replace an installed APK; uninstalling can lose local cards, configuration and pairings. This change does not establish F-Droid eligibility or reproducibility.

## Choice and privacy

| Option | Offline behavior and maintenance | Pairing |
| --- | --- | --- |
| Previous `mobile_scanner` 7.5.0 | Actively developed, BSD-3-Clause wrapper, but the bundled Android decoder includes proprietary ML Kit and Play services components. The unbundled alternative relies on Play services for model delivery. | Camera and Nearby; bundling works offline but does not remove the SDKs. |
| `qr_code_scanner_plus` 2.5.0 | [BSD-2-Clause wrapper](https://pub.dev/packages/qr_code_scanner_plus/license), Java ZXing on Android, system AVFoundation on iOS. [Maintenance-only](https://pub.dev/packages/qr_code_scanner_plus); retest camera lifecycle and focus on OS/Flutter upgrades. | Same QR-only camera flow, no external scanner app or network decoder. |
| Camera-free flavor | No camera dependency but a second build to maintain and test. | Nearby still works; loses direct QR pairing across networks without broadcast discovery. |

Android requests camera access only on **Scan QR**. Frames stay on device. The scanner returns one string to Settings, not a trusted peer. The existing decoder validates `allium://pair?v=1`, rejects self-pairing and shows Cancel/Connect. Only Connect starts the existing network exchange. Treat QR images as credentials. Camera hardware is optional; close the scanner and use **Nearby → Pair**, compare both codes and choose **Allow** on the receiver. The manual path needs discovery; it is not a new key-entry form.

## Runtime inventory

Debug and release use the same scanner and plugin set. `pubspec.lock` pins Flutter packages; each package's `LICENSE` is available in its pub archive. Flutter packages the scanner's copyright and license in `assets/flutter_assets/NOTICES.Z`.

- The plugin uses [JourneyApps ZXing Android Embedded 4.3.0](https://repo.maven.apache.org/maven2/com/journeyapps/zxing-android-embedded/4.3.0/zxing-android-embedded-4.3.0.pom), [ZXing Core 3.5.4](https://repo.maven.apache.org/maven2/com/google/zxing/zxing-parent/3.5.4/zxing-parent-3.5.4.pom) and [AndroidX AppCompat 1.8.0](https://dl.google.com/dl/android/maven2/androidx/appcompat/appcompat/1.8.0/appcompat-1.8.0.pom) (Apache-2.0). `com.google.zxing` is not Play services. `qr` 3.0.3 (BSD) still renders codes.
- Other Android registrations: `file_picker` 11.0.3 (MIT), `pasteboard` 0.4.0 (Apache-2.0), `flutter_plugin_android_lifecycle` 2.0.35, `jni` 1.2.1, `jni_flutter` 1.1.0 and `url_launcher_android` 6.3.35 (BSD). `path_provider_android` 2.3.1 uses Dart/JNI. No scanner registration on Windows or macOS.
- The runtime graph also includes the Flutter embedding/engine, AndroidX, Kotlin and coroutines, annotations, ReLinker 1.4.5, Guava `listenablefuture` 1.0 and JSpecify 1.0.0. This is a scanner dependency review, not a license certification of the SDK toolchain. Keep the exact graph and Flutter notices with each packaging review.

## Recheck from a clean source export

Use Flutter 3.50.1, Java 25 and Android SDK 37. Run from the project root with Bash, grep and unzip. On Windows use `tools/Bootstrap.ps1` if plugin symlinks are unavailable. Use UTF-8 for the report; substitute `gradlew.bat` where needed.

```sh
flutter pub get --enforce-lockfile
flutter build apk --debug --no-pub
(cd android && ./gradlew :app:dependencies --configuration debugRuntimeClasspath) > build/debug.txt
bash tools/check-android-scanner.sh debug build/debug.txt
```

Repeat with `--release`, `releaseRuntimeClasspath`, `release` and `build/release.txt` using a disposable local test key, not distribution credentials. Review the listed libraries/assets, the generated Android registrant and any new graph entries, not just the exit code. The check scans the graph, merged manifest, APK entries and decompressed contents (including DEX), plus release R8 mapping. Marker matching alone cannot identify arbitrary repackaged code. AndroidX Activity 1.9.0 contains two fallback photo-picker intent strings (`com.google.android.gms.provider.action.PICK_IMAGES` and `com.google.android.gms.provider.extra.PICK_IMAGES_MAX`) in its `classes.jar`. These survive in debug DEX, not release; they are not GMS class implementations.

## Verification for #48

Clean tracked-source exports on Windows, shared dependency caches, debug and disposable-key release APKs (min API 29, target 36, compile 37). Both graphs resolved. Both manifest and APK checks passed. The previous APK failed the marker check with ML Kit/GMS classes, `libbarhopper_v3.so` and TFLite models. New native payloads: `libflutter.so` and `libdartjni.so` for armv7, arm64 and x86_64, plus `libapp.so` in release or the arm64 Vulkan validation layer in debug. Assets were Flutter application resources, snapshots in debug and baseline profiles in release. No native scanner binaries, models or GMS services were found.

On an isolated API 34 AOSP x86_64 emulator without Google packages, the debug app denied camera access once and returned to Settings. With camera still denied, a synthetic loopback announcement exposed a Windows test peer in Nearby. Matching codes, Cancel with no saved peer, then Pair/Allow and sync worked. After granting access, the emulator rear camera read a synthetic QR image; Cancel saved nothing, a second scan and Connect saved the peer on both sides. Windows used the real `PairingService`, `PeerSync` and fresh stores in a Flutter test process via ADB reverse, not the desktop GUI. Physical camera, real LAN broadcast, Windows GUI and iOS hardware remain separate checks. Never publish live pairing QR screenshots.
