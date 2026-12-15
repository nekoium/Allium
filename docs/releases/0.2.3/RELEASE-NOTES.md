Allium 0.2.3 makes large transfers easier to follow and saved files easier to find.

## Windows

**Track a transfer.** Read `1.88 / 3 GiB` instead of counting bytes. If the connection drops and automatic retries run out, choose **Retry** on the affected file.

| Before v0.2.2 | After v0.2.3 |
| :---: | :---: |
| <img src="before-windows-transfers.png" width="350" alt="Windows transfer progress in bytes and an interrupted ZIP download"> | <img src="01-windows-transfers.png" width="350" alt="Windows progress in GiB and a Connection lost message beside the failed download"> |

**Find a saved file.** Long filenames keep their extensions visible. Choose **Open folder** after saving to go straight to the download.

| Before v0.2.2 | After v0.2.3 |
| :---: | :---: |
| <img src="before-windows-saved.png" width="350" alt="Windows inbox after saving the Riverwalk route document in v0.2.2"> | <img src="02-windows-saved.png" width="350" alt="Windows inbox showing the .pdf extension and Open folder after saving"> |

## Android

**Check before sending.** The confirmation shows the filename and a single size, so you can see at a glance that the video is 3 GiB.

| Before v0.2.2 | After v0.2.3 |
| :---: | :---: |
| <img src="before-android-confirm.png" width="300" alt="Android send confirmation with the video size in MiB and bytes"> | <img src="03-android-confirm.png" width="300" alt="Android send confirmation for Mountain trail.mp4 showing 3 GiB"> |

**Spot a stalled download.** A short message tells you which transfer lost its connection. For a download still in progress, tap **Cancel** to choose between **Keep transfer** and **Discard**. Discarding keeps the card so you can **Restart** later.

| Before v0.2.2 | After v0.2.3 |
| :---: | :---: |
| <img src="before-android-transfers.png" width="300" alt="Android transfer showing byte counts and an interrupted ZIP download"> | <img src="05-android-transfers.png" width="300" alt="Android transfer showing progress in GiB and Connection lost under the ZIP filename"> |

After saving on Android, tap **Open** to view the file. On both platforms, a fade marks longer notes; use the arrow beside the time to expand them. Expand a device in Settings to see its address and last sync. If Windows blocks startup or Android restricts notifications or background sync, **Open settings** takes you to the system controls.

*Captured in the Windows and Android clients with sample content and simulated transfer states.*

## Download and update

- **Windows x64:** Quit Allium from the tray, extract [Allium-0.2.3-windows-x64.zip](https://github.com/nekoium/Allium/releases/download/v0.2.3/Allium-0.2.3-windows-x64.zip), and run `Allium/allium.exe`. The portable executable is unsigned.
- **Android 10+:** Install the signed [Allium-0.2.3-android.apk](https://github.com/nekoium/Allium/releases/download/v0.2.3/Allium-0.2.3-android.apk). It updates an existing release install in place.
- **Scoop:** Quit Allium, then run `scoop update allium`. For a first install, run `scoop bucket add nekoium https://github.com/nekoium/scoop-bucket` and `scoop install nekoium/allium`.

SHA-256 checksum files are attached to both downloads.
