Allium 0.3.0 encrypts transfers between Windows and Android over LAN or Tailscale. You can now check both devices before sharing your inbox, and choose when Android keeps syncing in the background.

## Update both devices, then pair again

1. Save anything you need to keep. Cards still expire after 24 hours. Quit Allium from the Windows tray before replacing the app. Install the Android update over your existing release without clearing storage.
2. Update **both** devices. A 0.2.4 device can't connect to the new encrypted protocol. Allium keeps your local preferences but drops the old pairing keys.
3. Open **Settings → LAN / Tailscale**. Choose your other device in **Nearby** or scan its new QR code. Compare all six groups on both screens. Choose **Allow** on both devices only if every group matches.

With a shared folder, update all devices that write to it. Allium now keeps pairing credentials on each device and tries to remove recognized old configuration files after syncing. Check old folders, conflicts and backups separately. Folder contents are **not** encrypted by Allium.

## Windows

**Check who is connecting.** Compare all six groups with the other device before you let it read and change your inbox. With large text, scroll within the pairing card to see the rest of the code and the buttons.

| Before · 0.2.4 | After · 0.3.0 |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.3.0/docs/releases/0.3.0/before-windows.png" width="350" alt="Windows shows a six-digit pairing code for River"> | <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.3.0/docs/releases/0.3.0/after-windows.png" width="350" alt="Windows shows six groups to compare for River"> |

**Use your inbox from the command line.** Run `allium.exe --help` to see how to send a file, find a note, or export an attachment. Images with a known filename are searchable by name.

## Android

**Pair without a camera, or scan locally.** Choose **Nearby** to pair without granting camera access. The optional scanner now reads QR codes on the device using ZXing.

| Before · 0.2.4 | After · 0.3.0 |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.3.0/docs/releases/0.3.0/before-android.png" width="300" alt="Android shows the old six-digit code for River"> | <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.3.0/docs/releases/0.3.0/after-android.png" width="300" alt="Android shows all six groups for the same incoming request"> |

**Finish a transfer after leaving the app.** Open **Settings → Background sync → Start**. The old switch no longer starts background work automatically. Stop from Settings or the ongoing notification. A session ends when caught up, after about a minute idle, or at 15 minutes at the latest. Android can stop it sooner. Reopen the app to catch up.

*These are Windows and Android debug clients showing the same sample pairing request. The Windows captures use a 380 × 548 window and the Android captures a 360 × 800 view, both at 100% text and 2× resolution. No real device or pairing secret is shown.*

## Downloads

- **Windows x64:** Extract the [portable ZIP](https://github.com/nekoium/Allium/releases/download/v0.3.0/Allium-0.3.0-windows-x64.zip) and run `Allium/allium.exe`. The executable is unsigned.
- **Android 10+:** Install the [signed APK](https://github.com/nekoium/Allium/releases/download/v0.3.0/Allium-0.3.0-android.apk).
- **Scoop:** Once the bucket is updated, exit Allium from the tray and run `scoop update allium`.

Both downloads have SHA-256 checksum files.
