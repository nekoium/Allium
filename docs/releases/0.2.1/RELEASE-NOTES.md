# Allium 0.2.1

- **Windows and Android:** Send general files up to 128 MiB over LAN or Tailscale. Above 20 MiB, Allium asks you to confirm the filename and measured size before sending. Cancelling creates no card.
- **Receiving files:** Watch progress in the inbox while newer notes and small files arrive. Allium checks the size and SHA-256 before enabling file actions. An interrupted download starts over automatically; choose **Cancel** to stop it on this device until you choose **Retry**. Completion does not change the card order or expiry. (#11)
- **Windows:** The tray menu closes when you click away and shows Ctrl+Alt+Q only when the shortcut is active. (#15)
- **Android:** The quiet background sync notification stays separate from incoming card notifications. (#16)

Update both devices for files above 20 MiB. Images and Syncthing folder attachments retain the 20 MiB limit. Older peers can still exchange supported items. Android build 5 updates release-signed installs in place.

Release maintenance: the packaging workflow now uses Node.js 24 actions, and the Scoop manifest was updated for the published 0.2.0 archive.
