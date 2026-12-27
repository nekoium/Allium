# Unsigned Android verification

For [#49](https://github.com/nekoium/Allium/issues/49), not for release. This builds **committed HEAD**, not uncommitted changes. No signing, install, upload or publishing step. Use a trusted checkout and SDKs, with no signing environment or key material. No change to the normal Android project or its release workflow is required.

```sh
# Set JAVA_HOME, ANDROID_HOME, FLUTTER_ROOT, and GRADLE (absolute executable,
# e.g. /opt/gradle-9.5.0/bin/gradle or the corresponding gradle.bat).
python tools/android_verify/build.py .tmp/pair
python -m unittest discover -s tools/android_verify
# Optional: build just one APK and AAB; skips comparison and negative tests.
python tools/android_verify/build.py .tmp/one --single
```

Use a **new** short output path. The two exports are `a/source` and `different-path/source`; each has its own Gradle project state, Flutter build and JNI CMake staging. `a/unsigned.apk` and `a/unsigned.aab` are exact copies, as are the counterparts in `different-path/`. `revision.txt` and the two `inputs.json` files identify the inputs. The script clears `ALLIUM_SIGNING_*` before starting tools. Only the exports receive an explicit `:app:verifyUnsigned` task and a task-name check at the signing guard. A Gradle property on an ordinary release invocation cannot opt in. Windows desktop plugin setup is avoided by moving the Windows project within each export, not by skipping Android registration.

The default run writes `apk.json` and `aab.json` separately and tests both `:app:assembleRelease` and `:app:bundleRelease` in a third unmodified Android export. Each must exit nonzero with the signing diagnostic. Keep raw logs and build trees local: they contain host paths. A failed gate test, build, dependency comparison or whole-archive mismatch fails the run. To repeat just the archive check:

```sh
python tools/android_verify/compare.py left.apk right.apk apk.json
python tools/android_verify/compare.py left.aab right.aab aab.json
```

Exit 0 means matching complete SHA-256, not just similar contents. The reports preserve order and duplicate occurrences, payload and compressed hashes, CRC, flags, method, sizes, timestamps, offsets, attributes, creator/extractor versions, extra/comment hashes, local-header and intervening-byte hashes, prefix, central directory and trailer hash, and ELF section hashes/build IDs for `.so` entries. Names are archive-internal; no source paths, raw comments or payload snippets are added. Review names before sharing reports from other archives. No normalization, ZIP rewriting or section removal is performed.

## Measured inputs

- Windows x64, Git 2.55.0.windows.5 (`core.autocrlf=true`, UTC ZIP export), Python 3.12.15, JBR OpenJDK 25.0.4+ build 16339643-b508.27. `TZ=UTC`, `LANG=C.UTF-8`, `CI=true`, `FLUTTER_SUPPRESS_ANALYTICS=true` in the child environment. No custom Gradle init scripts or additional Dart defines. Keep the same absolute SDK and dependency-cache locations for both builds.
- Flutter 3.50.1 `ae9b586f34a8443573f82ef57c3bf914a908cbf7`, Dart 3.14.0, engine `4d35714800b9266b6693a58e1225ecd7e9e45ed7`. Gradle 9.5.0 binary distribution, AGP 9.3.1, Kotlin 2.4.20, desugar_jdk_libs 2.1.5. Android API 37 rev 2, plugin platforms 34–36, build tools 36.0.0, NDK 28.2.13676358, CMake 3.22.1. App `dev.nekoium.allium` 0.2.4+8, min SDK 29. `aapt dump badging` confirmed version and only `arm64-v8a`.
- Provision SDKs, Flutter Android artifacts (`flutter precache --android`), locked Pub and Gradle dependency caches beforehand. This is an offline verification run, **not** an empty-cache bootstrap. `flutter pub get --offline --enforce-lockfile` with unchanged exported `pubspec.lock` SHA-256 `fdc670ffb83770b348ea342dd8baaa8ddaa95286c3994a921250cf8aeca1e745`. Gradle `--offline --no-build-cache --max-workers=3 -Ptarget-platform=android-arm64 -Ptrack-widget-creation=false`; verification adds `-Pdisable-abi-filtering=true` to prevent Flutter from overriding the explicit `arm64-v8a` allowlist. The release tasks use the repository's release settings, including shrinking.
- [Resolved Maven coordinates](evidence/maven.txt) from AGP `sdkDependencies.txt`, SHA-256 `d1af4e1efc4321cfc02dfa9e5cda3fee1959635114427efd6194559e6ba3a06a` for both exports. `-` means AGP provided no digest. This inventories the reported app dependencies, not all build-tool transitive dependencies. Both exports share provisioned tools and download caches; this does not establish cross-host or independent-cache equivalence.

## Results before integrating #48

Measured revision `dcaeb568e2dd6e6c0560fe405069b69f4d3fefd3` based on `71e5b88d915623e9f6145c6980d851aa51523c88`. Explicit Git line-ending pin and additional output checks were subsequently verified against the same exported ZIP and outputs. The two export ZIPs had SHA-256 `18098bfc0306536ff3e57e82d7f8fc958a8b90a9a4daf604abdf3062a3366bf8`.

| Format | Both complete SHA-256 values | Bytes each | Result |
| --- | --- | ---: | --- |
| ARM64 APK | `26c5eb99a98d86ebfc632d51cd93c10540bb052079715c90efc85ff736039045` | 27,677,522 | Byte-identical; 0/306 entries changed |
| ARM64 AAB | `3da323950fb8399bb5e3d8d0f6d2835c55fe16965e221536eed919daaa3c1b76` | 24,375,958 | Byte-identical; 0/316 entries changed |

Both normal builds failed at `:app:preReleaseBuild` with `Release signing requires ALLIUM_SIGNING_STORE_FILE, ALLIUM_SIGNING_STORE_PASSWORD, ALLIUM_SIGNING_KEY_ALIAS and ALLIUM_SIGNING_KEY_PASSWORD`. `apksigner verify` reported `DOES NOT VERIFY` / missing manifest, and `jarsigner -verify` reported `jar is unsigned`. No signed release comparison, compatibility claim, free-dependency verdict or F-Droid validation. Re-run on the integrated source before extending these results to #48 or #51.

### What changed and why

The diagnostic control used the base revision, isolated unsigned exports with the same Flutter ARM64 target and no fixes. Flutter's default Gradle filtering still packaged some third-party libraries for two other ABIs. Compare **within** each pair, not across different ABI inventories. These are new measurements, not a reconstruction of the earlier v0.2.4 experiment.

| Control | First SHA-256 | Second SHA-256 | Differences |
| --- | --- | --- | --- |
| APK | `185e85c2e6cf42c56fbd9e89cc5b364ff9552ca91bea5e86fcf0f57557980a95` | `ecef187049079acbcefdb673090cc8583032f7e3160c6781533c6eeefe88731e` | 4/314 payloads |
| AAB | `edde62909fbc816673c0b0807837062dcdef8b9b51fa30bc021506692663feab` | `b63dbffa45a0050bd23a3e4df9a00d610e932002684711730227e400bbd3ab8f` | 8/326 payloads; 321 entries including offset/metadata changes |

1. **Flutter AOT.** `libapp.so` contained `file:///<export>/.dart_tool/flutter_build/dart_plugin_registrant.dart`. The packaged `.rodata` and `.note.gnu.build-id` differed, but `.text` matched. IDs were `704cd57b487d14a1a31a72e2215a42c3` and `704cd57b487d14a1e2d76248ea091872`. Unpackaged AOT also differed in `.debug_line`. Flutter's `compile.dart` calls `toPackageUriForWorkspace` before falling back to a file URI. Giving the generated directory its own package mapping after Pub resolution made the compiler emit `package:allium_generated/dart_plugin_registrant.dart`, without changing the registrant. Both pre-packaging `app.so` hashes became `b38f0edac4cdd68326d8eba8db3685c2bd0fd11d8a9339ca4b5c1c9f0e402392`, ID `d91068d09dc900170a2237ee8c1ebbcb`.
2. **JNI.** For each of three packaged `libdartjni.so` files only the build-ID section differed. ARM64 IDs were `aa404b3fcbdf77cb5a75f0b5ab38a9598bb48002` and `ad062b414a08c2c391abb123d4bbcab7caf0ac8b`. `llvm-dwarfdump --debug-info` on unstripped JNI showed `DW_AT_comp_dir` under `.cxx/RelWithDebInfo/<variable-id>/arm64-v8a`. LLD uses `--build-id=sha1` before packaging. Replaying the JNI CMake build at two locations changed debug data and ID despite equal `.text`. Setting Clang `-fdebug-compilation-dir=.` **at compilation** fixed the directory without suppressing IDs. Both unstripped probe libraries and both Gradle ARM64 libraries then had SHA-256 `f7831c92f494bc9f25eb8991fdb8dda8d7ff8764dc5d4bb0b68a5a8ea7655f9a`, ID `c448013e1340c03a8beebf28b3a7327c103de1ea`. AAB additionally carried corresponding `.so.sym` differences.

```sh
python tools/android_verify/probe.py "$PUB_CACHE/hosted/pub.dev/jni-1.2.1/src" .tmp/native-probe
# Full sanitized inventories and changes: baseline-apk, baseline-aab, fixed-apk,
# fixed-aab and jni-probe. Only the JSON reports are compressed, not the inputs.
python -c "import gzip,json; d=json.load(gzip.open('tools/android_verify/evidence/comparisons.json.gz')); print(json.dumps(d,indent=2))" > .tmp/comparisons.json
```
