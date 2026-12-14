Allium 0.2.2 lets you send multi-gigabyte files over LAN or Tailscale. If the connection drops or you restart Allium, large transfers resume from the last verified part of the file.

- **Update both devices** to resume transfers and send ordinary files without a fixed size limit. For files over 20 MiB, check the name and size, then choose **Send**. Make sure both devices have room for the file.
- Watch the byte count in your inbox while smaller items keep arriving. Allium retries interruptions automatically. If the transfer stops, check the connection or free up space as the card suggests, then choose **Retry**.
- **Cancel** on the receiving device discards the partial file. Choose **Retry** to start over. Neither action extends the card’s 24-hour lifetime.
- Allium 0.2.1 can receive up to 128 MiB, and earlier versions with file support can receive up to 20 MiB. Older devices restart interrupted transfers from the beginning. **Settings** tells you when a device needs an update to receive a larger file. Images and files synced through a shared folder still have a 20 MiB limit.

<img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.2/docs/releases/0.2.2/01-android-confirm.png" alt="Android confirmation showing the name and size of a 3 GiB video with Cancel and Send buttons" width="350"> <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.2/docs/releases/0.2.2/02-android-transfers.png" alt="Android inbox showing byte progress for the video and a Retry button for an interrupted ZIP file" width="350">

*Screens show the app UI rendered with sample content.*

## Download and update

- **Windows x64:** Quit Allium from the tray, extract [Allium-0.2.2-windows-x64.zip](https://github.com/nekoium/Allium/releases/download/v0.2.2/Allium-0.2.2-windows-x64.zip), and run `Allium/allium.exe`. The portable executable is unsigned.
- **Android 10+:** Install the signed [Allium-0.2.2-android.apk](https://github.com/nekoium/Allium/releases/download/v0.2.2/Allium-0.2.2-android.apk). It updates an existing release install in place.
- **Scoop:** Quit Allium, then run `scoop update allium`. For a first install, run `scoop bucket add nekoium https://github.com/nekoium/scoop-bucket` and `scoop install nekoium/allium`.

SHA-256 checksum files are attached to both downloads.
