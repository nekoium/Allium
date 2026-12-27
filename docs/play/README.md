# Android listing materials · privacy

App: **Allium** (`dev.nekoium.allium`)

Privacy policy URL: https://github.com/nekoium/Allium/blob/main/PRIVACY.md

Use this exact HTTPS URL in the listing and **Settings → Privacy policy**. [Policy source](../../PRIVACY.md) · [Data safety worksheet](DATA-SAFETY.md). Not a submission. The canonical URL requires the file on the public default branch; don't ship the link before verifying it there.

## Settings comparison

Android users can review what sync sends and what deleting a card leaves behind. Same isolated, empty LAN profile, offline, no peers, notifications allowed, background sync off. Before: v0.2.4. After: this change on `0672051`. Headless Flutter widget previews with Android platform flags and simulated system state, Roboto, 390 × 844 logical at 2× (780 × 1688 PNG). No resampling. These are **not** installed client screenshots. Desktop and Apple UI are unchanged.

| Text scale | Before | After |
| --- | --- | --- |
| 100% | [Before](before-1.png) | [After](after-1.png) |
| 200% | [Before](before-2.png) | [After](after-2.png) |

## Before release

- Confirm that the public project owner (`nekoium`, [license](../../LICENSE)) and [issue tracker](https://github.com/nekoium/Allium/issues) are appropriate for the listing. No verified private privacy contact or Play publisher identity is assumed. Confirm a channel for confidential requests; never solicit sensitive details on Issues.
- Reconcile the [worksheet](DATA-SAFETY.md) against every active Play build and date the policy for the actual versions. Check [Play User Data](https://support.google.com/googleplay/android-developer/answer/10144311), including handling of sensitive data, in-app disclosures and consent. The policy link alone cannot provide consent.
- On an isolated Android device with a signed-out browser and no GitHub app intercept, open Settings in both sync modes, tap **Privacy policy**, and verify the exact URL above, title, date and full readable text without sign-in, download or edit access. Check external handler behavior, unavailable browser feedback, Back to Settings, small widths and 100%/200% text. Record build, OS, browser, response, final URL and date. Confirm global accessibility and suitability of the host; a single HTTP 200 cannot establish that.
- Repeat the matched [client captures](../DESIGN.md#release-screenshots) after integration for release notes. `flutter test --no-pub test/widget_test.dart --plain-name 'privacy policy'` checks dispatch and failure feedback, not page availability or device behavior.
