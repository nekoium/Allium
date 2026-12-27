# Allium privacy policy for Android

**Last updated: 27 December 2026** · Applies to Allium 0.2.4 (build 8) for Android.

**Responsible developer:** [nekoium](https://github.com/nekoium/Allium). For privacy questions, [open an Allium issue](https://github.com/nekoium/Allium/issues). Issues are public and posting requires a GitHub account. Do not post your content, device details, addresses, pairing codes, QR images or logs. Reading this policy does not require an account.

Allium is a temporary inbox. You don't need an Allium account. The developer does not run a server for your cards. **Sync can send existing and future cards automatically**, including sensitive text, links and original files. Use only devices, networks and folders you trust.

## What stays on your device

- Allium reads clipboard content when you paste. It also accepts what you type, attach or share to it from another app. It stores cards, attachments and details such as filenames, timestamps, sizes, checksums, revisions and the writing device's generated ID to display, search, transfer and reconcile them. Original files can contain embedded information such as photo locations. Search runs locally.
- Allium keeps settings, device identity, pairing credentials and peer connection details so devices can reconnect. In this version **folder sync can copy settings and credentials too** (see below).
- Incoming notifications can show text, links, filenames or image previews. Android gets the notification, including a generic version for restricted lock screens. Visibility and history depend on system settings and connected devices. Turn off card notifications in Settings or adjust Android's notification controls. Pairing requests and background service notices are separate.

## When data leaves your device

- **LAN / Tailscale.** Even before pairing, nearby devices can learn your device name, generated ID, network addresses and port through discovery. Pairing uses a confirmation code or a QR code containing connection information and a secret. Keep the QR code private. Peers exchange credentials and can receive cards, metadata, attachments and deletion records. The app checks access tokens, but this version uses **unencrypted HTTP** on the LAN. Someone on the network could read or change traffic, including credentials. Don't expose the service to the internet. A VPN such as Tailscale has its own policies and protects only traffic routed through it.
- **Syncthing.** Allium reads and writes a folder you choose. Alongside cards and attachments, its configuration file can include device IDs, peer names, addresses, pairing keys, preferences and folder references. People and services with access could use these keys to access your inbox. Allium does not encrypt these files. The folder provider and any separate sync software you use control further transfers, security and version history.
- **Ongoing sync.** Pairing or selecting a folder can enable background sync automatically. Turn off **Background sync** in Settings to limit background work. This doesn't stop foreground sync. Remove peers on both devices and switch away from a shared folder to stop using that connection. Removing a peer doesn't invalidate a copied access key or erase other copies.
- **Actions you take.** Copy places data on the system clipboard. Share gives the selected app access to the content, and Download saves a separate copy. Opening a link gives the URL to the handling app. Websites, including GitHub for this policy, can receive normal connection information such as your IP address and browser details. These apps and services handle data under their own policies.
- **QR scanning and Google.** Scanning uses the camera with your permission. Google says ML Kit processes images and barcode results on the device without sending them to Google. Allium uses the result to connect to the peer. This build includes Google's bundled scanner. Google describes HTTPS reporting of usage and performance metrics, including installation identifiers, device and app details, scanner configuration, input/output sizes, timing, events and errors, and possible contacts for updates. Google uses metrics for diagnostics, analytics, maintenance, improvement and abuse prevention. You can pair by code without scanning; that is not a guarantee of no SDK traffic. See [ML Kit privacy](https://developers.google.com/ml-kit/terms) and [Google's privacy policy](https://policies.google.com/privacy).

## Retention and deletion

Cards expire 24 hours after their ordering timestamp. Reordering can change that time; editing does not renew it. Delete a card to remove it earlier. Allium keeps a deletion marker without the content until expiry to tell other devices. Cleanup runs when the app can run; unreferenced attachments, staging files and incomplete transfers may remain until cleanup. Shared attachments can remain while another card uses them. Deletion isn't a secure wipe or an immediate recall from disconnected devices.

Settings and identity do not expire with cards. Clearing Allium's app storage in Android settings or uninstalling removes local app data. Android or your device manufacturer may back up or transfer app data, including settings and credentials, and restore it later. Review system backup settings and remove backups separately.

Check other devices, shared folders and their histories, Downloads, clipboard and notification history, and any apps you shared with. Delete those copies separately or contact their operators. Neither clearing Allium nor contacting the developer can erase those copies or Google’s SDK records. Third-party retention and deletion controls depend on the provider.
