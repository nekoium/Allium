# Allium

Allium is a **24-hour inbox for Windows and Android**. Drop a PDF on your PC and open it on your phone. Share a link from your phone and pick it up on your PC. No account or hosted server required.

[Download for Windows or Android](https://github.com/nekoium/Allium/releases/latest)

<p align="center">
  <a href="docs/releases/0.2.0/01-windows-inbox.png"><img src="docs/releases/0.2.0/01-windows-inbox.png" width="330" alt="Windows inbox with Riverwalk-route.pdf and a six-line preview of field notes"></a>
  <a href="docs/releases/0.2.0/04-android-expanded-and-saved.png"><img src="docs/releases/0.2.0/04-android-expanded-and-saved.png" width="304" alt="Android with the field notes expanded and a download confirmation"></a><br>
  <sub>Saturday’s walk: the route and notes on Windows, then the saved PDF on Android. Sample cards.</sub>
</p>

## Send and find cards

**On Windows**, press **Ctrl+Alt+Q** to show or hide the inbox, or click its tray icon. Drop files into the window, choose **Attach**, or use **Paste**. **Ctrl+V** adds a card when Search is unfocused. Allium reads the clipboard only when you paste. Enable **Launch at startup** to start in the tray.

**On Android**, choose **Allium** in the system share sheet or drag a file in from another app that supports cross-app drag. Tap **Share** on a file card to pass it on, or **Download** to keep a separate copy.

<p align="center">
  <a href="assets/readme/chooser.png"><img src="assets/readme/chooser.png" width="320" alt="Allium listed in the Android Share chooser"></a>
  <a href="assets/readme/received.png"><img src="assets/readme/received.png" width="320" alt="The shared Riverwalk link in Allium"></a><br>
  <sub>Choose Allium to add a link to the inbox.</sub>
</p>

### Find a card or change when it expires

**Search** filters card text, URLs and filenames as you type. Here, `riverwalk` finds the meeting point and the link. Tap **Share** on the note to send directions to another app.

<p align="center">
  <a href="assets/readme/search.png"><img src="assets/readme/search.png" width="320" alt="Search results for riverwalk: a note and a URL"></a>
  <a href="assets/readme/sheet.png"><img src="assets/readme/sheet.png" width="320" alt="Outgoing Android share sheet with the meeting point from Allium"></a>
</p>

Each card expires **24 hours after its timestamp**. Drag a card up to give it a newer timestamp or down to bring expiry forward. Editing a note leaves its timestamp alone.

<p align="center">
  <a href="assets/readme/before.png"><img src="assets/readme/before.png" width="320" alt="The 23:44 Riverwalk link below the meeting point"></a>
  <a href="assets/readme/after.png"><img src="assets/readme/after.png" width="320" alt="The link above the meeting point with its new 23:46 timestamp"></a><br>
  <sub>Moving the link to the top shifts its expiry from 23:44 to 23:46 the next day.</sub>
</p>

## Windows command line

Double-click still opens the inbox. In PowerShell, try `allium.exe --help | Out-String`, `allium.exe status --json | Out-String` or `allium.exe send --file "trip notes.pdf" --image photo.png --json | Out-String`. Use `& 'path\to\allium.exe'` for a portable copy. Pipeline output waits for the GUI executable; read `$LASTEXITCODE`. A cold command starts the app hidden in the tray; success means local storage, not remote delivery.

`allium.exe search photo --type image --json | Out-String` finds images by their original basename. `send`, `list`, `search` and `get` include `name` when known. This metadata syncs with updated peers, not the source directory. Older peers may drop it. Legacy cards and anonymous clipboard images need no name. Normalization can change the image format, so the original extension is not an export instruction.

The standalone [SKILL.md](SKILL.md) ships next to `allium.exe` and documents filters, consent, export, deletion and JSON errors. Use the trusted Scoop shim or the per-user `ExecutablePath` in `HKCU\Software\nekoium\Allium`, refreshed on launch. After moving a portable folder, launch it once. No PATH changes, server setup or MCP required.

## Send large files without holding up your inbox

Over **LAN or Tailscale**, devices running **compatible encrypted-sync builds** can send ordinary files of multiple GiB with **no fixed Allium file-size limit**. Both devices need enough free storage for a local copy. A saved download needs room for another copy. Above **20 MiB**, check the file name and measured size before choosing **Send**.

<p align="center">
  <a href="docs/releases/0.2.2/01-android-confirm.png"><img src="docs/releases/0.2.2/01-android-confirm.png" width="268" alt="Android Send large file? dialog showing a 3 GiB video and Cancel and Send buttons"></a>
  <a href="docs/releases/0.2.2/02-android-transfers.png"><img src="docs/releases/0.2.2/02-android-transfers.png" width="268" alt="Android inbox showing byte progress on a 3 GiB transfer, a Retry button on an interrupted file, and a text card below"></a><br>
  <sub>Allium 0.2.2 on Android with sample content</sub>
</p>

- **Resume from verified blocks.** After a disconnect or restart, updated peers reuse the verified part. Allium retries temporary interruptions automatically a limited number of times. If it stops, check the connection or free up space, then select **Retry**. **Cancel** on the receiver discards the partial file.
- **Keep receiving other cards.** Small cards can arrive while a large file is downloading. The file card shows byte progress and offers Copy, Download, or Share where supported once the whole file is verified.
- **Send large images the same way.** Paste, drop, share or pick an image above 20 MiB to confirm its size before sending. Allium streams the original as a resumable file and shows an image preview after verification when the local decoder and memory budget allow it.
- **Know the limits.** Images and files sent via a shared folder remain limited to **20 MiB per item**. Plaintext-only builds, including 0.2.4, cannot connect to encrypted LAN sync. Update both devices before pairing.

## Get started

**Windows x64** · **Android 10+**

- **Scoop on Windows.** Run the commands below. To update, exit Allium from the tray and run `scoop update allium`.
- **Portable ZIP on Windows.** Extract the Windows x64 ZIP and run `Allium/allium.exe`. Keep its DLLs and `data` folder alongside it. The executable is unsigned. [Download ZIP](https://github.com/nekoium/Allium/releases/latest)
- **Signed APK on Android.** Install the APK and allow your download app to install it if prompted. Replacing a debug-signed install requires uninstalling it first, which removes its local cards and settings. [Download APK](https://github.com/nekoium/Allium/releases/latest)

```powershell
scoop bucket add nekoium `
  https://github.com/nekoium/scoop-bucket
scoop install nekoium/allium
```

ZIP and APK downloads have SHA-256 checksum files. [Release downloads and notes](https://github.com/nekoium/Allium/releases/latest)

### Pair once, then send a card

1. On Windows, press **Ctrl+Alt+Q** or click the tray icon to open the inbox. In **Settings** on both devices, choose **LAN / Tailscale**.
2. In **Nearby**, select **Pair** next to your device. Compare all six groups on both screens, then choose **Allow** on both devices. Upgrading from plaintext pairing requires one new pairing after both apps are updated; subsequent updates keep your identity. Nearby uses local broadcasts. If discovery cannot find your device, use **Show QR** on that device and scan it with Allium on Android. QR pairing still needs a reachable network path.
3. Drop a file into the Windows inbox. Open Allium on Android and tap **Download** on its card.

Windows can keep syncing in the tray. On Android, tap **Send** on the large-file confirmation and you can leave Allium. No extra Start tap is needed. A silent notification lets you stop the send. If Android blocks or interrupts it, reopen both apps on the same network before the card expires. Keep the card and choose **Retry** on the receiver only if offered; **Cancel** discards its progress.

**Settings → Background sync → Start** runs a separate manual pass. Pairing, setup and previous preferences never start one. [Background sessions and Android limits](docs/ANDROID-SESSIONS.md)

<p align="center">
  <a href="docs/android-sessions/arrival.png"><img src="docs/android-sessions/arrival.png" width="320" alt="Android shows a file arrival separately from the silent sync notification"></a>
  <a href="docs/android-sessions/shade.png"><img src="docs/android-sessions/shade.png" width="320" alt="Expanded background sync notification with Stop"></a><br>
  <sub>New-card notifications are optional. Background sync needs its own visible notification.</sub>
</p>

<p align="center">
  <a href="docs/android-sessions/after.png"><img src="docs/android-sessions/after.png" width="325" alt="Android Settings with Background sync Start, LAN / Tailscale, Nearby and QR controls"></a>
  <a href="assets/readme/folder.png"><img src="assets/readme/folder.png" width="325" alt="Syncthing selected with a folder picker awaiting a selection"></a>
</p>

**Prefer folder sync?** Choose a dedicated folder on each device and sync the folders with a separately installed Syncthing. On Android, grant access with the system folder picker. Cards created offline stay available locally and can sync when the configured peer or folder is available again, while the card is still live.

## What stays on your devices

- **Expiry.** Retrying or cancelling a transfer does not extend the 24 hours. Expiry cleans up Allium’s copy. Downloads, backups, and shared-folder history can retain content.
- **Local storage.** Cards and attachments are not encrypted at rest by Allium. Folder sync shares content only. Windows DPAPI and Android Keystore protect local identity and pairing credentials. Clean up old folder copies and backups separately.
- **Network boundary.** Pairing and sync use pinned TLS, including streamed files. Nearby discloses device names, public IDs, certificate fingerprints and addresses. Never approve an unexpected request. Keep the listener off the public internet. [Trust, upgrades and recovery](docs/security/README.md)

## Documentation

- [Product and interaction design](docs/DESIGN.md) · [Interactive UI prototype](docs/ui-preview.html) · [Windows composer](docs/WINDOWS-COMPOSER.md)
- [iOS and macOS source builds and validation](docs/APPLE.md)
- [Architecture and storage](docs/ARCHITECTURE.md) · [Implementation plan](docs/IMPLEMENTATION-PLAN.md) · [Validation results](docs/VALIDATION.md) · [Icon design](docs/ICON-DESIGN.md)

<details>
<summary>Build from source and package</summary>

Use Flutter 3.50.1 and Dart 3.14. On Windows, install Visual Studio with **Desktop development with C++** and a Windows SDK.

```powershell
flutter pub get
dart analyze
flutter test --no-pub
flutter build windows --release --no-pub
.\build\windows\x64\runner\Release\allium.exe
```

If plugin symlinks are unavailable, use `tools/Bootstrap.ps1 -Flutter <path-to-flutter.bat>`. Run `tools/Package.ps1` for the Windows archive and checksum. [Packaging tools](tools/README.md)

Android builds use Java 25 and Android compile SDK 37, with target API 36 and minimum API 29. Run `flutter build apk --debug --no-pub` after `flutter pub get` for a development APK. Release builds require dedicated signing credentials. [Android release signing](docs/ANDROID-RELEASE.md)

</details>

[Report a problem or suggest an improvement](https://github.com/nekoium/Allium/issues) · [MIT License](LICENSE)

The Windows package includes dependency notices and the Microsoft runtime license.
