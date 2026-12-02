# Allium v1 implementation plan

**Goal:** implement the Windows/Android temporary inbox defined in DESIGN.md and ui-preview.html.

**Architecture:** Flutter UI, a shared Dart JSON/image store and multi-peer HTTP sync core, plus platform service bridges.

**Specification:** [DESIGN.md](DESIGN.md), [ARCHITECTURE.md](ARCHITECTURE.md), [ui-preview.html](ui-preview.html).

## Constraints

- JSON and original images are the common storage format for both sync modes.
- A single timestamp controls ordering and the 24-hour lifetime; editing preserves it.
- Use Material 3 Plum & Lilac and standard Material Icons, without extra explanatory UI copy or badges.
- Windows stays open after creating a card. Android image downloads go to Downloads.

## Implementation and checks

- [x] Create Flutter Windows/Android projects and pin dependencies; retain existing assets and the MIT license.
- [x] Test and implement model/store recovery, expiry boundaries, edit timestamps, ordering, concurrent merge, deletion, malformed records and input limits.
- [x] Test and implement three-node sync, offline peers, authentication, image hashes, external JSON and deletion tombstones with 24-hour auto-purge.
- [x] Implement search/quick notes, fixed-size inline editing, links, image preview, dragging, multiple peers, shared folders and notification settings; add widget checks.
- [x] Implement Windows window/shortcut/tray/clipboard/notification services and Android sharing/Downloads/document-tree/notification integration.
- [x] Run formatting, analysis, tests, Windows Release and Android Debug builds. Record actual results and pending manual checks in [VALIDATION.md](VALIDATION.md).

## Review focus

- Interrupted sync and partial files must not corrupt valid content.
- Offline stale records must not restore deleted or expired cards.
- Invalid paths, oversized requests and incorrect keys must be rejected.
- Shared images must remain while a live card still references them.
- Input-method composition, link clicks and editing transitions must not submit unexpectedly, shift the layout or hide the window unexpectedly.

## Public release preparation

- [x] Translate the documentation and preview; remove private provenance and machine-specific examples.
- [x] Audit source, history, author metadata, assets and packaged binaries; prepare clean local history.
- [x] Package Windows x64 with its dependencies, licenses and a SHA-256 checksum; validate an isolated local Scoop install.
- [x] Confirm the package name, publish the repository/release and shared-bucket manifest, then verify the public download and Scoop installation.
