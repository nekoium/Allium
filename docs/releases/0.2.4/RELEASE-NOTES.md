Allium 0.2.4 lets you send images larger than 20 MiB over LAN or Tailscale. You can also see when a copy is ready to paste.

## Windows

**Check a large image before sending.** Drop a photo into Allium, paste it or choose **Attach**. Instead of rejecting it at 20 MiB, Allium shows the name and size. Choose **Send** to continue or **Cancel** to leave it out of your inbox.

| Before v0.2.3 | After v0.2.4 |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.4/docs/releases/0.2.4/before-windows-image.png" width="350" alt="Windows rejects the trail map because it exceeds 20 MiB"> | <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.4/docs/releases/0.2.4/after-windows-image.png" width="350" alt="Windows asks whether to send Trail map.bmp and shows its size"> |

**Know when to paste.** The Copy button shows a spinner while it works and a brief check mark when it succeeds. If you paste an image into another app right away, Windows can wait for the new image instead of pasting the previous clipboard contents.

| Before v0.2.3 | After v0.2.4 |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.4/docs/releases/0.2.4/before-windows-copy.png" width="350" alt="Windows Copy icon stays unchanged after copying a meeting note"> | <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.4/docs/releases/0.2.4/after-windows-copy.png" width="350" alt="A check mark confirms the meeting note was copied on Windows"> |

**Bring the inbox back with one shortcut.** Switch to another app and the floating window hides, even if you just opened it. Press **Ctrl+Alt+Q** to bring it back. If the inbox already has focus, the same shortcut hides it.

## Android

**Send a large image without resizing it first.** Share the image to Allium or choose **Attach**. Check the size before you decide whether to send it.

| Before v0.2.3 | After v0.2.4 |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.4/docs/releases/0.2.4/before-android-image.png" width="300" alt="Android rejects the trail map because it exceeds 20 MiB"> | <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.4/docs/releases/0.2.4/after-android-image.png" width="300" alt="Android offers Cancel and Send for the same trail map"> |

**Check that you copied the right note.** A check mark briefly replaces the Copy icon on the text card you just copied.

| Before v0.2.3 | After v0.2.4 |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.4/docs/releases/0.2.4/before-android-copy.png" width="300" alt="Android shows the unchanged Copy icon after copying the meeting note"> | <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.2.4/docs/releases/0.2.4/after-android-copy.png" width="300" alt="Android shows a check mark on the copied note"> |

## Large image transfers

Allium streams the original image file using the resumable file transfer protocol. After verification, you get a preview if the receiving device can decode the image within its memory budget. Otherwise you can save the file. Copying a preview is not the same as downloading the original.

Use 0.2.4 on both devices for previews. Earlier file-capable versions receive a file within their existing size limits. Shared folders still have a **20 MiB per item** limit, and both devices need space for a local copy.

*Captured in the Windows and Android clients with sample content. The Copy comparisons simulate a successful clipboard write; the image comparisons use the same generated bitmap.*

## Download and update

- **Windows x64:** Quit Allium from the tray, extract [Allium-0.2.4-windows-x64.zip](https://github.com/nekoium/Allium/releases/download/v0.2.4/Allium-0.2.4-windows-x64.zip), and run `Allium/allium.exe`. The portable executable is unsigned.
- **Android 10+:** Install the signed [Allium-0.2.4-android.apk](https://github.com/nekoium/Allium/releases/download/v0.2.4/Allium-0.2.4-android.apk). It updates an existing release install in place.
- **Scoop:** Quit Allium, then run `scoop update allium`. For a first install, run `scoop bucket add nekoium https://github.com/nekoium/scoop-bucket` and `scoop install nekoium/allium`.

SHA-256 checksum files are attached to both downloads.
