# Allium privacy policy for Android

**Updated 27 December 2026 · Developer: [nekoium](https://github.com/nekoium/Allium)**

For private questions or data deletion requests, email nekoium at [nekopticon@gmail.com](mailto:nekopticon@gmail.com). Reading this policy requires no account. [GitHub Issues](https://github.com/nekoium/Allium/issues) are **public**. Don't post private information, device details, addresses, logs, QR images or pairing codes there.

This policy covers the [0.2.4 release](https://github.com/nekoium/Allium/releases/tag/v0.2.4) and newer Android development builds. Some development builds still display the same version number. The differences below are identified by the controls and features in the app.

Allium is a temporary inbox. You don't need an Allium account. The developer doesn't run a server for your cards. **Sync can send existing and future cards automatically**, including sensitive text and original files. Use only devices, networks and folders you trust.

## What Allium uses

- **Cards.** Allium reads clipboard content when you paste. It also accepts what you type, attach or share to it from another app. To display, search, transfer and reconcile cards, it stores content, filenames, sizes, timestamps, checksums, revisions and the writing device's generated ID. Newer builds can also sync the original name of an image, not its source directory. Original files can include embedded information such as photo locations. Search runs locally.
- **Device connections.** Allium remembers your settings, generated device identity, pairing credentials and peer details so devices can reconnect. See below for what other devices and folder providers can see.
- **Notifications.** Android can show text, links, filenames or image previews. Allium provides a generic version for restricted lock screens. System settings, notification history and connected devices can affect who sees the preview. Turn off card notifications in Settings or adjust Android's notification controls. Pairing requests and background sync notices are separate.

## Sync and background activity

**LAN / Tailscale.** Even before pairing, nearby devices can learn your device name, generated ID, network addresses and port through discovery. Connected peers can read and change your inbox, including attachments, metadata and deletion records. A VPN such as Tailscale has its own policies and protects only traffic routed through it. Don't expose the service to the internet.

**In 0.2.4 and builds using the six-digit pairing code**, pairing uses a confirmation code or a QR code containing a secret. Peers exchange credentials. Access tokens are checked, but LAN HTTP is **unencrypted**. Someone on the network could read or change traffic, including credentials. Keep QR codes private. Removing a peer doesn't invalidate a copied access key.

**In newer builds with six groups to compare**, discovery and QR codes also reveal a public certificate fingerprint, which can help observers recognize a device over time. A new QR code contains connection details, not an access key. Compare all six groups on both devices and approve on both only if they match. Allium uses encrypted TLS connections and checks the peer certificate for pairing and transfers, including resumed files. Discovery is still public. An identity change requires verification and pairing again. Removing a peer revokes its individual access grant when the removal is saved. If saving fails, the peer still has access; retry removal.

**Syncthing.** Allium reads and writes a folder you choose. In six-digit pairing builds, the configuration file can include device IDs, peer names, addresses, pairing keys, preferences and folder references. People or services with access could use the keys to access your inbox. Allium does not encrypt folder content. The folder provider and any separate sync software control further transfers, security and version history.

**After the upgrade to six-group pairing**, Allium publishes only card records and attachments to the selected folder. Settings, folder choice, private keys and peer access grants stay in protected storage on the device. On Android, Allium uses an Android Keystore key to encrypt this record outside app backup storage. This does not encrypt your cards or attachments at rest. The upgrade retains local preferences but discards old grants. Upgrade both devices and pair again. Later routine upgrades keep the new identity. Losing that identity requires pairing again; the folder cannot restore trust.

Allium tries to remove recognized old configuration files after syncing content. Cleanup can fail and be retried. Old clients can put files back. Check disconnected folders, old backups, conflicts and provider history yourself. Do not rely on automatic cleanup to erase credentials from every copy.

**While the app is open**, sync can run whenever a peer or folder is configured. Remove peers on both devices and switch away from a shared folder to stop using those connections. Stopping background work does not stop foreground sync or erase previous copies.

- **0.2.4 · Background sync switch.** Pairing or choosing a folder can enable background sync automatically. Turn off the switch in Settings to limit background work.
- **Newer builds · Start and Stop.** Tap **Start** to let sync continue after leaving the app. Neither setup nor an old preference starts a session. A visible sync notification is required. Choose **Stop** in Settings or the notification, or dismiss the notification. Completion, loss of notification access, about a minute of inactivity, a 15-minute session limit or an Android timeout can also end the session. Android can end it earlier. Work already handed to a folder provider may finish. Stop doesn't delete pending items, extend their lifetime or dismiss card notifications. Reopen the app to catch up; starting another background session requires another tap.

## QR scanning

Camera access is optional. You can use **Nearby → Pair** instead. Allium uses a scanned code to identify the peer and starts the connection when you choose **Connect**. Scanning a code alone does not save a peer.

- **Newer development builds, including those with six-group pairing,** use the open-source ZXing reader on Android. It decodes frames on the device without a network decoder, Google ML Kit or a downloaded model.
- **0.2.4 and builds with the previous scanner** include Google's bundled ML Kit. Google says it processes images and barcode results locally without sending them to Google. Google describes HTTPS reporting of usage and performance metrics, including installation identifiers, device and app details, scanner configuration, input/output sizes, timing, events and errors, and possible contacts for updates. Google uses metrics for diagnostics, analytics, maintenance, improvement and abuse prevention. Pairing without the camera isn't a guarantee of no SDK traffic. See [ML Kit privacy](https://developers.google.com/ml-kit/terms) and [Google's privacy policy](https://policies.google.com/privacy).

## Copies outside Allium

**Copy** places data on the system clipboard. **Share** gives the selected app access to content, and **Download** saves a separate copy. Opening a link gives the URL to the handling app. Websites, including GitHub for this policy, can receive your IP address and browser details. These apps and services handle data under their own policies.

Android or your device manufacturer may back up or transfer eligible app data and restore it later. In 0.2.4 and other six-digit pairing builds this may include settings and credentials. Six-group pairing builds disable Android cloud backup. Device-to-device transfer can still depend on the manufacturer. Review system backup settings and delete old backups separately.

## Retention and deletion

Cards expire 24 hours after their ordering timestamp. Reordering can change that time; editing does not renew it. Delete a card to remove it earlier. Allium keeps a deletion marker without the content until expiry to tell other devices. Cleanup runs when the app can run; unreferenced attachments, staging files and incomplete transfers may remain until cleanup. Shared attachments can remain while another card uses them. Deletion isn't a secure wipe or an immediate recall from disconnected devices.

Settings and identity do not expire with cards. Clearing Allium's storage in Android settings or uninstalling removes local app data, including credentials. Check other devices, shared folders and their histories, Downloads, clipboard and notification history, backups, and any apps you shared with. Delete those copies separately or contact their operators. Third-party retention and deletion controls depend on the provider.

You can request deletion of information you sent to the developer, such as a support email. The developer cannot remotely erase your local inbox, external copies or Google's SDK records.
