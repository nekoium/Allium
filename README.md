# <img src="assets/allium.svg" width="40" height="40" align="top" alt=""> Allium

### A little space between your devices.

A link to open on your phone, an image to paste on your computer, a note you only need today. Put it in Allium and pick it up on another device.

Allium is a local-first temporary inbox for Windows and Android. Text, images and files become cards, sync through LAN / Tailscale or a Syncthing folder, and expire after 24 hours. You choose what to send; your system clipboard stays under your control.

## See it in use

Text, links and images become cards in a compact Plum & Lilac inbox. The same card list is available on Windows and Android.

| Windows | Android |
| --- | --- |
| ![Allium on Windows with text, link and image cards](docs/images/allium-windows.png) | ![Allium on Android with text, link and image cards](docs/images/allium-android.png) |

## Get started

**Windows x64 · Android 10+ · MIT licensed**

Download the Windows x64 ZIP from the [latest release](https://github.com/nekoium/Allium/releases/latest), extract it, and run `Allium/allium.exe`. Keep the DLLs and `data` folder beside the executable. The package includes the Flutter engine and Microsoft Visual C++ runtime. The executable is unsigned.

Allium stays in the notification area. Press **Ctrl+Alt+Q** to show or hide it, click its tray icon to open it, or right-click for **Exit**. Losing focus or pressing Escape hides the window. Creating a card keeps it open. Launching Allium again silently restores the existing window. Enable **Launch at startup** in Settings to start in the tray when you sign in.

For Android 10 / API 29 or later, download the APK from the [latest release](https://github.com/nekoium/Allium/releases/latest) and allow APK installation from your download app. The APK supports ARMv7, ARM64 and x86_64 and is signed with Allium's dedicated release key. Android background sync is opt-in. If you previously installed a debug-signed development APK, uninstall it first; uninstalling removes its local cards and settings.

Each platform download has a `.sha256` checksum file. Windows remains a portable, unsigned executable.

### Install with Scoop

With [Scoop](https://scoop.sh) installed:

```powershell
scoop bucket add nekoium https://github.com/nekoium/scoop-bucket
scoop install nekoium/allium
```

It adds a Start menu shortcut and an `allium` command. Quit Allium from its tray menu before updating with `scoop update allium`. Updates and uninstalling keep application-support data outside the installation folder.

### Build from source

Use Flutter 3.50.1 / Dart 3.14, and Visual Studio with **Desktop development with C++** and a Windows SDK. From this repository on Windows:

```powershell
flutter pub get
dart analyze
flutter test --no-pub
flutter build windows --release --no-pub
.\build\windows\x64\runner\Release\allium.exe
```

If plugin symlinks are unavailable, run `tools/Bootstrap.ps1 -Flutter <path-to-flutter.bat>` to prepare directory junctions, then use `--no-pub`. To create the complete Windows archive and checksum:

```powershell
.\tools\Package.ps1
```

Android builds use Android SDK 37, target API 36, minimum API 29, and Java 25 with the pinned Gradle configuration. `flutter build apk --debug --no-pub` creates a development APK. Release builds require the dedicated signing credentials described in [Android release signing](docs/ANDROID-RELEASE.md); they never fall back to the debug key. The first build downloads Gradle and missing SDK components; keep any proxy settings local.

## Keep something for later

Paste with **Paste**, select files with **Attach**, or drop files into the inbox (on Android, from apps that support cross-app drag). On Windows, **Ctrl+V** pastes into the inbox while the search field is not focused. On Android, send text, images or files to Allium through the system share menu. Images and shared-folder files are limited to 20 MiB each. Supported images remain image cards; files that cannot be previewed as images can be transferred as files.

LAN / Tailscale has no fixed Allium size limit for ordinary files between updated peers. Above 20 MiB, review the name and measured size before sending. Cancel sends nothing. Allium 0.2.1 can receive up to 128 MiB; earlier file-capable peers can receive up to 20 MiB. Larger files are skipped for those peers without blocking other cards.

Allium keeps a private copy, so allow room for the file on each device and for another copy when downloading. Android stages the file before asking for confirmation. The receiving card shows progress while other cards continue syncing. Copy, Download and Share become available after verification.

Updated peers resume from verified blocks after a disconnect or app restart. Older peers restart at zero. After repeated interruptions, use **Retry**. If storage is full, free space first. **Cancel** on the receiver discards the partial file and stops automatic attempts until **Retry**. Neither action moves the card or resets its 24-hour lifetime.

Windows image paste accepts copied image files and converts formats such as BMP to PNG when needed. Other formats depend on the platform's image decoder.

Typing in **Search** filters the cards. To save those words as a new card, press **Enter** on Windows or click **↵**. **Shift+Enter** adds a newline on Windows; Android's Enter adds a newline and ↵ creates the card. Clear empties the field and removes focus.

Long notes show a six-line preview and a **Show more** control. Click text to edit it in place, a link to open it, or an image to preview it. **Copy** copies text or, on Windows, an image or file. Paste a copied file into File Explorer before its card expires. **Download** saves file cards and Android image cards to Downloads and shows the saved location. **Share** on Android opens the system share sheet. **Delete** removes the card immediately.

Cards are newest first. Editing keeps the original expiry time. Dragging a card changes its timestamp to fit the new position, moving its expiry earlier or later. Cards normally disappear 24 hours after their timestamp.

## Connect your devices

Open Settings and choose a sync mode on each device.

For **LAN / Tailscale**, open **Nearby** on the device initiating pairing and click **Pair** beside the other device. Compare the six-digit codes on both devices, then click **Allow** on the receiver; both peers are saved automatically. The receiver can stay on its main screen or hidden in the Windows tray. Incoming requests appear above the main content; a hidden peer also receives a notification that opens the confirmation. Android can scan the other device's **Show QR** code as an alternative. HTTP prefers port **9527** and advertises an available fallback if needed; discovery uses UDP **9528**. Allow Allium through Windows Firewall on the network you intend to use. Nearby discovery uses local broadcasts, so routed Tailscale peers may need QR pairing instead.

LAN HTTP is unencrypted and should be used only on trusted networks. Tailscale provides encrypted transport between devices across networks. Pairing keys grant access to cards and images; share them only with your own peers and keep the server off the public internet.

For **Syncthing**, choose a dedicated folder on each device and configure Syncthing separately to sync those folders. Allium exchanges `cards`, `images`, `files`, and device-keyed `config.json` with that folder; the configuration contains pairing keys and peer addresses. On Android, grant access through the system folder picker. Syncthing is a separate application and is not bundled.

Offline cards remain local and sync when devices reconnect. Windows continues responding while hidden in the tray. Android remains discoverable on any foreground screen. **Background sync** in Android Settings keeps the existing process available through a quiet foreground service; it turns on after setting up a peer or shared folder unless you have explicitly chosen a value. You can turn it off at any time. Android background restrictions, Doze, process termination and foreground-service time limits still apply, so continuous delivery is not guaranteed. Notifications for newly received cards are on by default and can be disabled in Settings. They combine rapid arrivals and include a short text/link preview or an image label; Android can include an image thumbnail and uses a generic lockscreen preview. Pairing requests use separate notifications and still require code confirmation.

## Data and privacy

Allium has no hosted account or cloud service. It stores JSON records and attachment bytes in the platform application-support directory and sends them only through your configured peers or shared folder. Settings include pairing keys and peer addresses. Deleting a card leaves a small content-free tombstone until the card's original 24-hour lifetime ends, so stale offline devices cannot restore it. After 24 hours the card file or tombstone is deleted from disk and from the shared folder; expired records received from other devices are ignored. Unreferenced images and files are cleaned up after a short grace period.

The 24-hour lifetime is application cleanup, not secure erasure. Backups, filesystem recovery, shared-folder history, and offline copies can retain content. Check cards, settings, screenshots and logs for private information before sharing them in an issue.

## Documentation

- [Product and interaction design](docs/DESIGN.md)
- [Interactive UI prototype](docs/ui-preview.html)
- [Architecture and storage format](docs/ARCHITECTURE.md)
- [Implementation plan](docs/IMPLEMENTATION-PLAN.md)
- [Validation results and remaining platform checks](docs/VALIDATION.md)
- [Icon source and assets](docs/ICON-DESIGN.md)

## Feedback

[Report a problem or suggest an improvement](https://github.com/nekoium/Allium/issues).

## License

Allium is available under the [MIT License](LICENSE). The Windows package includes dependency notices in `THIRD_PARTY_NOTICES.txt` and the Microsoft runtime license in `VC_REDIST_LICENSE.txt`.
