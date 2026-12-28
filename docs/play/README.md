# Android listing materials · privacy

App: **Allium** (`dev.nekoium.allium`) · Developer: **nekoium**

**Play listing privacy policy URL:** https://nekoium.com/privacy/allium/

**Settings → Privacy policy** in the frozen `91499bc4` candidate still opens https://github.com/nekoium/Allium/blob/main/PRIVACY.md. These listing materials do not change the client or submit anything to Play.

[Repository policy](../../PRIVACY.md) · [Data safety worksheet](DATA-SAFETY.md)

Private inquiries and data deletion requests: [nekopticon@gmail.com](mailto:nekopticon@gmail.com). Never post private information on [public Issues](https://github.com/nekoium/Allium/issues).

On 28 December 2026, ordinary and `Cache-Control: no-cache` anonymous GETs of the listing URL returned identical HTML (HTTP 200, no redirects). The title, date, developer, all 23 policy paragraphs and six link targets matched the [repository policy at verification](https://github.com/nekoium/Allium/blob/b49146e727a358f45b1446bed028debfe5c52ef1/PRIVACY.md) after accounting for formatting. This was a site check, not an Android navigation test.

## Installed builds

27 December 2026, disposable headless Pixel 6 AVD, Android 16 / API 36 Google APIs x86_64 (`BE2A.250530.026.F3`), English, light theme, 1080 × 2400 at 420 dpi. Private ADB server, no accounts, empty inbox, no configured peer or folder. Notification permission granted. Separate fresh installs, **not** an in-place update or a Play install.

| State | Source | Installed APK SHA-256 |
| --- | --- | --- |
| Before | [Published v0.2.4 universal APK](https://github.com/nekoium/Allium/releases/tag/v0.2.4), digest matched release metadata | `b55645b9caa2b68e8deb249a3da252df369e17ebc487e31b7a1b7f0cde36d55e` |
| After | [Integrated source `863e45d`](https://github.com/nekoium/Allium/tree/863e45d9dbb6f282df855085ec9562f8566f85ec), `flutter build apk --debug --target-platform android-x64 --no-pub` | `f6a7d473846780149c029ff2ecf0d3431eb85a1e92303575dc4e0e1fe4d47dbf` |

Both integrated Gradle `:app:dependencies` reports (`debugRuntimeClasspath`, `releaseRuntimeClasspath`, offline) resolved JourneyApps 4.3.0, ZXing Core 3.5.4 and AppCompat 1.8.0, with no ML Kit or Play services coordinates. `tools/check-android-scanner.sh debug` passed for this APK. The merged debug manifest declares `CAMERA`, `allowBackup=false`, `fullBackupContent=false` and `usesCleartextTraffic=false`. These checks do not verify a signed release manifest or delivered splits.

## Settings comparison

Users can check who receives their data and what deletion leaves behind before pairing or selecting a folder. Original `adb exec-out screencap -p` captures, same Settings step and framing in each pair, not widget renders. LAN comparisons use the emulator's virtual network address, not a personal device. No QR codes, folder paths or real content are shown. Background setup now has a disabled Start control rather than a switch.

| Mode / Android font scale | Before | After |
| --- | --- | --- |
| LAN / Tailscale · 100% | [Before](before-1.png) | [After](after-1.png) |
| LAN / Tailscale · 200% | [Before](before-2.png) | [After](after-2.png) |
| Syncthing · 100% | [Before](before-folder-1.png) | [After](after-folder-1.png) |
| Syncthing · 200% | [Before](before-folder-2.png) | [After](after-folder-2.png) |

## Signed-out link check

The 27 December 2026 emulator check below covered the **GitHub URL** in the integrated debug build, not the Play listing site or the frozen candidate. At 100% text, **Privacy policy** was tapped separately in each mode. Chrome 133.0.6943.137 handled the Android `VIEW` intent. No GitHub app, browser account or GitHub session was used. On a fresh browser, choose to continue without an account. Allow the page to finish loading; an early HTTP response alone is not evidence of readable content.

| Entry | Result in Chrome on the AVD | Android Back |
| --- | --- | --- |
| LAN / Tailscale | GitHub URL, HTTP 200, logged out, complete policy | Returned to LAN Settings |
| Syncthing | GitHub URL, HTTP 200, logged out, complete policy | Returned to Syncthing Settings |

Verified on the phone browser via the navigation response status, final URL, logged-out page state, heading, date and last retention sentence. [Browser capture](android-policy.png) shows the **then-live 0.2.4 policy**, not the later revisions. During emulator startup, unrelated system apps displayed not-responding dialogs and an app launch wait timed out. Checks above were made after the UI settled, using fresh Settings state and completed browser navigations. This is not a startup performance test.

## Before release

- Recheck the listing and in-app URLs for signed-out access and matching policy text. Confirm host availability in intended regions and [Play User Data](https://support.google.com/googleplay/android-developer/answer/10144311) requirements. A public GET from one environment doesn't establish universal accessibility or approval.
- Reconcile the [worksheet](DATA-SAFETY.md) with every actual Play artifact and applicable active version. Check signed release manifests, OEM restore, SDK behavior and disclosures. No final Play build, listing or track inventory was reviewed.
- Repeat the link check with the release candidate on physical hardware, including narrow widths, large text, alternate handlers and no browser. `flutter test --no-pub test/widget_test.dart --plain-name 'privacy policy'` covers mocked failures, not these device cases. Include matching final [client captures](../DESIGN.md#release-screenshots) in release notes.
