# Android background sync

**Settings → Background sync → Start** asks Android to let an existing sync finish after leaving Allium. Pair a device or select a folder first. The button requires a visible sync notification and an unrestricted app. The **Notifications** switch controls card arrivals, not the session. Android can collapse the silent notification; expand it for **Stop**.

This replaces unattended listening. Open Allium to catch up while items are still live. Existing explicit on/off choices migrate to history only (`legacyBackgroundChoice`); inferred defaults are discarded. Neither is an authorization. No boot receiver, scheduled worker, resume retry or sticky service restores a session.

## Boundaries

- The native service owns the session. Only a Start tap requests promotion. Settings reads actual state; a rejected request is not retried. The service keeps the cached Flutter engine alive, not a second sync engine.
- A successful folder pass completes the session. LAN completes after a successful exchange with every configured peer when there are no pending files or active payloads. A disconnected peer or unfulfilled item can leave the session waiting. Discovery, scans, metadata polls and failed connection attempts do not renew it. An in-flight file/image transfer, file verification or folder pass counts as work.
- Stop in Settings, Stop or dismissal in the notification shade, loss of notification access, 60 seconds idle, a 15-minute elapsed-time cap or an [Android timeout](https://developer.android.com/develop/background-work/services/fgs/timeout) ends the session. Both timeout callbacks remove foreground status and stop synchronously. The native watchdog checks elapsed time each second while scheduled; Android may suspend execution or end the process earlier.
- While hidden without a session the sync timer, discovery and LAN sockets are closed. An already dispatched folder operation can finish; the pass checks cancellation before continuing. Ending a session does not cancel the item, delete partial files, clear arrival notifications or extend expiry. Normal sync while visible is independent of the service.

## Demonstration and verification

Use a disposable Android device and a test peer. With the peer offline, open Settings, tap Start, go Home, expand the silent Allium notification and tap Stop. Reopen Settings: Start is available again. Repeat using Stop in Settings. Start a large transfer, tap Start and return Home. Demonstrate the independent card and silent sync notifications. Stop the session, then reopen and explicitly start again to finish the pending file. Show the sync notification disappearing on completion. Do not use real cards or credentials.

The automated version uses Node, ADB and a debug build. **It clears Allium data on a disposable AVD named `Allium47` only.** Use a fresh English Pixel 6 AVD with no accounts, no other test running on it, and a free host loopback port 19477. Start with `-no-window -no-audio -no-snapshot -port 5576`. Substitute its exact serial below. The fixture serves a synthetic 24 MiB file on loopback via `adb reverse`; it seeds a configured peer rather than testing the pairing UI. On API 35+ it temporarily sets `activity_manager data_sync_fgs_timeout_duration` to 7000 ms and restores the original value in `finally`.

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

Not covered by these emulator results: physical devices, OEM power management, or a full 15-minute transfer. The shortened platform budget tests the OS callback, not the app's independent cap.
