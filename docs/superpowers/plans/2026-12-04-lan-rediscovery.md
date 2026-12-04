# LAN rediscovery Implementation Plan

> **For agentic workers:** Execute task-by-task in this dispatched worker; no helper agents.

**Goal:** Recover paired LAN peers automatically, race endpoint connections, and show compact peer status; deliver local Windows and Android builds.

**Architecture:** Shared model address ordering feeds pairing, persistence and UI. Pairing authenticates rediscovered endpoints before replacement, then the controller requests immediate sync; PeerSync races initial authenticated requests and completes one exchange.

**Tech Stack:** Dart/Flutter, dart:io HTTP/UDP, existing material_ui widgets, PowerShell packaging, Android SDK adb.

**Spec:** `docs/superpowers/specs/2026-12-04-lan-rediscovery-design.md`

## Global Constraints
- Preserve peer device ID, key, name and legacy localhost/127.0.0.1 compatibility.
- No new dependencies, explanatory UI prose, GitHub release or tag.
- Use existing Plum/Lilac tokens and wrapping compact rows.
- Verify Bearer credentials before persisting new endpoints; no UDP credential adoption.

## Review Focus
- Spoofed IDs/incorrect keys never replace endpoints.
- Peer removal/mode switch/close during verification never restores a peer.
- Slow/failing race losers cannot overwrite success or mutate records.
- Port changes and Tailscale retention work without Nearby.
- Long names/addresses/status fit 320px widths and enlarged text.

### Task 1: Address policy
Files: `lib/core/model.dart`, `lib/core/pairing.dart`, `test/pairing_test.dart`.
- [x] Add sorting/filtering tests covering 192.168 before 10/172/Tailscale/bridge, link-local and loopback compatibility.
- [x] Implement shared `orderedAddresses` / `orderedIps` helpers, consume in Peer and DeviceInfo/interface collection.
- [x] Run targeted tests.

### Task 2: Concurrent sync and verified rediscovery
Files: `lib/core/sync.dart`, `lib/core/pairing.dart`, `lib/controller.dart`, `test/pairing_test.dart`.
- [x] Test simultaneous requests with a stalled candidate, status success/failure and cancellation.
- [x] Add concurrent authenticated records request selection and per-peer status; preserve one exchange and existing errors compatibility.
- [x] Test UDP matching ID refresh after authentication, wrong key/unknown ID rejection, port change, Tailscale retention and mode/removal safeguards.
- [x] Add paired heartbeat and verification callback; controller wires verification to PeerSync, persistence to immediate sync and state notifications.
- [x] Run targeted tests.

### Task 3: Compact peer UI
Files: `lib/ui/settings.dart`, `test/widget_test.dart`.
- [x] Add state rendering and narrow/enlarged-text tests.
- [x] Extend existing rows with a small semantic dot/status and concise active endpoint, using existing tokens and wrapping text.
- [x] Run tests, analyze and formatting checks, inspect diff, commit cleanly.

### Task 4: Local delivery
- [x] Build Windows release using packaging conventions; build Android release APK.
- [x] Stop only Scoop Allium, copy runtime files, relaunch hidden without intrusive consoles, compare hashes and verify 9527/9528 ownership.
- [x] Inspect Settings in the native app and verify no overflow; record any verification limits.
- [x] Check adb devices and explicitly select a serial for install/launch if attached, otherwise report exact APK path.
- [x] Prepare coordinator commit, tests, modified symbols and delivery evidence for a body-file report.

## Verification results

- `flutter test`: all 53 tests passed; `flutter analyze --no-pub`: no issues; formatter: 19 files unchanged.
- `tools/Package.ps1`: Windows release built and packaged locally; all 36 staged files match the updated Scoop installation.
- Scoop Allium exited through its main message loop, then the updated executable launched from `current` and owned TCP 9527 / UDP 9528; unauthenticated HTTP records returned 401.
- Native Settings screenshots inspected at 746px and 666px physical widths; no horizontal overflow, ordered addresses and compact syncing/offline indicators. The narrower frame was constrained by the existing Windows minimum size; 320 logical pixels and 1.5x text are additionally covered by widget tests.
- Signed release APK built successfully and `apksigner verify` passed using the authorized local release keystore; no signing values were logged or committed.
- `adb devices`: no attached Android devices, so installation/physical Android launch remain untested.
- Build artifacts and the detailed local delivery report live in ignored `dist/`; no release or tag was published.
