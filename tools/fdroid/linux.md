# Isolated Linux rehearsal

These are upstream packaging experiments, not F-Droid CI or approval. The disabled metadata targets the #61 merge `863e45d9dbb6f282df855085ec9562f8566f85ec`, **not** a release. It includes the local scanner and encrypted LAN protocol. The earlier #65 pin `701cdb1ab849b4911bd0b79c94bbdb047637ffcb` is a control only. Recheck the selected release tag.

## Integrated results at `863e45d9`

Ran the disabled pin through a fresh detached clone, a Git export and the #49 `--single` entry point in the same isolated Linux toolchain as the earlier control. Flutter precache and enforced Pub resolution succeeded; the actual build used offline Pub and Gradle caches. One build of this revision, **not** a repeatability or signed-APK comparison.

| Integrated input/output | SHA-256 |
| --- | --- |
| Prepared source ZIP (UTC) | `fdfb99d0c26729c9a37c76a7420f7c52c3834541f9e5fa1b2e69a9c2b451358a` |
| Checkout Pub lock | `d9e2e39043fb34dd55397cae451c565729b646a2b20cf00189091333d656ca57` |
| Exported Pub lock (CRLF) | `3ea3b18023717d829afab9e18c35ec021ccd060c96467a15d82d39d176dc63af` |
| Unsigned ARM64 APK, 21,057,865 bytes | `f819d3bb2a82db905c04a19ae7f59ef06023f730b9ece9523947d0871b65674a` |
| Incidental unsigned AAB, 20,253,471 bytes | `9b9096a9ad3fa0d439b6bf7fce34c48dcf9d527100db9e1ae1003198258d4b62` |

**Changed from #65:** both output hashes changed. `aapt dump xmltree` and the merged manifest now show `usesCleartextTraffic=false`, `allowBackup=false` and `fullBackupContent=false`; #65 explicitly allowed cleartext. The listing now describes encrypted LAN sync and the need to update and re-pair both devices after a plaintext version. This is not a network or migration test.

The [Pub inventory](pub.tsv) grew from 95 to 100: new direct `basic_utils` 5.8.2 and transitive `archive` 4.8.3, `convert` 3.1.2, `pointycastle` 4.0.0 and `posix` 6.5.4. `ffi` 2.2.0 and `win32` 5.15.0 became direct without version changes. The new packages' root license texts and the local scanner's original BSD notice were found in the APK's decompressed `NOTICES.Z`. The scanner resolved to `../third_party/qr_code_scanner_plus`, not a hosted package.

**Unchanged:** `dev.nekoium.allium` 0.2.4+8, ARM64 only, minimum/target/compile API 29/36/37, permission set below, 83 APK entries, one DEX, the same three native library names and no `.tflite`. The raw AGP report was byte-identical to the #65 report below. All 55 available digests matched cached artifacts; the [61-row normalized list](maven.txt) was unchanged. `fdroid scanner -e` and the #65 runtime graph/manifest/R8/APK audit both returned 0. Eight F-Droid tooling tests and six #49 tests passed. No new release tag, F-Droid server build or distribution decision.

## Earlier control at `701cdb1a`

A clean, detached Linux checkout using the prepared caches and #49 `--single` produced the following **unsigned** outputs. The separate online cache warm-up produced the same two hashes. They shared a toolchain and caches; this was not the independent #49 pair, a rebuild of a published APK, or a run on F-Droid's build server.

| Output | SHA-256 |
| --- | --- |
| ARM64 APK | `c52d750d756e7d5834e2a978c451e54cc93461e4754822051fb8319e6cddb442` |
| Incidental AAB | `a353478be633824cd3740ac002877dd07194053ce9250e067f0dc15b1c7763fe` |
| Raw SDK dependency report | `0d90b53d80f62a9d38bb7658bc57fe9e18bfc0125ede1e4c15c3ea0c506d9af6` |

- `aapt dump badging`: `dev.nekoium.allium`, `0.2.4` / 8, ARM64 only, minimum API 29, target 36, compile 37. `dump permissions` showed Internet, camera, notifications, foreground service and data sync, and the package's dynamic-receiver permission. The earlier merged manifest allowed cleartext traffic.
- `fdroid scanner -e` and `tools/check-android-scanner.sh release` both returned 0. The latter checks the runtime graph, manifest, R8 mapping and packaged contents with its two AndroidX picker-string exceptions. The APK had 83 entries, one DEX, no `.tflite`, and only `libapp.so`, `libflutter.so` and `libdartjni.so` under `lib/arm64-v8a/`. Confirmed the complete scanner LICENSE in decompressed `NOTICES.Z`. No hardware pairing or AAB scanner test here.
- [61 unique AGP coordinates](maven.txt), including JourneyApps 4.3.0 and ZXing Core 3.5.4. Matched all 55 reported digests to files in the isolated Gradle cache. Six absent digests are `-`, not approvals. This compares the reported inputs with the cache; it does not prove provenance of all transitives or build tools.

## Toolchain receipts

Unprivileged WSL2 x86-64; disposable Linux home, SDK, caches and output on the Linux filesystem. No release credentials, signing steps or publishing. Git 2.53.0, Python 3.14.4, fdroidserver 2.4.6, PyYAML 6.0.5. The following are archive SHA-256 values, **not** hashes of installed directories.

| Input | SHA-256 |
| --- | --- |
| Flutter Linux 3.50.1 / Dart 3.14.0 | `4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678` |
| Temurin Linux x64 JDK 25.0.5.1+2 | `760f91b22c3efc9bd1b64ff950598231be82928cc807e30691a0e7a2995a62c0` |
| Gradle 9.5.0 binary distribution | `553c78f50dafcd54d65b9a444649057857469edf836431389695608536d6b746` |
| Android command-line tools 24.0 (`17093898`) | `c71a5ad028f8cd0ed744b0876beb0007f93d082a7ba3e215685bb2b6420da9d3` |
| Android platform 34 rev 3 | `16fdb74c55e59ae3ef52def135aec713508467bd56d7dabcd8c9be31fa8b20f3` |
| Android platform 35 rev 2 | `0988cacad01b38a18a47bac14a0695f246bc76c1b06c0eeb8eb0dc825ab0c8e0` |
| Android platform 36 rev 2 | `37607369a28c5b640b3a7998868d45898ebcb777565a0e85f9acf36f29631d2e` |
| Android platform 37.0 rev 2 | `840b23e827f96e64aea4c89a1194aac3dc5f6bad37edb231c5c795d890330e8d` |
| Android build tools 36.0.0 | `5d9ac77fb6ff43d9da518a337b4fcf8f9097113df531d99ccefe80ef7ce8250b` |
| Android NDK 28.2.13676358 | `dfb20d396df28ca02a8c708314b814a4d961dc9074f9a161932746f815aa552f` |
| Android CMake 3.22.1 | `9196644852a978012caf7a4067ba1898debf6cc204c3341562771e31080d6869` |

Verified Flutter, JDK and Gradle mirror downloads against SHA-256 from the [Flutter release index](https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json), [Adoptium API](https://api.adoptium.net/v3/assets/latest/25/hotspot?architecture=x64&image_type=jdk&os=linux) and [Gradle checksum](https://services.gradle.org/distributions/gradle-9.5.0-bin.zip.sha256), respectively. Mirrors used were Flutter China, Tsinghua and Huawei Cloud. For Android, checked the Google repository downloads against [Google's index](https://dl.google.com/android/repository/repository2-3.xml) (published SHA-1), then recorded SHA-256 locally. Confirmed Flutter Git HEAD `ae9b586f34a8443573f82ef57c3bf914a908cbf7` and engine revision `4d35714800b9266b6693a58e1225ecd7e9e45ed7`. Only the listed Android packages were selected. The JDK patch level differs from the Windows measurements.

A raw 37.0 platform ZIP alone failed AGP resolution (`Failed to find target with hash string 'android-37.0'`). The isolated SDK needed `package.xml`. Provisioning just that target with `android --no-metrics --sdk="$ANDROID_HOME" sdk --ignore-outdated-xmls install 'platforms;android-37.0@2'` (Android CLI 1.1.17205650) produced an otherwise identical tree and resolved the error. Do not use blanket license acceptance.

## Source checks

`fdroid lint dev.nekoium.allium` returned 0 for the #61 and #65 merges, the historical #60 baseline and separate disposable copies without `disable`. A local disabled probe with only the commit and hold text changed to identify PR #65 also passed. These were metadata-only checks. The source scan used `fdroidserver.scanner.scan_source` with built-in signatures, default build rules and no ignore list, on disposable trees before fetching dependencies:

| Source | Unprepared | Prepared checkout | Prepared #49 export |
| --- | --- | --- | --- |
| `06720516` | 1 | 0 | 0 |
| `de26377e` | 1 | 0 | 0 |
| `701cdb1a` | 1 | 0 | 0 |
| `863e45d9` | 1 | 0 | 0 |

To repeat the prepared scans, run `python3 /path/to/Allium/tools/fdroid/check.py --linux-scan /absolute/new/scan-directory` from the disposable lint workspace with fdroidserver installed. The helper never executes commands from the YAML. It mirrors the checked removal and export rule in a new clone and scans both source trees. The helper uses UTC for Git ZIP timestamps, like the verifier. The scanned and built source ZIPs compared byte-for-byte equal.

The sole finding on each original export was `gzip file archive` at `tools/android_verify/evidence/comparisons.json.gz` (SHA-256 `716012ad072175ecac9e0f6db385948ed38e6da3774f331ed7bb7bea4dbef2cf`). Decompression and JSON parsing confirmed five comparison reports, not runtime inputs. The recipe removes **only** that historical evidence from the checkout and sets a local Git `export-ignore` attribute for the same path in the disposable clone. This matters because #49 builds committed HEAD. Checked that `git -c core.autocrlf=true archive --format=zip HEAD` no longer includes the report. No upstream deletion or scanner exception. A clean source scan missed the old ML Kit dependency too: it cannot replace checks of resolved plugins, Maven inputs or packaged code.

For the initial `de26377e` probe, independently checked all 90 hosted Pub archive SHA-256 values against its committed lock (pub.dev or Flutter China mirror). The 89 unchanged hosted dependencies remain in the #65 merge; the scanner is no longer hosted.

### Patched path dependency

The #65 pin reproduced the same 95-row inventory and scanner tree as both path-dependency probes. #61 retains this scanner tree but adds five Pub packages. `flutter pub get --enforce-lockfile` passed without a lock change. The prepared UTC #65 merge ZIP SHA-256 is `5d1ce0f1538488c4d97c155a4b6356c967abbfb02745334878c2b9fd4cbd0f42`. Eight `tools/fdroid` and six `tools/android_verify` unit tests passed.

The earlier probe `d054730cfdc7557b71daea5510fb1c1437eeb909` and its main refresh `17b438c8230ef49eefc114e8488382b17d4f4faf` have the same lock and scanner tree (`afeb4d52e1e59519eae25e309a2bbc9232b5c158`). Both passed disposable metadata lint and prepared checkout/export scans.

- Compared the selected upstream files in the `qr_code_scanner_plus` 2.5.0 Pub archive (SHA-256 `f5565688d37aac4af50eb8374b3fb3f0866987b982f33bf05fcfe742af849312`) with the import at `65c596dee347d415537ce29c34d312fb199f44fc` per the candidate's `docs/ANDROID-SCANNER.md`: byte-identical. The local lifecycle changes affect `QRView.kt`, `QrActivityLifecycleCallbacks.kt`, `QRView.swift` and `qr_code_scanner.dart`. The upstream archive digest does **not** identify the patched tree.
- Both regenerated inventories contain 89 hosted, five SDK and one local package. `inventory.py` recognizes only the reviewed relative path `third_party/qr_code_scanner_plus`, checks the name and version against its own manifest and pins the original Julius Canute BSD-2-Clause notice (`29ebfdaaffe25beb2bbeea9978fd11923376ff764bdced451a000d7523e8b4be`). Keep its copyright, conditions and disclaimer in source and in distributed notices. The app's MIT license does not replace it.
- `flutter pub get --offline --enforce-lockfile` resolved the scanner to `../third_party/qr_code_scanner_plus`, not the hosted copy, in the `d054730c` probe and the #65 build. Pre-#61 lock SHA-256: `58e3f05a9e3695e6146f02e9089b122bd74de24f7bc8b0e31b7d003e5fd0e081` (checkout), `afc119081360ec1bf5558fb08cb565d714722671027f9cc27d1b93507f65f632` (CRLF export).

## Build setup

`flutter precache --android` and `flutter pub get --enforce-lockfile` succeeded in the initial `de26377e` environment. Flutter's own tool packages were preloaded against `packages/flutter_tools/pubspec.lock` (101 archive hashes) and resolved with `dart pub get --offline --enforce-lockfile` in that SDK subdirectory. The candidate checkout lock SHA-256 was `9546e1e71fe18f8da22692f44d6ac09a188d468e6af7886b663786cf86e3dfb3`. #49's CRLF export used `853b05fef8b37a4319ff8df8948bc0894bdc6b78a7679d8e88adf527fbb7ee03`, unchanged by `flutter pub get --offline --enforce-lockfile`.

The offline verifier requires a separate dependency warm-up. For this run `export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn` was set for both warm-up and offline build. Both Flutter Maven JAR hashes matched the prior Windows inventory. Gradle keys caches by repository URL: using the default origin with this mirror cache failed offline resolution of the ARM64 engine. The mirror is not required for separately provisioned default-origin caches. In a disposable clone prepared as above, prefetch AGP 9.3.1 and Kotlin 2.4.20 from the project's repositories. Use `tools/android_verify/build.py`'s `export` and `prepare` on a fresh export. From its `android/` directory the online cache preparation command is:

```sh
"$GRADLE" --no-build-cache --max-workers=3 -Ptarget-platform=android-arm64 \
  -Ptrack-widget-creation=false -Pdisable-abi-filtering=true \
  -Pandroid.builder.sdkDownload=false :app:verifyUnsigned
```

The command above is not the offline build. For the measured clean runs, from the tooling checkout, with the same isolated SDK and caches and a new absolute `$WORK` path:

```sh
python3 tools/fdroid/check.py --linux-build "$WORK"
OUT="$WORK/checkout/out/a"
AAPT="$ANDROID_HOME/build-tools/36.0.0/aapt"
"$AAPT" dump badging "$OUT/unsigned.apk"
"$AAPT" dump permissions "$OUT/unsigned.apk"
"$AAPT" dump xmltree "$OUT/unsigned.apk" AndroidManifest.xml
(cd "$DATA" && fdroid scanner -e "$OUT/unsigned.apk")
python3 tools/fdroid/sdk_report.py "$OUT/source/build/app/outputs/sdk-dependencies/release/sdkDependencies.txt" | diff -u tools/fdroid/maven.txt -
(cd "$OUT/source/android" && "$GRADLE" --offline --no-build-cache --max-workers=3 \
  -Ptarget-platform=android-arm64 -Ptrack-widget-creation=false -Pdisable-abi-filtering=true \
  :app:dependencies --configuration releaseRuntimeClasspath > "$WORK/graph.txt")
cmp "$OUT/unsigned.apk" "$OUT/source/build/app/outputs/flutter-apk/app-release.apk"
(cd "$OUT/source" && bash tools/check-android-scanner.sh release "$WORK/graph.txt")
```

Keep host logs and artifacts private. The graph command is a post-build inspection, not a release invocation. No scanner exception, key or upload was added to the recipe.
