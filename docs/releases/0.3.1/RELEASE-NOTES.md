# Allium 0.3.1 — Android background transfer fix

When you confirm **Send** for a large file on Android, you can switch apps or lock the phone without also tapping Start. A silent **Sending files** notification lets you stop the background transfer. Only files you confirmed are included in this pass. Allium waits for the receiving device to verify the file, not just accept its description.

Windows keeps the last written byte count visible when a transfer pauses. Reconnecting can reuse complete, verified blocks. Neither a pause nor an upgrade extends the card’s 24-hour lifetime.

## Upgrade both devices

- **Android 10+:** [Download the APK](https://github.com/nekoium/Allium/releases/download/v0.3.1/Allium-0.3.1-android.apk). Install it as an update over the previous release. If Android reports an incompatible signature, stop. Do not uninstall or clear storage to force an update.
- **Windows x64:** [Download the portable ZIP](https://github.com/nekoium/Allium/releases/download/v0.3.1/Allium-0.3.1-windows-x64.zip). Once any active transfers have finished or paused, exit Allium from its tray menu, extract into a new folder and run `Allium/allium.exe` under the same Windows account. Keep the existing app data. The executable is unsigned.

If you are stuck on an older version, keep both apps open on the same network. Leave the original file and both cards in place. Select **Retry** on the receiver if offered. Do not select **Cancel**, delete the card or send a duplicate to resume. If Android cannot show a notification or restricts background work, leave Allium open until the file is ready on the computer. Older versions may not show a sending notification or report progress to the sender.

## Android

You can now see and stop a confirmed send from the notification shade after leaving the app.

If you previously denied notification permission, keep Allium open in the foreground until this transfer finishes. You don’t need to cancel or resend the file.

To restore background sending for future transfers, go to **Android Settings → Apps → Allium → Notifications**. Allow notifications again and make sure the **Background sync** channel is on. Allium’s in-app **Notifications** switch only controls alerts for incoming cards.

| Before · 0.3.0 | After · 0.3.1 |
| --- | --- |
| <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.3.1/docs/releases/0.3.1/before-android.png" width="300" alt="After Home, the old app has stopped sending and has no transfer notification"> | <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.3.1/docs/releases/0.3.1/after-android.png" width="300" alt="After Home, Sending files is visible with a Stop action"> |

*Android 16 emulator, same 360 × 720 logical display, 720 × 1440 PNG and default text scale. Both debug clients show the notification shade after Home during a synthetic 40 MiB send, without a manual Start.*

## Windows

If the connection drops, you can see how much was written instead of just a retry message.

| Before · 0.3.0 | After · 0.3.1 |
| --- | --- |
| <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.3.1/docs/releases/0.3.1/before-windows.png" width="350" alt="Windows shows Retrying after the connection drops"> | <img src="https://raw.githubusercontent.com/nekoium/Allium/v0.3.1/docs/releases/0.3.1/after-windows.png" width="350" alt="Windows shows Paused, 20 of 40 MiB written"> |

*The same synthetic TLS interruption at 20 MiB. These [Windows debug clients](https://github.com/nekoium/Allium/actions/runs/53282621704) rendered the hidden window’s content directly at 2× (380 × 548 logical, 760 × 1096 PNG, 100% text). These are not desktop captures or upscaled images.*
