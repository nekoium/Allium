# Pairing Trial Implementation Plan

> **For agentic workers:** Implement task-by-task in this dispatched worker; no helper workers are authorized.

**Status:** Implemented and verified; detailed results and explicit physical-device limitations are recorded in `docs/VALIDATION.md`. The checkboxes below preserve the original implementation checklist rather than claiming every optional native interaction was exercised.

**Goal:** Deliver runnable Windows and Android trials with clean Settings and bidirectional discovery/code/QR pairing.

**Architecture:** Keep CardStore and PeerSync as the persistence/transport primitives. Add a focused pairing/discovery service used by AppController and Settings; route pairing requests through the existing HTTP listener. Retain backwards-compatible peers and try their validated candidate addresses sequentially.

**Tech Stack:** Flutter 3.50.1, Dart 3.14.0, Material UI, dart:io UDP/HTTP, crypto, pure-Dart QR and Android scanner.

**Spec:** `docs/superpowers/specs/2026-12-02-pairing-trial-design.md` (approved by coordinator).

## Global Constraints

- Notifications remains above Sync; search alignment and Android Bootstrap fixes remain.
- UDP discovery 9528; HTTP defaults to 9527 and falls back to an available port.
- No Port field, Key button or manual Peers form; brief labels and Plum & Lilac style.
- Android SDK 37 / target 36 / min 29 / Java 25; no remote push or publication.
- Run this work locally, yourself; install only on the designated test phone.

## Review Focus

- Malformed/oversized discovery, QR and handshake bodies must not change peers.
- Rejected, cancelled, expired or wrong-token handshakes must not exchange keys.
- Port conflicts and unavailable first IPs must not prevent otherwise reachable peers.
- Legacy peers must still load and sync without metadata loss.
- Narrow layouts, keyboard/camera cancellation and permission denial must remain usable.

### Task 1: Peer metadata and transport

Files: `lib/core/model.dart`, `lib/core/sync.dart`, `test/core_test.dart`.

- [ ] Extend Peer with optional identity/name and normalized address candidates, preserving the existing constructor and JSON.
- [ ] Add optional pairing-request handler to PeerSync and default-port fallback; retain explicit test-port behavior.
- [ ] Retry complete sync over candidate URLs and preserve existing limits/auth/no-redirect behavior.
- [ ] Test old/new peer JSON, invalid candidates, port fallback and candidate failover.

### Task 2: Discovery and pairing service

Files: new `lib/core/pairing.dart`, new `test/pairing_test.dart`, `lib/controller.dart`, `android/app/src/main/AndroidManifest.xml`.

Interfaces: `DeviceInfo` provides bounded identity/name/IPv4s/port JSON and `toPeer(key)`; `PairingService` owns `self`, `nearby`, `pending`, `start`, `setDiscovering`, `pair`, `allow`, `reject`, `cancel`, `connectQr`, `handle`, `close`, and change notifications.

- [ ] Add validated, versioned public device and private QR payloads.
- [ ] Add expiring key-free UDP discovery and interface-address refresh.
- [ ] Add bounded random-token/nonce request/status/complete/cancel routes and six-digit code agreement; persist both sides only after authorization.
- [ ] Add capability-authorized QR reciprocal pairing and at most 64 peers.
- [ ] Wire lifecycle, LAN mode changes, listener errors and Settings visibility through AppController.
- [ ] Test code agreement, rejection/cancellation/expiry/wrong tokens, reciprocal code and QR save, malformed payloads and discovery filtering.

### Task 3: Clean Settings and QR camera

Files: `lib/ui/settings.dart`, new `lib/ui/qr_scanner.dart`, `lib/ui/app.dart`, `pubspec.yaml`, `pubspec.lock`, `test/widget_test.dart`.

- [ ] Add lean QR rendering and Android scanner dependencies; inspect APIs and native configuration before using them.
- [ ] Replace manual LAN controls with This device, optional inline own QR, pairing confirmation, Nearby and Peers.
- [ ] Render all names/addresses consistently, wrap constrained text, provide None states, cancellation/loading/error handling and semantic button labels.
- [ ] Update narrow-layout and stationary-Notifications tests; retain search/card/image-preview regressions.

### Task 4: Verify and deliver

Files: `docs/VALIDATION.md`; ignored `.tmp/` for evidence.

- [ ] Run formatting, `dart analyze`, `flutter test --no-pub` and focused network tests.
- [ ] Run `flutter clean` and Bootstrap; verify generated Android JNI registrants.
- [ ] Build Windows release and Android debug; check running Scoop paths without overwriting installations.
- [ ] Install APK with `adb -s <serial> install -r`, launch, verify process survival and clean filtered logcat.
- [ ] Launch trial Windows build; capture available native screenshots and exercise live discovery/pairing if network permits.
- [ ] Document exact paths, results and remaining physical-camera/network limitations; review diff and commit this branch without pushing.
