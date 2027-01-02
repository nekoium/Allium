# Android background sync

## User outcome

On a paired Android device, confirm **Send** for a large LAN file. Leave Allium, switch apps or lock the screen. The paired computer should receive a usable, verified file without another Start tap or a trip back to the phone. While Allium is sending, Android shows a silent **Sending files** notification with **Stop**. You can also stop from Settings. Stop ends background work, not the card or its checkpoint.

**Settings → Background sync → Start** is still available for a separate general sync pass, including shared folders. Both paths require a visible, stoppable notification and an unrestricted app. The **Notifications** switch controls card arrivals, not the service. If Android refuses or ends the service, keep Allium open on the same network to resume. Do not cancel, delete or resend the card just to recover a connection.

This replaces unattended listening. Open Allium to catch up while items are still live. Existing explicit on/off choices migrate to history only (`legacyBackgroundChoice`); inferred defaults are discarded. Neither is an authorization. No boot receiver, scheduled worker, resume retry or sticky service restores a session.

## Platform limits

- [Android 12 and later](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start) restrict starting foreground services from the background. Request promotion from the foreground action, not a delayed network event.
- [Data sync](https://developer.android.com/develop/background-work/services/fgs/service-types#data-sync) covers uploads and downloads. The manifest declares `dataSync` and the corresponding foreground-service permissions. Requiring a visible notification is also an Allium product safeguard.
- [Android 15 and later](https://developer.android.com/develop/background-work/services/fgs/timeout) limit apps targeting API 35+ to six hours of background `dataSync` work per 24 hours across services of that type. A foreground return resets that system budget. This is not a guaranteed runtime. Android can refuse promotion, suspend execution or kill the process earlier.

## Current implementation (replaceable)

- Send requests promotion before hashing the approved file. A fresh LAN transport restricts both record offers and file requests to those card IDs and the grants present at Send. Two cards with identical bytes are not interchangeable. Overlapping explicit sends share a pass. A Send during a manual pass narrows that pass. No discovery, unrelated pulls, folder sync or accepting incoming cards during a scoped send. Returning to ordinary foreground sync restores the normal inbox behavior.
- The native service owns the session and retains the cached Flutter engine. No persistent Send permission, automatic retry of a rejected promotion or restart on a network event. Settings reads actual state.
- A successful folder pass completes the session. LAN completion requires a successful exchange with every peer in scope, no pending files or active payloads, and confirmation of publication. For a scoped Send, updated receivers return only verified card IDs in the records POST response, after matching the live card’s ID, file hash and size. With older receivers, the sender checks for the same match in the records GET response. A successful POST or HTTP 202 alone is not confirmation. If both peers are in Send-only mode, neither accepts the other’s offers. Both may wait until idle timeout; bring the apps back to the foreground to resume ordinary sync.
- Android does not require notification permission to start a foreground service. Allium requires it so **Stop** stays visible in the notification shade. If permission is denied or the service channel is blocked, keep Allium open to finish. Stop in Settings, Stop or dismissal in the notification shade, loss of notification access, 60 seconds idle or an OS timeout ends the session. Both timeout callbacks remove foreground status and stop synchronously. Only the separate manual pass retains the product's 15-minute cap. An explicit Send is not cut off at 900 seconds.
- During Send, local preparation counts as work. After that, only forward progress renews the idle timer. Outgoing byte offsets and authenticated receiver write counts from records POST responses have separate high-water marks per grant and file. Each must exceed its own previous maximum; receiver counts must also match an offered ID and stay within the file size. Replaying a Range, polling metadata, retrying a connection or repeating a count buys no extra time. Even the final byte count does not prove delivery. Older receivers omit this hint. If a tunnel buffers enough data to hide all writes, the sender can hit a 30-second socket inactivity deadline and then the session idle limit even as the old receiver drains its buffer. Reopen both apps to resume from verified blocks; update both for slow links.
- While hidden without a session the sync timer, discovery and LAN sockets are closed. Each Android folder pass carries a native generation ticket. Start, service release (including Stop and timeout), and hiding without a session invalidate previous tickets. The provider worker checks that ticket before directory queries, between cursor rows and before each prune query and deletion. An in-flight provider operation may finish, but a result obtained across Stop cannot authorize another deletion, even after a new Start. Ending a session does not cancel the item, delete partial files, clear arrival notifications or extend expiry. Normal sync while visible is independent of the service.

## Demonstration and verification

Use a disposable Android device, isolated paired computer and synthetic data. Follow the [acceptance matrix](VALIDATION.md#android-send-acceptance-031). Confirm **Send** once, not Settings → Start. Check the receiving computer's file and SHA-256, not just the phone notification. Separately test the optional manual pass and both Stop controls.

## Historical evidence (not the current Send contract)

**Historical pre-TLS reproduction (#64 only):** the commands below and the `--cap` script seed an HTTP peer in plaintext settings. They do not configure a v2 peer and must not be used on the current app. For secure upgrades and transfers use the [isolated LAN driver](security/README.md#windows--android-acceptance-driver); it does not re-test notification or service timeouts.

The automated version uses Node, ADB and a debug build. **It clears Allium data on a disposable AVD named `Allium47` or `Allium47Batch` only.** Use a fresh English Pixel 6 AVD with no accounts, no other test running on it, and a free host loopback port 19477. Start with `-no-window -no-audio -no-snapshot -port 5576`. Substitute its exact serial below. The fixture serves a synthetic 24 MiB file on loopback via `adb reverse`; it seeds a configured peer rather than testing the pairing UI. On API 35+ it temporarily sets `activity_manager data_sync_fgs_timeout_duration` to 7000 ms and restores the original value in `finally`.

```sh
flutter pub get
flutter build apk --debug --target-platform android-x64
adb -s emulator-5576 install -r build/app/outputs/flutter-apk/app-debug.apk
node tools/android_session_smoke.mjs emulator-5576
adb -s emulator-5576 shell dumpsys activity services dev.nekoium.allium
```

### Android 16 / API 36, target 36

Headless x86_64 Google APIs, build `BE2A.250530.026.F3`, 1080 × 2400, 420 dpi. Same offline peer on `71e5b88` and this change. The baseline started the service from the inferred preference. The updated app did not.

| Before | After | Running | Notification |
| --- | --- | --- | --- |
| ![Automatic switch](android-sessions/before.png) | ![Start](android-sessions/after.png) | ![Stop](android-sessions/running.png) | ![Shade Stop](android-sessions/shade.png) |

Observed on the emulator, not simulated callbacks:

```text
PASS setup and upgrade (inferred and explicit)
PASS denied; granting alone does not start
PASS app Stop
PASS idle 60855 ms
PASS Android timeout
PASS notification Stop during transfer, pending retained, no polling; 4980736 bytes sent
PASS deliberate restart, verified 24 MiB, completion and resume
```

`dumpsys activity services` reported `isForeground=true foregroundId=3 types=0x00000001`, channel `background_sync`, `actions=1`, `vibrate=null sound=null`. ActivityManager reported `FGS (dataSync) timed out` at 19:53:41.031 and `Stop FGS timeout` for the same service at 19:53:41.039. No service remained, the process accepted another manual Start and the override returned to `null`. The [incoming file notification](android-sessions/arrival.png) survived session Stop. The script checked that requests ceased while hidden and compared the final file's SHA-256 with the fixture.

Force-stopping a running session and launching the app again left no service. A separate reboot during another active session also left no service, both after boot completion and on relaunch. Selecting `Documents/Allium47` through the system folder picker initialized the folder without starting a service. With 80 synthetic text records added to the SAF tree, tapping Start and going Home left `dataSync` running; local card count rose from 1 to 81 while hidden and the service ended after the pass (about 54 seconds).

### Android 14 / API 34, target 36

The same APK and script passed on a separate headless x86_64 AOSP emulator (`UE1A.230829.036.A1`). Both upgrade variants, permission denial, in-app Stop, idle expiry (60,682 ms), notification Stop during transfer (4,980,736 bytes sent), pending retention, no background polling, manual restart and verified 24 MiB completion passed. The API 35+ system timeout case does not apply here.

### Cancellation during a native folder batch

Use a **fresh disposable** API 36 Pixel 6 AVD named `Allium47Saf`, English UI, 1080 × 2400 at 420 dpi. Install the same debug build. `node tools/android_folder_smoke.mjs emulator-5584` clears its debug app data, selects a new synthetic folder through DocumentsUI and tests the external-storage provider. It leaves the synthetic folder on the disposable image for inspection; discard the AVD afterward. The script restores the timeout override in `finally`.

On a separate headless Android 16 AVD (`BE2A.250530.026.F3`) with 1,200 stale attachments and one recent control, the file count was falling **after Home** in both runs. The same app process handled Stop, a new Start, OS timeout and another Start:

```text
Active prune after Home: 1170 → 1159
PASS notification Stop remaining at stop / five seconds later: 1084 / 1084
Active prune after Home: 1060 → 1047
PASS platform timeout remaining at stop / five seconds later: 898 / 898
PASS new session completed, recent control retained
```

ActivityManager logged `FGS (dataSync) timed out` at 20:21:24.410 and `Stop FGS timeout` at 20:21:24.417 for the same service under the 15-second OS override. The last run used a new batch of 60 stale files and one recent file. No service remained. Ordinary visible sync can prune files between runs, so the assertions compare counts **while hidden**, not across foreground returns.

The deterministic JVM regression also blocks legacy cleanup during the root query and during the document read. Stop followed by immediate restart prevents a stale read after the query and a stale delete after the read; only a fresh pass can remove the document. It also blocks the real prune loop during a query and during a delete. In each case it invalidates the ticket twice (Stop then immediate restart) **before** allowing the provider call to return. Both cases passed: no stale delete after the query, no next query after the delete, and a fresh pass retains unknown/recent timestamps.

```sh
kotlinc android/app/src/main/kotlin/dev/nekoium/allium/FolderPass.kt test/android_folder_pass_test.kt -include-runtime -d folder-test.jar
java -jar folder-test.jar
```

The historical `--cap` case applied to the old manual HTTP pass. It is not an acceptance test for a confirmed Send; sustained progress must now continue across 900 seconds unless Android intervenes.

Not covered by these emulator results: physical devices or OEM power management.
