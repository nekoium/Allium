# Allium architecture

## Stack and scope

Flutter stable and Dart provide a shared Material 3 interface and storage/sync core for Windows x64 and Android API 29 or later. Plugins and small native bridges provide Windows window management, global shortcuts and clipboard access, plus Android sharing, Downloads and notifications. There is no web target.

Separate Kotlin/Windows native applications would duplicate the UI, model and sync code. Electron with an Android WebView would need two runtime bridges and a larger desktop package. Flutter fits the shared Material 3 interaction contract in [DESIGN.md](DESIGN.md) and [ui-preview.html](ui-preview.html).

## Modules

- `lib/core/model.dart`: versioned JSON records, input validation, 24-hour lifetime and timestamp ordering.
- `lib/core/store.dart`: per-card JSON, original images, atomic writes, 24-hour auto-purge, deletion tombstones, directory scanning and conflict resolution.
- `lib/core/sync.dart`: LAN / Tailscale HTTPS server and periodic bidirectional multi-peer sync, independent of the UI.
- `lib/core/pairing.dart`: passive UDP discovery responder, active Nearby scanning, expiring code confirmation and QR pairing.
- `lib/core/notifications.dart`: bounded card summaries and burst coalescing, consumed by `AppController`.
- `lib/platform.dart` and `android/.../MainActivity.kt`: platform services and lifecycle integration.
- `lib/ui/`: Plum & Lilac theme, card stream, inline editing and peer settings.
- `test/`: persistence, expiry, ordering, external directory sync, multi-node HTTPS and widget checks using temporary directories.

## Storage

The platform application-support directory holds a generated `device-id` and an `Allium` subdirectory:

```text
Allium/
  config.json
  cards/<uuid>.json
  images/<sha256>.<png|jpg|gif|webp>
  files/<sha256>.bin
  exports/<card-id>/<original-name>  # Windows clipboard staging
```

`config.json` is a local migration marker. A separate `identity.v2` record holds identity, peer grants and preferences; see [device security](security/README.md). Each card contains `schema`, `id`, `kind`, `text`, `image` or `file` and `name`, `timestamp`, `revision`, `writer` and `deleted`. Inline images and resumable image previews may carry a validated source basename in `imageName`. It is search metadata (`name` in CLI results), never an export name or a replacement for the file transport's `name`. Old clients can omit it; for the same ID and blob a known basename survives an unnamed reorder. `timestamp` alone controls ordering and expiry. `revision` is a Lamport revision number, not another clock.

Editing increments the revision without changing the timestamp. Moving a card updates only its timestamp and revision. The implementation uses the midpoint between neighbors, or a 1 ms offset at the ends. If floating-point precision leaves no room, it rejects the move instead of changing other cards' lifetimes.

Writes use a temporary file in the destination directory followed by replacement. Records must satisfy the schema, size limits, UUID naming and image-hash naming rules. Deletion wins over an edit; other conflicts resolve deterministically by `(revision, writer, canonical JSON)`. A manual deletion leaves a content-free tombstone only while the card is unexpired (`timestamp + 24h > now`), preventing old offline devices from restoring it. Once a card expires, whether live or deleted, its `cards/<id>.json` file is deleted from disk and from the Syncthing folder and evicted from memory; no tombstone is written. Incoming expired records are ignored by `scan()`, `merge()` and folder sync. Unreferenced images and file blobs are removed after deletion/expiry with a short grace period for incoming blobs. Clipboard exports are removed when their cards expire or are deleted. Invalid or partially written external JSON cannot replace a valid in-memory record.

## Sync

Syncthing mode exchanges card and image files with a selected shared folder. The application periodically scans and merges complete records, ignoring temporary and Syncthing conflict files. Files are streamed through the filesystem or Android SAF and verified by hash before their records appear. Android providers must support renaming temporary sibling documents for attachment writes. On Android, a system document-tree picker grants access; a native bridge mirrors files with the internal working directory without broad storage permission. Configuration is never published or restored from a shared folder. Recognizable legacy Allium configuration maps are removed after local migration.

LAN / Tailscale uses the same records and originals. HTTPS `/v1/records` merges records in both directions; `/v1/images/<hash.ext>` transfers images and `/v1/files/<hash.bin>` streams general files. `X-Allium-Files: 1` enables ordinary files through 20 MiB, `X-Allium-Large-Files: 1` adds support through 128 MiB for 0.2.1 and `X-Allium-Resume: 1` additionally supports larger files without a product ceiling. Both GET and POST filter the list before sending it, since 0.2.1 rejects a whole list containing an unsupported size. Images and folder mode retain their 20 MiB limit. Android copies a content URI once to private staging, measures that snapshot, then hashes and renames it after confirmation. Windows streams the selected path to a private snapshot. Both require the confirmed byte count.

Large records add `size` in bytes. A receiver merges the record once without advertising an incomplete blob. It can pull via GET (`Range: bytes=N-` for a nonzero offset, requiring 206 and matching `Content-Range`) or request a PUT via `X-Allium-Want-File` and `X-Allium-Offset` on the records POST. A resumed PUT must include the corresponding `Content-Range`. Both paths require the remaining `Content-Length`, even for a suffix smaller than 20 MiB. Separate connections, two concurrent large receives and two outbound pushes, and a single active receive per hash keep record sync independent.

`files/<hash>.bin.<size>.part` stores incoming bytes. Its `.blocks` sibling contains one SHA-256 digest per complete MiB. Recovery checks the prefix in order and only reuses matching blocks; incomplete or inconsistent tails are overwritten. The journal detects local corruption, not a dishonest source. The whole file must match both length and the original SHA-256 before atomic publication. Verification and progress do not edit the card. Network stalls have an inactivity timeout, not a whole-file deadline. Transient failures retry on record exchanges after 2, 4, 8 and 16 seconds; storage and verification errors require manual retry. Retry counts are in memory. A local `files/<hash>.bin.cancelled` marker survives restart until manual retry or removal of the last live reference. Cancelled, orphaned and expired partials are removed. Run `flutter test --dart-define=ALLIUM_BULK=true test/resume_test.dart` to exercise real 2 GiB+1 GET and 4 GiB+1 PUT loopback transfers with forced disconnection and store reopening (allow at least 13 GiB free).

Peers retry independently, so an offline node does not block others. Addresses accept only HTTPS hosts and ports, without user information, query strings or additional paths. The default listening port is 9527.

Discovery on UDP 9528 and QR contain public hints, not authorization. Both devices must confirm a matching code within two minutes. Each pair has a separate bearer grant. All requests use pinned TLS, with no HTTP fallback; see [protocol and lifecycle](security/README.md).

## Platform behavior

Windows Ctrl+Alt+Q toggles a 380×548 frameless floating window. The runner registers the key with `MOD_NOREPEAT` and routes `WM_HOTKEY` into the existing window toggle. Settings uses the per-user Windows Run registry entry to launch hidden at sign-in. Ctrl+V creates cards when the search field is not focused. File copy writes Unicode `CF_HDROP` and `Preferred DropEffect` (`DROPEFFECT_COPY`), using a temporary copy with the original display name. Explorer drops arrive through `WM_DROPFILES`. Creating content keeps the window open; blur, Escape or the shortcut hides it. The tray menu provides Open and Exit. A per-user/session named mutex prevents duplicate engines, stores and tray icons, with a named event preserving activation during primary startup. Repeated launches restore the existing window silently. Windows balloons modify tray_manager's existing icon, and clicks restore the window; there is no extra notification icon or Windows toast dependency. The bridge relies on the pinned tray_manager 0.5.2 icon ID and callback message.

Android receives single or multiple shares and sends text or granted `FileProvider` URIs through the system chooser. Images and files download through MediaStore.Downloads; the bridge returns the actual saved display name. Notifications default to enabled, request system permission when needed, and open the main view when activated. Card summaries collapse whitespace, preserve grapheme boundaries within 255 UTF-16 units, and coalesce arrivals over 700 ms. Android optionally decodes an app-local image at thumbnail resolution off the UI thread, uses PRIVATE visibility with a generic public lockscreen version, and skips delivery when permission is denied. Pairing has its own notification channel independent of the card preference and opens code verification without approving. Android's [one-shot dataSync service](ANDROID-SESSIONS.md) retains the cached engine for a confirmed large-file Send or a manual Start. Send is scoped to the confirmed card IDs and existing pairing grants; the automatic pass does not exchange the rest of the inbox. An authenticated scoped GET sends `X-Allium-Send-Only: 1` and gets capabilities without reverse records. A GET response carrying the same flag advertises a one-way offer: a current receiver pulls without pushing any local attachments, images or metadata back. On a scoped records POST, the receiver returns `X-Allium-Send-Only: ack` with only the verified subset of offered IDs, matching ID, hash and size. A sender can also request `X-Allium-Written: 1`. The response can contain up to two `cardId:bytes` pairs for those offers, separated by commas, deduplicated by file. Strictly increasing counts are activity hints only, never trusted offsets, permission to publish or proof of delivery. Older peers ignore the optional flags. Their reverse records are ignored during a scoped Send; a legacy reverse upload is refused and can cause that peer to report a sync error until normal foreground sync resumes. With no session, hiding Allium closes LAN and discovery sockets and pauses folder sync. A foreground return resumes ordinary sync, never the service.

The UI follows the existing icon, Material Icons, color, typography and spacing contract. Errors use transient messages rather than silent data loss or permanent status badges.

## Verification boundary

Automated checks cover recovery, edit-without-renewal, expiry boundaries, single-timestamp ordering, deletion convergence, multi-peer/image/authentication behavior, folder imports and settings persistence. Windows Release and Android Debug builds have passed. Clipboard integration, global shortcuts, Android hardware sharing, notification permission/activation, Downloads, Tailscale and a real Syncthing installation require platform checks; current evidence is in [VALIDATION.md](VALIDATION.md).
