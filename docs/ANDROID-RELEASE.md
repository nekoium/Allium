# Android release signing

Android release APKs use a dedicated Allium signing key, never the Android debug key. Keep the keystore and its passwords outside the repository and maintain a private backup. Losing the key prevents updates to installed release APKs.

All channels use the [same offline QR scanner](ANDROID-SCANNER.md). Check its runtime dependencies and packaged APK before distribution.

## Local builds

Use Flutter 3.50.1, Java 25 and Android SDK 37 with this repository's pinned Gradle configuration. Set these environment variables in the build process from your private credential store:

| Variable | Value |
| --- | --- |
| `ALLIUM_SIGNING_STORE_FILE` | Absolute path to the release PKCS12 or JKS keystore |
| `ALLIUM_SIGNING_STORE_PASSWORD` | Keystore password |
| `ALLIUM_SIGNING_KEY_ALIAS` | Release key alias |
| `ALLIUM_SIGNING_KEY_PASSWORD` | Private-key password |

Run `flutter build apk --release --no-pub` after dependency setup. Release builds fail if any signing variable is missing; debug builds do not need them. Keystores and `key.properties` are ignored by Git. Never commit signing credentials, paste them into logs, or include them in release assets.

The published universal APK is named `Allium-<version>-android.apk`; it includes ARMv7, ARM64 and x86_64. Its checksum sidecar is `Allium-<version>-android.apk.sha256` and contains the SHA-256 digest and asset basename.

Verify the final APK with Android SDK `apksigner verify --verbose --print-certs`. The release certificate's public SHA-256 fingerprint is:

```text
2A:7E:3C:29:EB:71:CA:95:E5:55:09:CB:7B:61:76:A5:A6:F9:A1:19:C3:0A:5F:72:9F:D3:4C:29:19:D5:20:1E
```

Earlier development APKs used the debug key. Android cannot update those installations with the release key; uninstall the development APK first. Uninstalling removes local cards and settings.

## GitHub Actions

The Release workflow builds Windows and Android on `v*` tag pushes and manual runs. Branch pushes do not run it. Only version tags publish a GitHub Release, after both platform builds succeed. The tag must match the package version in `pubspec.yaml`. Existing assets are retained, and missing platform assets are added without replacing published downloads.

To warm the Gradle cache before a release, choose **Actions > Release > Run workflow** on `main`. This runs both builds and requires the signing secrets below, but does not publish. After Android verification and upload, a cache miss or partial hit saves dependency artifacts and metadata under the current dependency key. The keystore, Gradle configuration and build outputs are outside the cached paths.

Tags can restore caches from `main`, not from other tags. After Gradle or Flutter dependency changes, a previous cache can still supply unchanged modules. Repeat the manual run after dependency changes or cache eviction. Cold builds and missing or expired dependencies still require network access.

Configure these repository Actions secrets through an authenticated secret-management process:

- `ALLIUM_SIGNING_STORE_BASE64`: Base64-encoded keystore file.
- `ALLIUM_SIGNING_STORE_PASSWORD`
- `ALLIUM_SIGNING_KEY_ALIAS`
- `ALLIUM_SIGNING_KEY_PASSWORD`

Do not print the encoded keystore. The Android job decodes it into a private runner-temporary file, builds the APK, checks its signature against the keystore certificate, creates the checksum, and removes the temporary keystore even if the build fails. A missing secret fails the job rather than publishing an unsigned or debug-signed APK.
