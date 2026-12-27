# Allium — Product and interaction design

Allium is a free, open-source temporary inbox for Windows and Android, in the same family of small personal tools as Myosotis and Lunaria. Open it when needed, paste text or an image, and receive the card on another device.

This document defines the product requirements, interactions, visual language, and shared data contract. [ARCHITECTURE.md](ARCHITECTURE.md) describes the implementation.

## Product scope

- **Platforms:** Windows and Android.
- **Sync:** Syncthing and LAN / Tailscale. Settings and pending content remain local, so cards can be created and edited offline and synced after reconnecting.
- **Content:** text, including links, images, and files. Attach accepts multiple files. Images and shared-folder files are limited to 20 MiB each. Ordinary LAN / Tailscale files have no fixed cap with 0.2.2+ on both devices. Confirm above 20 MiB. Respect storage and older receivers (128 MiB for 0.2.1; 20 MiB for earlier file-capable versions).
- **Presentation and retention:** a lightweight Material 3 card stream with immediate search filtering. The search field also creates quick notes. Cards expire after 24 hours by default.
- **Outside the first version:** hosted cloud accounts, a separate web application, and automatic background replacement of the system clipboard.

## Core interactions

### Search, quick notes, and creation

The top bar uses the placeholder `Search`, without explanatory copy. When empty, it shows **Paste** and **Attach** buttons. Paste creates cards from clipboard content; Attach adds files, including images. Drop files into the inbox to add them without a picker.

Typing immediately filters the stream. The trailing actions become **Create card (↵)** followed by **Clear (✕)**. On Windows, Enter creates a card and Shift+Enter inserts a newline. On Android, the keyboard's Enter inserts a newline; the ↵ button submits. Submission clears the field and restores Paste and Attach.

Clear empties the field and removes focus, dismissing the mobile keyboard. On Windows, Ctrl+V creates a card when the search field is not focused. Android also receives text, images and files through the system share sheet.

### Window visibility

Creating or pasting a card keeps the window open so the user can inspect it, add another card, or edit content. On Windows, losing focus, pressing Escape, or invoking the global shortcut again hides the window.

### Editing, links, and card actions

Clicking a link opens it in the default browser. Clicking the remaining area of a text card starts borderless editing in place, preserving the card's dimensions and layout when entering edit mode. Clicking an image opens a larger preview.

Only notes exceeding six rendered lines get a white bottom fade and a timestamp-row chevron with **Show more** / **Show less** labels. Remove the fade on expansion and hide both controls while editing without changing card height. Preserve links and the drag target.

Text uses **Copy**. Windows images use Copy; Android images use **Download**. File cards retain the extension when shortened in the middle and expose the full name. On Windows only Copy is primary; Download is secondary. Android adds **Share**. After a successful download anchor **Saved to Downloads** at the bottom with **Open folder** (Windows) or **Open** (Android). Never show a filesystem path or exception in feedback.

Keep the filename above one muted status. A 3 dp Plum track and a shared unit (`1.88 / 3 GiB`) are for active progress only. Waiting, automatic retry, verification, cancellation and short failure reasons have no track. Offer **Retry** after automatic retries stop, **Restart** after cancellation, and Copy, Download or Share only after verification. Separate Cancel / Retry from Delete by 12 dp, never a vertical line. Cancel preserves the card; Delete removes it. Before losing progress ask **Discard progress?** with **Discard** and primary **Keep transfer**. Confirm large sends on white, radius 16, padding 20, heading 18–21, icon, full wrapping name, one size, Cancel and Send.

Keep upgrade advice visible independently of expandable peer address, port and last sync. Show effective startup, notification and background restrictions inline with an off switch and **Open settings**. Refresh on return. Advertise the Windows shortcut only in the native tray menu and only on successful registration.

### Ordering and expiry

Cards appear newest first. Cards near the top expire later; cards near the bottom expire sooner. Editing content changes neither position nor expiry.

Dragging a card changes its timestamp to fit its new position: slightly newer than the card below it, or slightly older than the card above it at the bottom. This changes its expiry naturally, without pinning or locking. A single timestamp controls both ordering and the 24-hour lifetime.

### Notifications

Newly received cards trigger a system notification with a concise text/link preview or an image label. Rapid arrivals are combined; Android can show an image thumbnail and uses a generic lockscreen preview. Card notifications are enabled by default and can be disabled in Settings. Incoming pairing requests use separate notifications that open the app's two-line verification code confirmation without automatically approving.

## Visual language: Material 3, Plum & Lilac

The interface uses the Allium mark and standard Material Icons. Keep labels brief, without explanatory text, technical badges, or persistent status labels. Icons share consistent geometry and a 2 dp stroke proportion.

| Role | Value |
| --- | --- |
| Primary, Plum | `#543675` |
| Primary container / text | `#EAE0F7` / `#311B4A` |
| Accent, Lilac | `#8D6AB3` |
| Title, Aubergine | `#311B4A`, 21 px |
| Standalone flower mark | 27 px |
| Surface | `#F8F7FA` |
| Card | `#FFFFFF`, 16 px corners, light shadow |
| Search container | `#EFEBF4` |
| Body text | `#211B29` |
| Secondary text and icons | `#665E72` |
| Dividers and outlines | `#DDD6E6` |

The header contains the Allium icon/name and Settings, with extra top spacing on Windows. A capsule-shaped, multiline Search field sits below it. Card footers place a minimal timestamp on the left and Copy/Download and Delete on the right.

[ui-preview.html](ui-preview.html) contains the interaction prototype, color tokens, type scale, card layouts, and multi-peer Settings layout. [ICON-DESIGN.md](ICON-DESIGN.md) documents the icon geometry and assets. The preview uses fictional sample content and reserved example addresses.

## Screenshot acceptance

Use Roboto 15/23 for body copy, 12/18 for timestamps and transfer detail, 19 for action icons, 16 outer padding, 12 between cards, 8 between contents, and radius 26 for Search. Respect system text scaling. Use the palette above and one primary action per group. Compare each state against a same-size client capture on the previous version, at both 100% and 200% text. Inspect images for wrapping, clipping, focus and overlap; exercise behavior separately.

| Client | Required checks |
| --- | --- |
| Windows 340 × 400 and 380 × 548 | Targets at least 40, visible keyboard focus, blocked startup and return, tray registration and conflict, Escape, save then open folder. |
| Android 320 and 360 dp wide | Touch targets at least 48 dp, Back returns to inbox, notification denial independent of background restriction, settings return, save then open. |
| Both | Long paths and filenames, extension and full name, six vs seven rendered lines, expand, collapse, edit and blur, accessible action names, keyboard or screen reader navigation. |
| Transfers | Wait, active, disconnect and auto-retry, exhausted retries, low space, Cancel versus Delete, keep versus discard, restart, verify, complete, large confirmation and bottom feedback. No empty tracks or false success. |

Record build and device details. Label fixture scenarios separately from actual network, storage and OS tests. Use clean isolated profiles. Review release images for private data and verify tag-pinned image URLs before publication.

### Release screenshots

When an existing UI or interaction changes, include a visibly labeled **Before** (previous release) / **After** (candidate) screenshot pair in the Release Notes for each affected platform. Show the same task at the same step with matching sample data, theme, logical viewport, text scale and framing. Add a sentence explaining what users can now do more easily or safely.

Every desktop screenshot, including each half of a comparison, must be rendered natively at **at least 2×** and be **at least 760 physical pixels wide**. For the README, capture 380 × 548 logical pixels at 2× for a 760 × 1096 PNG. Never use 1× captures or upscale an image. [Verify the original PNGs and render scale](VALIDATION.md#release-screenshot-checks) before acceptance.

## Shared data decisions

Local JSON and original attachment bytes are the common storage format. Settings include sync mode, multiple peers, notification preferences, and device-specific configuration. Offline creation, editing, and storage continue while peers sleep or disconnect.

Syncthing exchanges files using this model. LAN / Tailscale reads the same records and images and supports multiple peers, avoiding a separate data format for each transport.

Each card stores its own ordering/expiry timestamp. Dragging changes that card's timestamp; there is no global order table that could conflict across devices.

## Implementation details

The initial implementation uses Flutter for the shared Windows/Android interface and a Dart storage/sync core. Platform bridges supply clipboard, sharing, download, window, and notification behavior. Pairing and notification activation are described in [ARCHITECTURE.md](ARCHITECTURE.md), with verification limits in [VALIDATION.md](VALIDATION.md).
