# Allium — Product and interaction design

Allium is a free, open-source temporary inbox for Windows and Android, in the same family of small personal tools as Myosotis and Lunaria. Open it when needed, paste text or an image, and receive the card on another device.

This document defines the product requirements, interactions, visual language, and shared data contract. [ARCHITECTURE.md](ARCHITECTURE.md) describes the implementation.

## Product scope

- **Platforms:** Windows and Android.
- **Sync:** Syncthing and LAN / Tailscale. Settings and pending content remain local, so cards can be created and edited offline and synced after reconnecting.
- **Content:** text, including links, images, and files. Attach accepts multiple files. Attachments share the existing 20 MiB per-item limit.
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

Notes longer than six rendered lines show **Show more**. Text cards use **Copy** on both platforms. Windows image cards use Copy, while Android image cards use **Download**. File cards download to the system Downloads folder; Windows file cards also copy to the Explorer clipboard. A transient message shows the saved location. Android cards add **Share** next to Copy or Download. **Delete** removes a single card immediately.

### Ordering and expiry

Cards appear newest first. Cards near the top expire later; cards near the bottom expire sooner. Editing content changes neither position nor expiry.

Dragging a card changes its timestamp to fit its new position: slightly newer than the card below it, or slightly older than the card above it at the bottom. This changes its expiry naturally, without pinning or locking. A single timestamp controls both ordering and the 24-hour lifetime.

### Notifications

Newly received cards trigger a system notification with a concise text/link preview or an image label. Rapid arrivals are combined; Android can show an image thumbnail and uses a generic lockscreen preview. Card notifications are enabled by default and can be disabled in Settings. Incoming pairing requests use separate notifications that open the app's six-digit code confirmation without automatically approving.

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

## Shared data decisions

Local JSON and original attachment bytes are the common storage format. Settings include sync mode, multiple peers, notification preferences, and device-specific configuration. Offline creation, editing, and storage continue while peers sleep or disconnect.

Syncthing exchanges files using this model. LAN / Tailscale reads the same records and images and supports multiple peers, avoiding a separate data format for each transport.

Each card stores its own ordering/expiry timestamp. Dragging changes that card's timestamp; there is no global order table that could conflict across devices.

## Implementation details

The initial implementation uses Flutter for the shared Windows/Android interface and a Dart storage/sync core. Platform bridges supply clipboard, sharing, download, window, and notification behavior. Pairing and notification activation are described in [ARCHITECTURE.md](ARCHITECTURE.md), with verification limits in [VALIDATION.md](VALIDATION.md).
