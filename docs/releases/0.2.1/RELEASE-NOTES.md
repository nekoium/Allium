Allium 0.2.1 lets you send files up to 128 MiB over LAN while smaller items keep arriving.

- Update both devices to send larger files. For files over 20 MiB, Allium shows the file name and size and asks you to confirm before sending. Images and files synced through a shared folder still have a 20 MiB limit.
- Watch the transfer progress in your inbox. You can open a new message or a smaller file while a large file is still arriving. If the connection drops, the transfer starts over when you reconnect. If you cancel it, choose **Retry** to start again.
- On Android, you can dismiss new arrivals without expanding the minimized background sync notification.
- On Windows, click outside the tray menu to close it. The menu shows **Ctrl+Alt+Q** when the shortcut is active.

## Download and update

- **Windows x64:** Quit Allium from the tray, extract [Allium-0.2.1-windows-x64.zip](https://github.com/nekoium/Allium/releases/download/v0.2.1/Allium-0.2.1-windows-x64.zip), and run `Allium/allium.exe`. The portable executable is unsigned.
- **Android 10+:** Install the signed [Allium-0.2.1-android.apk](https://github.com/nekoium/Allium/releases/download/v0.2.1/Allium-0.2.1-android.apk). It updates an existing release install in place.
- **Scoop:** Quit Allium, then run `scoop update allium`. For a first install, run `scoop bucket add nekoium https://github.com/nekoium/scoop-bucket` and `scoop install nekoium/allium`.

SHA-256 checksum files are attached to both downloads.
