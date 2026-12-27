# Isolated Linux rehearsal

These are upstream packaging experiments, not F-Droid CI or approval. The disabled metadata targets the #60 merge, **not** a release. The #48 probe used unmerged `de26377eae2696b32a9ce0002f5acfdd2de5f7fb` from PR #65. Its scanner and dependencies may still change. Repeat all checks on the selected integrated commit.

## Toolchain receipts

Unprivileged WSL2 x86-64; disposable Linux home, SDK, caches and output on the Linux filesystem. No release credentials, signing steps or publishing. Git 2.53.0, Python 3.14.4, fdroidserver 2.4.6, PyYAML 6.0.5. The following are archive SHA-256 values, **not** hashes of installed directories.

| Input | SHA-256 |
| --- | --- |
| Flutter Linux 3.50.1 / Dart 3.14.0 | `4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678` |
| Temurin Linux x64 JDK 25.0.5.1+2 | `760f91b22c3efc9bd1b64ff950598231be82928cc807e30691a0e7a2995a62c0` |
| Gradle 9.5.0 binary distribution | `553c78f50dafcd54d65b9a444649057857469edf836431389695608536d6b746` |
| Android platform 34 rev 3 | `16fdb74c55e59ae3ef52def135aec713508467bd56d7dabcd8c9be31fa8b20f3` |
| Android platform 35 rev 2 | `0988cacad01b38a18a47bac14a0695f246bc76c1b06c0eeb8eb0dc825ab0c8e0` |
| Android platform 36 rev 2 | `37607369a28c5b640b3a7998868d45898ebcb777565a0e85f9acf36f29631d2e` |
| Android platform 37.0 rev 2 | `840b23e827f96e64aea4c89a1194aac3dc5f6bad37edb231c5c795d890330e8d` |
| Android build tools 36.0.0 | `5d9ac77fb6ff43d9da518a337b4fcf8f9097113df531d99ccefe80ef7ce8250b` |
| Android NDK 28.2.13676358 | `dfb20d396df28ca02a8c708314b814a4d961dc9074f9a161932746f815aa552f` |
| Android CMake 3.22.1 | `9196644852a978012caf7a4067ba1898debf6cc204c3341562771e31080d6869` |

Verified Flutter, JDK and Gradle mirror downloads against SHA-256 from the [Flutter release index](https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json), [Adoptium API](https://api.adoptium.net/v3/assets/latest/25/hotspot?architecture=x64&image_type=jdk&os=linux) and [Gradle checksum](https://services.gradle.org/distributions/gradle-9.5.0-bin.zip.sha256), respectively. Mirrors used were Flutter China, Tsinghua and Huawei Cloud. For Android, checked the Google repository downloads against [Google's index](https://dl.google.com/android/repository/repository2-3.xml) (published SHA-1), then recorded SHA-256 locally. Confirmed Flutter Git HEAD `ae9b586f34a8443573f82ef57c3bf914a908cbf7` and engine revision `4d35714800b9266b6693a58e1225ecd7e9e45ed7`. Only the listed Android packages were selected. The JDK patch level differs from the Windows measurements.

## Source checks

`fdroid lint dev.nekoium.allium` returned 0 for the disabled baseline and a separate disposable copy without `disable`. A local disabled probe with only the commit and hold text changed to identify PR #65 also passed. These were metadata-only checks. The source scan used `fdroidserver.scanner.scan_source` with built-in signatures, default build rules and no ignore list, on disposable trees before fetching dependencies:

| Source | Unprepared | Prepared checkout | Prepared #49 export |
| --- | --- | --- | --- |
| `06720516` | 1 | 0 | 0 |
| `de26377e` | 1 | 0 | 0 |

To repeat the prepared scans, run `python3 /path/to/Allium/tools/fdroid/check.py --linux-scan /absolute/new/scan-directory` from the disposable lint workspace with fdroidserver installed. The helper never executes commands from the YAML. It mirrors the checked removal and export rule in a new clone and scans both source trees. The prepared Git ZIPs had SHA-256 `f4744086c9da18c7c8d4a8b86acc128afcc5e95a2d2a298351f96919ad136fb7` (#60) and `f9c6852552f6edf3f6923cad21d891937b40ef1b3634306d40b3f370dedd69ad` (#65 probe).

The sole finding on each original export was `gzip file archive` at `tools/android_verify/evidence/comparisons.json.gz` (SHA-256 `716012ad072175ecac9e0f6db385948ed38e6da3774f331ed7bb7bea4dbef2cf`). Decompression and JSON parsing confirmed five comparison reports, not runtime inputs. The recipe removes **only** that historical evidence from the checkout and sets a local Git `export-ignore` attribute for the same path in the disposable clone. This matters because #49 builds committed HEAD. Checked that `git -c core.autocrlf=true archive --format=zip HEAD` no longer includes the report. No upstream deletion or scanner exception. A clean source scan missed the old ML Kit dependency too: it cannot replace checks of resolved plugins, Maven inputs or packaged code.

For PR #65, independently checked all 90 hosted Pub archive SHA-256 values against its committed lock (pub.dev or Flutter China mirror). Regenerating `inventory.py` in the probe changed only `mobile_scanner` → `qr_code_scanner_plus` 2.5.0. No candidate inventory replaces the baseline snapshot until integration.

## Candidate build setup

`flutter precache --android` and `flutter pub get --enforce-lockfile` succeeded in the disposable candidate environment. Flutter's own tool packages were preloaded against `packages/flutter_tools/pubspec.lock` (101 archive hashes) and resolved with `dart pub get --offline --enforce-lockfile` in that SDK subdirectory. The candidate checkout lock SHA-256 was `9546e1e71fe18f8da22692f44d6ac09a188d468e6af7886b663786cf86e3dfb3`. #49's CRLF export used `853b05fef8b37a4319ff8df8948bc0894bdc6b78a7679d8e88adf527fbb7ee03`, unchanged by `flutter pub get --offline --enforce-lockfile`.

The offline verifier requires a separate dependency warm-up. In a disposable clone prepared as above, prefetch AGP 9.3.1 and Kotlin 2.4.20 from the project's repositories. Use `tools/android_verify/build.py`'s `export` and `prepare` on a fresh export. From its `android/` directory the online cache preparation command is:

```sh
"$GRADLE" --no-build-cache --max-workers=3 -Ptarget-platform=android-arm64 \
  -Ptrack-widget-creation=false -Pdisable-abi-filtering=true \
  -Pandroid.builder.sdkDownload=false :app:verifyUnsigned
```

This is not an offline build or a distributor bootstrap. Use a different, new checkout for `check.py --linux-build` and inspect the resulting APK independently.
