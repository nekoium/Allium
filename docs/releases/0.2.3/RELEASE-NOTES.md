Allium 0.2.3 makes it easier to see which file is arriving, what stopped a transfer, and where to find a saved copy.

- Check the full name and size before sending a large file. While it arrives, the inbox shows progress in a single unit. If automatic retries run out, choose **Retry**. **Cancel** keeps the card; after you discard the partial download, **Restart** begins again.
- Expand a long note with the arrow beside its time. A soft fade at the bottom shows when there is more to read.
- After saving, choose **Open folder** on Windows or **Open** on Android. Long filenames keep their extensions visible.
- In Settings, expand a device to see its address and last sync. When Windows blocks startup or Android restricts notifications or background sync, **Open settings** takes you to the system controls.

<img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.3/docs/releases/0.2.3/01-windows-transfers.png" alt="Windows inbox with a 3 GiB video arriving and a Retry action on a disconnected transfer" width="350"> <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.3/docs/releases/0.2.3/02-windows-saved.png" alt="Windows inbox with a shortened filename, a collapsed note and the Open folder action after saving" width="350">

<img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.3/docs/releases/0.2.3/03-android-confirm.png" alt="Android confirmation showing a 3 GiB video with Cancel and Send" width="300"> <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.3/docs/releases/0.2.3/04-android-discard.png" alt="Android inbox asking whether to discard progress or keep the transfer" width="300">

*Captured in the Windows and Android clients with sample content and simulated transfer states.*

## Download and update

- **Windows x64:** Quit Allium from the tray, extract [Allium-0.2.3-windows-x64.zip](https://github.com/nekoium/Allium/releases/download/v0.2.3/Allium-0.2.3-windows-x64.zip), and run `Allium/allium.exe`. The portable executable is unsigned.
- **Android 10+:** Install the signed [Allium-0.2.3-android.apk](https://github.com/nekoium/Allium/releases/download/v0.2.3/Allium-0.2.3-android.apk). It updates an existing release install in place.
- **Scoop:** Quit Allium, then run `scoop update allium`. For a first install, run `scoop bucket add nekoium https://github.com/nekoium/scoop-bucket` and `scoop install nekoium/allium`.

SHA-256 checksum files are attached to both downloads.
