# Allium 0.3.1 — Android background transfer fix

When you confirm **Send** for a large file on Android, you can switch apps or lock the phone without also tapping Start. A silent **Sending files** notification lets you stop the background transfer. Only files you confirmed are included in this pass. Allium waits for the receiving device to verify the file, not just accept its description.

Windows keeps the last written byte count visible when a transfer pauses. Reconnecting can reuse complete, verified blocks. Neither a pause nor an upgrade extends the card’s 24-hour lifetime.

## Upgrade both devices

- **Android 10+:** [Download the APK](https://github.com/nekoium/Allium/releases/download/v0.3.1/Allium-0.3.1-android.apk). Install it as an update over the previous release. If Android reports an incompatible signature, stop. Do not uninstall or clear storage to force an update.
- **Windows x64:** [Download the portable ZIP](https://github.com/nekoium/Allium/releases/download/v0.3.1/Allium-0.3.1-windows-x64.zip). Once any active transfers have finished or paused, exit Allium from its tray menu, extract into a new folder and run `Allium/allium.exe` under the same Windows account. Keep the existing app data. The executable is unsigned.

If you are stuck on an older version, keep both apps open on the same network. Leave the original file and both cards in place. Select **Retry** on the receiver if offered. Do not select **Cancel**, delete the card or send a duplicate to resume. If Android cannot show a notification or restricts background work, leave Allium open until the file is ready on the computer. Older versions may not show a sending notification or report progress to the sender.

## Android

You can now see and stop a confirmed send from the notification shade after leaving the app.

## Windows

If the connection drops, you can see how much was written instead of just a retry message.
