# Allium architecture

## Stack and scope

Flutter stable and Dart provide a shared Material 3 interface and storage/sync core for Windows x64 and Android API 29 or later. Plugins and small native bridges provide Windows window management, global shortcuts and clipboard access, plus Android sharing, Downloads and notifications. There is no web target.

Separate Kotlin/Windows native applications would duplicate the UI, model and sync code. Electron with an Android WebView would need two runtime bridges and a larger desktop package. Flutter fits the shared Material 3 interaction contract in [DESIGN.md](DESIGN.md) and [ui-preview.html](ui-preview.html).

## Modules

- `lib/core/model.dart`: versioned JSON records, input validation, 24-hour lifetime and timestamp ordering.
- `lib/core/store.dart`: per-card JSON, original images, atomic writes, 24-hour auto-purge, deletion tombstones, directory scanning and conflict resolution.
- `lib/core/sync.dart`: LAN / Tailscale HTTP server and periodic bidirectional multi-peer sync, independent of the UI.
- `lib/core/pairing.dart`: passive UDP discovery responder, active Nearby scanning, expiring code confirmation and QR pairing.
- `lib/core/notifications.dart`: bounded card summaries and burst coalescing, consumed by `AppController`.
- `lib/platform.dart` and `android/.../MainActivity.kt`: platform services and lifecycle integration.
- `lib/ui/`: Plum & Lilac theme, card stream, inline editing and peer settings.
- `test/`: persistence, expiry, ordering, external directory sync, multi-node HTTP and widget checks using temporary directories.

## Storage

The platform application-support directory holds a generated `device-id` and an `Allium` subdirectory:

```text
Allium/
  config.json
  cards/<uuid>.json
  images/<sha256>.<png|jpg|gif|webp>
```

`config.json` stores device-specific settings keyed by device ID: sync mode, peers, notifications, port, pairing key and shared-folder selection. Each card contains `schema`, `id`, `kind`, `text` or `image`, `timestamp`, `revision`, `writer` and `deleted`. `timestamp` alone controls ordering and expiry. `revision` is a Lamport revision number, not another clock.

Editing increments the revision without changing the timestamp. Moving a card updates only its timestamp and revision. The implementation uses the midpoint between neighbors, or a 1 ms offset at the ends. If floating-point precision leaves no room, it rejects the move instead of changing other cards' lifetimes.

Writes use a temporary file in the destination directory followed by replacement. Records must satisfy the schema, size limits, UUID naming and image-hash naming rules. Deletion wins over an edit; other conflicts resolve deterministically by `(revision, writer, canonical JSON)`. A manual deletion leaves a content-free tombstone only while the card is unexpired (`timestamp + 24h > now`), preventing old offline devices from restoring it. Once a card expires, whether live or deleted, its `cards/<id>.json` file is deleted from disk and from the Syncthing folder and evicted from memory; no tombstone is written. Incoming expired records are ignored by `scan()`, `merge()` and folder sync. Original images are removed after deletion/expiry when no live card references them, with a short grace period for incoming images. Invalid or partially written external JSON cannot replace a valid in-memory record.

## Sync

Syncthing mode exchanges card and image files with a selected shared folder. The application periodically scans and merges complete records, ignoring temporary and Syncthing conflict files. On Android, a system document-tree picker grants access; a native bridge mirrors files with the internal working directory without broad storage permission. The shared folder also contains `config.json`, with each device's settings under its device ID; the application preserves other devices' entries without adopting them locally.

LAN / Tailscale uses the same records and originals. HTTP `/v1/records` merges records in both directions; `/v1/images/<hash.ext>` retrieves images. Peers retry independently, so an offline node does not block others. Addresses accept only HTTP/HTTPS hosts and ports, without user information, query strings or additional paths. The default listening port is 9527.

Each device generates a random pairing key. Peers authenticate using `Authorization: Bearer`; unauthorized requests, path traversal, oversized requests and unsupported image formats are rejected. Key-free discovery uses UDP 9528: an active Nearby screen broadcasts probes every three seconds, while other running LAN peers only respond with a unicast announcement. HTTP pairing readiness and two-minute session expiry are independent of scanning and Settings visibility. Incoming requests expose a matching six-digit code with Allow/Reject at the app root; credentials are exchanged only after approval, or with a valid QR capability. LAN HTTP is plaintext and intended for trusted networks. Use Tailscale's encrypted network between networks rather than exposing the server publicly.

## Platform behavior

Windows Ctrl+Shift+Space toggles a 380×548 frameless floating window. Ctrl+V creates a card when the search field is not focused. Creating content keeps the window open; blur, Escape or the shortcut hides it. The tray menu provides Open and Exit. A per-user/session named mutex prevents duplicate engines, stores and tray icons, with a named event preserving activation during primary startup. Repeated launches restore the existing window and show an informational snackbar. Windows balloons modify tray_manager's existing icon, and clicks restore the window; there is no extra notification icon or Windows toast dependency. The bridge relies on the pinned tray_manager 0.5.2 icon ID and callback message.

Android receives single or multiple `text/plain` and `image/*` shares. Images download through MediaStore.Downloads. Notifications default to enabled, request system permission when needed, and open the main view when activated. Card summaries collapse whitespace, preserve grapheme boundaries within 255 UTF-16 units, and coalesce arrivals over 700 ms. Android optionally decodes an app-local image at thumbnail resolution off the UI thread, uses PRIVATE visibility with a generic public lockscreen version, and skips delivery when permission is denied. Pairing has its own notification channel independent of the card preference and opens code verification without approving. Passive sockets continue while the process is alive, but there is no foreground service: Doze, process death and Wi-Fi filtering can stop background delivery; launch or foreground resume reconciles again.

The UI follows the existing icon, Material Icons, color, typography and spacing contract. Errors use transient messages rather than silent data loss or permanent status badges.

## Verification boundary

Automated checks cover recovery, edit-without-renewal, expiry boundaries, single-timestamp ordering, deletion convergence, multi-peer/image/authentication behavior, folder imports and settings persistence. Windows Release and Android Debug builds have passed. Clipboard integration, global shortcuts, Android hardware sharing, notification permission/activation, Downloads, Tailscale and a real Syncthing installation require platform checks; current evidence is in [VALIDATION.md](VALIDATION.md).
