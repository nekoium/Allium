# Android pairing scanner

All Android channels use the same offline QR reader. There is no flavor switch, second application ID or model download. Build `flutter build apk --debug` for development; use the normal [release build](ANDROID-RELEASE.md) for distribution or the [unsigned verification export](../tools/android_verify/README.md) for packaging experiments. The application ID remains `dev.nekoium.allium`. Updating in place requires a compatible signing certificate and version code. A differently signed distributor build cannot replace an installed APK; uninstalling can lose local cards, configuration and pairings. This change does not establish F-Droid eligibility or reproducibility.

## Choice and privacy

| Option | Offline behavior and maintenance | Pairing |
| --- | --- | --- |
| Previous `mobile_scanner` 7.5.0 | Actively developed, BSD-3-Clause wrapper, but the bundled Android decoder includes proprietary ML Kit and Play services components. The unbundled alternative relies on Play services for model delivery. | Camera and Nearby; bundling works offline but does not remove the SDKs. |
| `qr_code_scanner_plus` 2.5.0 | [BSD-2-Clause wrapper](https://pub.dev/packages/qr_code_scanner_plus/license), Java ZXing on Android, system AVFoundation on iOS. [Maintenance-only](https://pub.dev/packages/qr_code_scanner_plus); retest camera lifecycle and focus on OS/Flutter upgrades. | Same QR-only camera flow, no external scanner app or network decoder. |
| Camera-free flavor | No camera dependency but a second build to maintain and test. | Nearby still works; loses direct QR pairing across networks without broadcast discovery. |

Android requests camera access only on **Scan QR**. Frames stay on device. The scanner returns one string to Settings, not a trusted peer. Settings hands the unmodified payload to `decodePairingQr` for format and version checks, rejects self-pairing and shows Cancel/Connect. Only Connect starts the existing network exchange. Current QR images disclose public device details and a certificate fingerprint, not a grant. Keep earlier 0.2.4 QR images private because they contain credentials. Camera hardware is optional; close the scanner and use **Nearby → Pair** instead. With [encrypted pairing](security/README.md), compare all six groups and choose **Allow** on both devices for either route. The manual path needs discovery; it is not a new key-entry form.

## Local lifecycle patch

The upstream scanner leaves per-view method handlers registered after navigating back. A late frame can write to a closed Dart stream, and the Android messenger can retain the old view and Activity for the cached engine's lifetime. [The local path dependency](../third_party/qr_code_scanner_plus) unregisters Dart, Android and iOS handlers, disables buffering on retired view channels, cancels pending starts and releases camera callbacks. No change to barcode libraries, native registration names or the iOS podspec. Do not switch back to hosted 2.5.0 without a replacement fix.

To verify the source, run from the repository root with Bash in a checkout containing the import commit. The first diff must be empty; the second shows only the local patch. The [BSD license](../third_party/qr_code_scanner_plus/LICENSE) is unchanged. No package cache edits are needed.

```sh
mkdir -p .tmp
work=$(mktemp -d .tmp/qr-source.XXXXXX)
mkdir "$work/upstream" "$work/import"
curl -fLsS https://pub.dev/api/archives/qr_code_scanner_plus-2.5.0.tar.gz -o "$work/qr.tgz"
echo "f5565688d37aac4af50eb8374b3fb3f0866987b982f33bf05fcfe742af849312  $work/qr.tgz" | sha256sum -c - || exit 1
tar -xzf "$work/qr.tgz" -C "$work/upstream" LICENSE pubspec.yaml lib android/build.gradle android/src ios/qr_code_scanner_plus.podspec ios/qr_code_scanner_plus
git -c core.autocrlf=false archive 65c596dee347d415537ce29c34d312fb199f44fc:third_party/qr_code_scanner_plus | tar -xf - -C "$work/import"
diff -ru "$work/upstream" "$work/import"
git diff 65c596dee347d415537ce29c34d312fb199f44fc HEAD -- third_party/qr_code_scanner_plus
```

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

On an isolated API 34 AOSP x86_64 emulator without Google packages, the debug app denied camera access once and returned to Settings. With camera still denied, a synthetic loopback announcement exposed a Windows test peer in Nearby. Matching codes, Cancel with no saved peer, then Pair/Allow and sync worked. After granting access, the emulator rear camera read a synthetic QR image; Cancel saved nothing, a second scan and Connect saved the peer on both sides. Windows used the real `PairingService`, `PeerSync` and fresh stores in a Flutter test process via ADB reverse, not the desktop GUI. This was the initial pairing run before the lifecycle patch and the change to two-sided approval in #61. Physical camera, real LAN broadcast, Windows GUI and iOS hardware remain separate checks. Never publish live pairing QR screenshots.

After the patch, both clean APK builds passed the audit again and contained the scanner license. `flutter test --no-pub test/qr_scanner_test.dart` drives Android and iOS platform-view mocks through four opens, alternating successful detection and Back, then sends frames to retired channels. Both variants reproduced `Cannot add event after closing` on `de26377`; both now receive no handler reply after disposal. On a fresh AOSP 34 emulator, denial, two successful scans with Cancel and two Back exits on a blank feed left no active camera client. GC-requested Android heap dumps (`am dumpheap -g`, `hprof-conv`) showed one `QRView` and one `CustomFramingRectBarcodeView` while open, zero of each after the last exit, with one Flutter engine throughout. These counts concern the native debug app, not the iOS runtime.
