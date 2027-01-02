package dev.nekoium.allium

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/** One user-requested sync pass in the cached Flutter engine. Main thread only. */
class BackgroundSyncService : Service() {
    companion object {
        private const val CHANNEL = "background_sync"
        private const val NOTIFICATION = 3
        private const val GROUP_CHILD = 4
        private const val IDLE_MS = 60_000L
        private const val LIMIT_MS = 15 * 60_000L
        private var current: BackgroundSyncService? = null
        private var pending: MethodChannel.Result? = null
        val running get() = current != null
        val sending get() = current?.sendOnly == true

        fun visible(context: Context): Boolean {
            val manager = context.getSystemService(NotificationManager::class.java)
            return manager.areNotificationsEnabled() &&
                manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
        }

        fun start(context: Context, result: MethodChannel.Result, send: Boolean = false) {
            if (pending != null || !visible(context) ||
                context.getSystemService(ActivityManager::class.java).isBackgroundRestricted) {
                result.success(false)
                return
            }
            // An explicit Send narrows an existing manual pass. Do not race
            // a second service start or inherit the manual 15-minute deadline.
            current?.let { service ->
                if (!send || service.sendOnly) {
                    result.success(false)
                    return
                }
                service.sendOnly = true
                try {
                    service.promote()
                    activity()
                    service.changed(true)
                    result.success(true)
                } catch (_: RuntimeException) {
                    service.sendOnly = false
                    result.success(false)
                }
                return
            }
            pending = result
            try {
                context.startForegroundService(
                    Intent(context, BackgroundSyncService::class.java).putExtra("send", send)
                )
            } catch (_: IllegalStateException) {
                resolve(false)
            } catch (_: SecurityException) {
                resolve(false)
            }
        }

        private fun resolve(started: Boolean) {
            val result = pending
            pending = null
            result?.success(started)
        }

        fun stop() {
            resolve(false)
            current?.finish()
        }

        fun activity() {
            current?.lastWork = SystemClock.elapsedRealtime()
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val started = SystemClock.elapsedRealtime()
    private var lastWork = started
    private var sendOnly = false

    private fun checkLimits() {
        val now = SystemClock.elapsedRealtime()
        if (!visible(this) || (!sendOnly && now - started >= LIMIT_MS) || now - lastWork >= IDLE_MS) {
            finish()
        } else {
            handler.postDelayed(::checkLimits, 1000)
        }
    }

    private fun promote() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Background sync", NotificationManager.IMPORTANCE_LOW).apply {
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            }
        )
        val open = PendingIntent.getActivity(
            this, NOTIFICATION,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }, PendingIntent.FLAG_IMMUTABLE
        )
        val stop = PendingIntent.getService(
            this, started.toInt(),
            Intent(this, BackgroundSyncService::class.java).setAction("stop").putExtra("session", started),
            PendingIntent.FLAG_IMMUTABLE
        )
        val builder = Notification.Builder(this, CHANNEL)
            .setContentTitle("Allium")
            .setContentText(if (sendOnly) "Sending files" else "Syncing in background · Up to 15 minutes")
            .setSmallIcon(R.drawable.ic_notification)
            .setContentIntent(open)
            .setDeleteIntent(stop)
            .addAction(Notification.Action.Builder(null, "Stop", stop).build())
            .setGroup(CHANNEL)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setDefaults(0)
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        // Android 16 regroups lone notifications with unrelated card arrivals.
        val child = if (Build.VERSION.SDK_INT >= 36) builder.build().clone() else null
        if (child != null) builder.setGroupSummary(true)
        startForeground(NOTIFICATION, builder.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        if (child != null) manager.notify(GROUP_CHILD, child)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "stop") {
            if (started == intent.getLongExtra("session", -1) || current == null) finish()
        } else if (current == null) {
            if (intent != null && pending != null && visible(this)) {
                try {
                    sendOnly = intent.getBooleanExtra("send", false)
                    promote()
                    FolderPass.invalidate()
                    current = this
                    changed(true)
                    checkLimits()
                } catch (_: IllegalStateException) {
                    // Android can reject promotion when the dataSync budget is exhausted.
                } catch (_: SecurityException) {
                    // Permission changed between the tap and promotion.
                }
            }
            resolve(running)
            if (!running) finish()
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun changed(value: Boolean) {
        FlutterEngineCache.getInstance().get("allium")?.let { engine ->
            MethodChannel(engine.dartExecutor.binaryMessenger, "dev.nekoium.allium/files")
                .invokeMethod("backgroundChanged", value)
        }
    }

    private fun release() {
        handler.removeCallbacksAndMessages(null)
        if (current === this) {
            // Cancel provider work before notifying Flutter or removing foreground status.
            FolderPass.invalidate()
            current = null
            changed(false)
        }
        getSystemService(NotificationManager::class.java).cancel(GROUP_CHILD)
    }

    private fun finish() {
        release()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onTimeout(startId: Int) = finish()
    override fun onTimeout(startId: Int, fgsType: Int) = finish()

    override fun onDestroy() {
        release()
        super.onDestroy()
    }
}
