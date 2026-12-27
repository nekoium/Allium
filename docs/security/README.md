# Device identity and encrypted LAN sync

## Pairing and trust

Upgrade **both** devices. The first upgrade from plaintext pairing discards the old grants: their values may already exist in shared folders or backups. Use **Pair** in Nearby, or scan a new QR and choose **Connect**. Compare **all six groups** on the two physical devices and choose **Allow** on both only if they match. Reject unexpected requests, even from familiar names. A name, IP address, QR or discovery packet alone never authorizes sync.

- UDP 9528 is public and unauthenticated. Hello/reply packets disclose protocol version, device UUID, name, IPv4 candidates, listener port and public certificate fingerprint. Observers can correlate devices. An attacker can advertise bogus candidates or interrupt discovery. A saved address changes only after authenticated verification with the original pin and grant. A v2 QR carries the same public device data, not a password. Scanners pass an opaque string to `PairingService.connectQr(String)`; parsing and authorization stay in the core.
- A device generates one P-256 key pair and self-signed certificate using Basic Utils and Pointy Castle. `dart:io` TLS (minimum 1.2) protects pairing and **every** record, image and file request, including range requests and parallel streams. Clients use an empty trust store, direct connections, no redirects, and an exact SHA-256 pin of the leaf DER. A publicly trusted certificate is not an alternative. The self-signed certificate is an identity, not a public CA assertion; trust is based on the pin, not DNS or calendar renewal.
- Before user verification a newly discovered pin is only a candidate. `/v2/pair/request` sends the initiator metadata and a fresh 192-bit challenge; the receiver returns its metadata and its own independent 192-bit challenge. The displayed value is the first 96 bits of SHA-256 over the JSON array of both challenges and both ordered `UUID:pin` strings. Each side uses its **own** identity, not a value echoed by the network. This comparison authenticates the initial association out of band. Sessions expire after two minutes. Status never returns a grant. After local approval the initiator requests completion; the receiver requires its own approval, consumes the session and persists a fresh 192-bit random per-pair bearer before responding. A lost final response can leave a one-sided pairing: remove the incomplete entry and repeat.
- Each side checks the remote TLS certificate on outbound connections and accepts bearer grants only for its current peers on inbound requests. Peers have full inbox read/write access. A compromised peer or local user is outside this protection. Removing a peer writes a snapshot without that grant, verifies the protected staging file and atomically replaces the local record **before** dropping the grant in memory or restarting the listener to close active transfers. A write or verification failure leaves the device listed and authorized, with an explicit retry message. Remove on **both** sides to clear stale entries. A changed certificate fails closed. Verify the change independently, remove the old identity, then pair explicitly. Plain HTTP, old QR capabilities and v1 discovery cannot bootstrap trust. The `/v1/records`, `/v1/images` and `/v1/files` names describe the content format, not an insecure transport option.

## Storage, upgrade and recovery

`device-id` is the existing public writer UUID. `identity.v2` is a separate local record containing that UUID, the certificate and private key, peer pins/grants, settings and folder choice. The Android app stores it in `noBackupFilesDir`, sealed by AES-GCM using an Android Keystore key; cloud backup is disabled. Windows uses current-user DPAPI with UI forbidden in `%LOCALAPPDATA%/dev.nekoium/Allium`, not the roaming inbox. Apple keeps the existing backup-excluded app support container (not a Keychain implementation). The Windows CLI uses the running app and never needs a key. No private fields are part of card serialization, file exports, QR, diagnostic messages or discovery. Content itself is **not** encrypted at rest by Allium.

1. On first open without a private record, import only local preferences from this device's old entry. Never import its old key or peers. Create a fresh identity; show the one-time upgrade notice if there were pairs. A clean installation needs no migration prompt.
2. Protect and flush a staging file, reopen it through the OS and compare the exact serialized record, rename it into place, then verify again. Only then replace local `config.json` with a schema marker. A stop before commit leaves the old settings; a stop after commit resumes from the private record. A failed unlock, corrupt record, mismatched UUID or marker without the record stops startup rather than rotating. Restore access to the original OS account/key and local files before retrying. Do not delete app data as a troubleshooting step.
3. Later launches use the verified private record even if an old client restores `config.json`. **Normal upgrades do not rotate keys or require pairing.** Losing the protected state (uninstall, clean OS install, loss of the OS key or moving machines) is not an upgrade: restore content only to a fresh install and explicitly pair again. Do not restore credentials from a folder or copy the protected record between machines.
4. Folder sync publishes only canonical `cards/<uuid>.json`, verified `images/<sha256>.<extension>` and `files/<sha256>.bin`. It never writes settings, exports, private transfers or keys. A selected filesystem root must be separate from the inbox and cannot contain the identity. After publishing content, sync removes recognized old Allium `config.json` maps, including ones reintroduced by old clients. Every entry must match the old settings and credential schema. Other or malformed files are left alone. The Android SAF cleanup operation accepts no caller-supplied path: it reopens the root document, checks its SHA-256 against the validated snapshot and checks its structure before deleting it. Generic SAF deletion still only handles cards. The same Android generation ticket covers publication, pruning and legacy cleanup. Stop or timeout invalidates it, even on immediate restart. A stale query cannot trigger a read and a stale read cannot trigger deletion. Cancellation is not a cleanup failure. Providers cannot offer atomic compare-and-delete; a change already present on re-read is skipped. Cleanup failures are reported after content publication and retried on the next sync. Disconnected folders, provider version history, snapshots, conflict files and third-party copies cannot be scrubbed by Allium. Upgrade every writer and clean those copies separately. Old grants never work in v2.

## Evidence and remaining checks

`flutter test` covers real loopback TLS with synthetic identities, pin changes, stale credentials, cancellation, QR, expired sessions, revocation, mixed-version refusal, streamed interruption and restart. `test/identity_test.dart` injects unavailable protection and interruption at verification boundaries and exercises real DPAPI on Windows. The same Dart sync core runs on Android and Windows. Loopback is not a substitute for a device-to-device test. The installation evidence below covers the debug upgrade and Windows endpoint. Still verify the signed release manifest, external SAF providers, installed desktop UI and discovery on a physical LAN. Do not expose the listener to the public internet.

### Windows ↔ Android acceptance driver

On Windows with the pinned Flutter SDK bootstrapped, set `FLUTTER_ROOT`, `ANDROID_HOME` and `JAVA_HOME`. Run `node tools/lan_check/run.cjs --build-only` to build three debug-only `dev.nekoium.allium.lancheck` APKs and verify their IDs and version codes. The `v0.2.4` tag must exist locally. The first APK uses its archived core, the next two use the candidate core with build numbers 9 and 10. All use a fixture entry point. Only the temporary candidate source copy gets the test documents provider. This mode never launches adb or an emulator. Build tools default to 36.0.0; set `ALLIUM_BUILD_TOOLS` if needed.

Only in a scheduled device slot, run `node tools/lan_check/run.cjs --device`. This uses `tools/check-android-smoke.cjs` to create a disposable, headless API 36 Google APIs x86_64 AVD and private adb server; ports 5600, 5601 and 5167 must be unused. No existing emulator or installation is selected. The Windows endpoint is a Flutter test process, not the desktop GUI. The old client writes authentic legacy records and a shared folder and attempts plaintext sync against the TLS-only host. The first in-place update checks legacy data, Keystore tamper rejection and Android SAF cleanup (including a restored legacy document and an unrelated replacement). The driver compares both confirmation-code digests before approving, captures the Android emulator and a 2× Windows Flutter test frame, exchanges text, a GIF and a >20 MiB file in both directions, verifies their hashes, stops both endpoints, installs the next build in place, reconnects with the original identities, and checks rejection and durable removal. The Apple fixture separately covers socket cuts and resume. The driver uses loopback plus `adb reverse`, not physical LAN discovery. The old app has a synthetic grant, not a production peer. Android's built-in picker and external providers are not exercised. The provider is backed by throwaway app files and reached through the real platform bridge and `DocumentsContract`. This is not a release-signed upgrade. The isolated `.tmp/lan-<run>` contains synthetic private state and build outputs; never publish it.

`flutter test test/lan_acceptance_test.dart` runs the same gates locally without a device. `test/identity_test.dart` covers provider cleanup through a mocked SAF channel, including changed, unreadable, malformed and reintroduced files, and failed revocation with restart and retry. Host tests and a fixture build are **not** a device pass.

### Android Keystore probe

On a disposable Android emulator only, use a throwaway checkout and change **only** `defaultConfig.applicationId` to `dev.nekoium.allium.identitycheck` in `android/app/build.gradle.kts`, keeping the original namespace. Build with `flutter build apk --debug -t tools/android_identity_check.dart`. Verify the APK ID before installing; never install it over the normal app. Launch the isolated package and look for `ALLIUM_IDENTITY_CREATED`. Force-stop only that package, reinstall the same debug APK in place without clearing data, and launch again. `ALLIUM_IDENTITY_REOPEN_OK` requires an unchanged certificate and grant plus rejection of a tampered copy by the platform channel. The probe refuses to touch a production identity and does not start network listeners. Remove the test package afterwards. This is a manual device test, not part of the host suite.

### Confirmation screen

The longer code binds both identities to this request; each user must approve. Headless Flutter widget renders of the incoming request, same synthetic peer and default text scale, generated at 2× directly from the render boundary (not resized or device screenshots). Before: v0.2.4. After: this change. Random codes differ by session.

| Platform | Before | After |
| --- | --- | --- |
| Windows · 380 × 548 logical | [Before](windows-before.png) | [After](windows-after.png) |
| Android · 390 × 844 logical | [Before](android-before.png) | [After](android-after.png) |

After choosing **Allow**, the prompt now says which device must act. Same 2× render conditions, comparing `1b3e0dd` with the revised waiting state:

| Platform | Before | After |
| --- | --- | --- |
| Windows | [Before](windows-waiting-before.png) | [After](windows-waiting-after.png) |
| Android | [Before](android-waiting-before.png) | [After](android-waiting-after.png) |

### API 36 installation evidence

[Android confirmation](api36-confirmation.png) · [Windows endpoint](windows-endpoint.png) · [Android waiting](api36-waiting.png). Android images are 1080 × 2400 emulator screenshots. Windows is a 760 × 1096 offscreen frame from the same exchange, not an installed desktop screenshot.

Two fresh, uninterrupted `--device` runs passed: `06376e4` and `a13b384` (including main `701cdb1`, manual sessions and GMS-free scanner). These supersede the earlier resumed run. The screenshots above are from the latter. Both used `adb reverse`, not physical LAN discovery. No app data was cleared between builds.

| Installed build | Observed gate |
| --- | --- |
| 8 · archived v0.2.4 | Legacy plaintext client refused. Seeded text, attachment, preferences and synthetic pairing. |
| 9 · first in-place update | Old content and preferences intact, no trusted peers, `needsPairing` set. Keystore rejected tampering. SAF published content, removed old metadata twice and retained unrelated data. Both endpoints approved one matching code, then verified text, GIF and >20 MiB payloads both ways. |
| 10 · next in-place update | Keystore reopened; same pin, one saved peer, `needsPairing` clear. Reconnected without approval, received a new record, then rejected the revoked grant and verified removal on reopen. |

Sanitized integrated run excerpt:

```text
PASS: v0.2.4 plaintext client refused, legacy content and settings seeded
PASS: upgrade preserved legacy content, Keystore rejected tampering, SAF cleanup + rewrite + unrelated document
PASS: matching code digests and bidirectional text, image and large file hashes
PASS: matching codes, both directions text/image/large file, in-place reinstall, reconnect and revocation
Cleanup needed for this isolated AVD profile.
```

Windows endpoint: `02:03 +1: All tests passed!`. The warning came from removing the temporary AVD profile after shutdown. After the child services exited we verified the project-local paths and removed the profiles and synthetic private state. The separate JVM tests cover Stop → immediate restart during a slow root query and document read; the device run does not simulate those delays.
