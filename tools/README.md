# Release tooling

For isolated, non-publishing APK and AAB builds, see [unsigned Android verification](android_verify/README.md). The [disabled F-Droid draft](fdroid/README.md) tracks packaging inputs, license evidence and Linux validation gaps.

Run `Package.ps1` from a Windows x64 checkout after restoring dependencies. It builds an obfuscated Release with debug information retained only in the ignored `.tmp/symbols` folder, stages the full runtime, includes license notices, rejects common private-path/token patterns, and writes a ZIP and SHA-256 sidecar in `dist`.

The script temporarily maps the checkout's parent to an unused drive (`Y:` by default) to avoid embedding the local user directory in generated Dart registration. Use `-BuildDrive Z` if needed. If switching from a normal-path build, remove the generated `build/windows` directory first so CMake can configure the new source path. Delete `dist/stage-<version>` before intentionally repackaging an existing version.

`VC_REDIST_LICENSE.txt` is the English text of Microsoft's [Visual C++ Runtime 2015–2022 license](https://visualstudio.microsoft.com/license-terms/vs2022-cruntime/), extracted from the document linked there. Runtime DLLs come unmodified from Visual Studio's redistributable directory; see Microsoft's [redistribution list](https://learn.microsoft.com/en-us/visualstudio/releases/2022/redistribution).

The tag workflow uses the Windows 2022 image and Visual Studio 2022 C++ runtime to match the supported release toolchain. It runs analysis, formatting, tests and packaging, checks that the tag matches `pubspec.yaml`, and publishes the archive and checksum. Debug symbols remain private. Before tagging a new version, update `pubspec.yaml`, review the documentation and artifacts for private data, and update `bucket/allium.json` with the published archive's hash. The shared [nekoium bucket](https://github.com/nekoium/scoop-bucket) copies the app-owned manifest after validating its download hash; Scoop's `checkver` and `autoupdate` describe future versions.

Before tagging a change to an existing UI or interaction, put the [required Before / After pairs](../docs/DESIGN.md#release-screenshots) and user benefit in `docs/releases/<version>/RELEASE-NOTES.md`. Complete the [manual screenshot checks](../docs/VALIDATION.md#release-screenshot-checks). The tag workflow uses this file only when creating a release and otherwise falls back to generated notes if the file is absent. It does not enforce screenshot requirements or rewrite existing release notes.

Pattern scanning is a release check, not a guarantee that all private information has been found. Review source, commit metadata, images, archives and any newly added provenance as well.
