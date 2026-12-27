# F-Droid packaging review — not a submission

**Disabled.** The pin includes the [#49 unsigned verifier](../android_verify/README.md), [#65 scanner replacement](../../docs/ANDROID-SCANNER.md) and [#61 encrypted LAN sync](../../docs/security/README.md) across Android channels, without a separate flavor. Repeat the [Linux build and scanner checks](linux.md) on the selected release tag. No inclusion verdict, upstream equivalence or distribution authorization.

| Source | Version | Meaning |
| --- | --- | --- |
| `v0.2.4` → `9c6fdf21bd2a4c6185ce64947ca59347e9e79ecb` | 0.2.4 / 8 | Historical tag; lacks the verification entry point. |
| `06720516e8e89be3f2d419a6ee401e3c738ff731` | 0.2.4 / 8 | Historical #60 verifier baseline with ML Kit, **not** the tag's source. |
| `701cdb1ab849b4911bd0b79c94bbdb047637ffcb` | 0.2.4 / 8 | Earlier Linux control: #65 merge with local scanner source, pre-#61. |
| `863e45d9dbb6f282df855085ec9562f8566f85ec` | 0.2.4 / 8 | Recipe pin: untagged #61 merge. Encrypted LAN protocol, **not** compatible with the plaintext release. |

Allium maintainers should review every stable `vX.Y.Z` tag against its peeled SHA, `pubspec.yaml` and APK badging, then propose metadata updates for distributor review. `Tags` reads the code from Pub and the name from the tag; automatic updates are off. Require a new tag with an increased code, refreshed evidence and explicit maintainer approval before reconsidering the hold. Keep `dev.nekoium.allium`; this rehearsal is ARM64 only, not a multi-ABI release plan.

## Listing references

The [recipe](metadata/dev.nekoium.allium.yml) contains the English listing. Proposed `zh-CN` title: **Allium**; short description: **在设备间传递文字、图片和文件**. Full description: 配对兼容设备，通过局域网加密同步临时收件箱，或使用受信任的共享文件夹。从明文局域网同步升级时，请更新两端并重新配对。清空前请保存附件。 Recheck both descriptions against the release tag. Candidate icon: `assets/allium.png`; Android screenshot references: `docs/releases/0.2.4/after-android-{copy,image}.png`. Recapture current, localized screens with synthetic content and verify redistribution rights; these historical references are not store-ready assets.

## Source and license review

Applied the [inclusion policy](https://f-droid.org/docs/Inclusion_Policy/) and [metadata reference](https://f-droid.org/docs/Build_Metadata_Reference/). A trusted download location does not establish a free license.

- Git source: [`LICENSE`](../../LICENSE) (MIT), Dart under `lib/`, Kotlin, resources and Gradle scripts under `android/`. No tracked Android JAR/AAR, native shared library, APK or submodule required. The compressed #49 evidence is JSON, not a build input. The [Linux rehearsal](linux.md) identified and tested its exact removal from both the disposable checkout and export. Windows runtime license text and desktop packaging are not Android dependencies. No private API key needed.
- [Pub inventory](pub.tsv): all 100 lock entries including development and other platforms. Five Flutter SDK packages (Flutter BSD-3-Clause plus third-party notices); 94 `https://pub.dev/packages/<package>/versions/<version>` packages; one [patched local scanner](../../third_party/qr_code_scanner_plus) with a [BSD-2-Clause notice](../../third_party/qr_code_scanner_plus/LICENSE). Its source is pinned by Git, not Pub. Run `python3 tools/fdroid/inventory.py "$PUB_CACHE" > inventory.tsv` with PyYAML and compare with the snapshot. All 94 hosted archive-hash receipts matched `pubspec.lock`; this does **not** rehash the extracted sources. Each row hashes the root LICENSE and identifies text for review (70 BSD-like hosted, 19 MIT-like, 4 Apache-like, dbus MPL-2.0, local BSD-2-Clause). Inspect complete notices, bundled code and generated `NOTICES.Z` before approval. A plugin's license does not cover its SDKs.
- [Linux Maven inventory](maven.txt): 61 coordinates at the current pin. Historical [#49 Maven inventory](../android_verify/evidence/maven.txt): 91 reported coordinates on Windows before #48, eight missing digests. AndroidX/CameraX, Kotlin/coroutines, injection and utility libraries are candidates for Apache-2.0 review, Flutter embedding/engine for BSD and bundled notices. Verify each artifact against source, POM, license and digest, including ReLinker, annotations, desugaring and build-plugin transitives not covered by this report. Check Google Maven, Maven Central, Gradle plugin and Flutter artifact origins; don't infer eligibility from the group name.
- Historical negative control: `mobile_scanner` 7.5.0 → ML Kit barcode and Play services. The [old archive evidence](../android_verify/evidence/comparisons.json.gz) includes `libbarhopper_v3.so` and three `.tflite` models. The new scanner uses JourneyApps ZXing Android Embedded 4.3.0 and ZXing Core 3.5.4 (Apache-2.0). Recheck ML Kit, Play services, ODML, Firebase and data transport at every update. Never delete packaged objects or ignore scanner findings to get a pass.
- Remaining ARM64 objects there: `libapp.so` (Dart AOT), `libflutter.so` (official engine), `libdartjni.so` (`jni` CMake; see #49 probe), `libimage_processing_util_jni.so` and `libsurface_util_jni.so` (check against CameraX AAR contents and source). Reconcile every native object after #48. Flutter and Android SDK prebuilt exceptions do not extend to arbitrary plugin blobs.
- `tools/New-Icon.ps1` generates the Allium SVG, PNG and ICO declared by Pub. Confirm launcher PNG derivation and artwork rights with the author. Review Material Icons font (Apache-2.0), Flutter shaders and `material_ui` shader against their upstream notices. Inspect generated asset/native manifests and baseline profiles; audit new assets and screenshot content separately.
- This pin uses TLS for LAN content and pairing; discovery broadcasts public device metadata and identity fingerprints. Both devices must update and re-pair after a plaintext version. Allium does not encrypt card content at rest or control shared-folder access. Review those disclosures and `KnownVuln` if any known vulnerability applies. Check optional network/service dependencies, tracking, peer discovery and background sync against the final manifests and behavior. No mandatory cloud login identified. Do not infer tracking solely from a namespace, or declare no anti-features from a negative string search.

## Rehearsal

In an isolated Linux checkout with full history, Python 3 and PyYAML, run `python3 tools/fdroid/check.py`. It checks the single disabled build, source version, update patterns, Flutter revision and output. For lint, use a disposable fdroiddata workspace with its own `config.yml`, category configuration and `srclibs/flutter.yml`:

```sh
cp tools/fdroid/metadata/dev.nekoium.allium.yml "$DATA/metadata/"
(cd "$DATA" && fdroid lint dev.nekoium.allium)
```

For the offline build, supply a private, already authorized Linux toolchain and caches (absolute `JAVA_HOME`, `ANDROID_HOME`, `FLUTTER_ROOT`, `GRADLE` executable, `PUB_CACHE`, `GRADLE_USER_HOME`). No credentials, custom Gradle init scripts or shared writable SDKs. Use the [#49 pins and flags](../android_verify/README.md#measured-inputs): OpenJDK 25, Flutter 3.50.1 at the recipe SHA / Dart 3.14.0, Gradle 9.5.0, AGP 9.3.1, Kotlin 2.4.20, platforms 34–37 (37 rev 2), build tools 36.0.0, NDK 28.2.13676358, CMake 3.22.1. Provision Android engine artifacts, locked Pub packages and reviewed Gradle artifacts first. The metadata's `prebuild` warms Flutter/Pub, **not** the offline Gradle cache. See the [isolated Linux probe](linux.md) for the separate cache setup and its limits. Ensure `gradle` on PATH resolves to the pinned executable and `ANDROID_HOME` is set on the builder.

```sh
python3 tools/fdroid/check.py --linux-build /absolute/new/private-directory
```

This clones locally, checks out the exact pin, then calls #49 `--single` (APK and incidental AAB). Only `out/a/unsigned.apk` is the recipe output. The helper checks `aapt` identity and ABI, prints SHA-256 and screens AGP coordinates and ZIP names for known blockers. `sdk_report.py` validates the AGP 9.3.1 textproto, including its library blocks, escaped 32-byte digests, dependency graph and repository tail. It also validates normalized inventories: one `group:artifact:version` and a lowercase 64-digit SHA-256 or a single `-` per line. A dash records a missing digest, not a verified dependency. Empty, corrupted or unexpected reports fail closed. This is not `fdroid build` or a comprehensive scanner. #49 exports Git HEAD with CRLF, so ordinary checkout edits do not carry into that export. The recipe and helper also set `export-ignore` in the disposable clone's `.git/info/attributes` for the historical JSON archive. Review the exact export as well as the checkout. Confirm the builder preserves Git history, the Flutter checkout and cache paths. Run a full F-Droid source/binary scan, inspect DEX, merged permissions, resources, native libraries and notices; compare with #48 and rerun the #49 pair separately. Never attach raw host logs.

### Initial results at the historical #60 pin

Unprivileged WSL2 x86-64, Git 2.53.0, Python 3.14.4, PyYAML 6.0.5, fdroidserver 2.4.6. `fdroid lint dev.nekoium.allium` returned 0 on the draft and a temporary lint-only copy without `disable` (some checks skip disabled builds). No metadata findings; environment warned that `apksigner` was absent. Used empty local config and upstream fdroiddata `config/categories.yml` (SHA-256 `aa24c898d1b24c9773cf6f09f9d17c109cce1343b12f17ce297511e230892b0c`, icon lines omitted locally) and `srclibs/flutter.yml` (`6614cf2f820f785b42db243f2660a960bc15bb4cbe5c17309a6bb7891d7405be`), not full repository CI.

Mapping, snapshot regeneration, four output tests using synthetic APKs and the #49 report (`python3 -m unittest discover -s tools/fdroid`) and six #49 Python tests passed. The first clean detached Linux checkout stopped at preflight without isolated SDKs. After provisioning the [Linux probe](linux.md), we did not compile this known non-free baseline. No APK identity measurement or dependency clearance for this pin. Expected `dev.nekoium.allium` 0.2.4+8, API 29 minimum and `arm64-v8a` come from source and prior Windows evidence only.

## Distribution decision still required

A repository-signed build can use a verified source build without reproducing an upstream APK, but a different certificate normally prevents in-place upgrades both ways under the same ID. Users may need to export data, uninstall and reinstall; local data may be lost. A reproducible upstream APK route could preserve upgrades only with compatible certificate lineage, increasing version codes, matching ABI coverage and independent reproduction of the actual published artifact under distributor rules. #49's two unsigned Windows builds prove neither that equivalence nor Linux reproducibility. Maintainers must choose the update authority and migration plan before any submission; this draft configures neither route for publication.
