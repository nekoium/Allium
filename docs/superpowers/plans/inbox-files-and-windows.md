# Inbox files and Windows integration

- Keep the existing card/footer/settings layout. Add Android Share, file Copy/Download, a six-line text preview, and saved-location feedback through the existing snackbar.
- Store files by verified SHA-256 apart from their display names. Reuse the existing 20 MiB per-item limit; stream file data into atomic temporary files. Extend LAN v1 with opt-in file support so older LAN peers still exchange text/images. Sync file blobs through the selected folder without loading them into the Android channel.
- Use Android's chooser and URI grants, Windows Explorer clipboard formats and native file drop, and Myosotis-style Windows hotkey and per-user Run registration.
- Verify storage/expiry, bidirectional and legacy-compatible LAN, folder transfer, native bridge dispatch, card interactions and Settings with automated tests. Build both platforms without installing them.
