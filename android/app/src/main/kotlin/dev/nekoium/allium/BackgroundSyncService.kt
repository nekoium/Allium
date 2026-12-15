package dev.nekoium.allium

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/** Keeps the cached UI Flutter engine's existing sync loop in a foreground process. */
class BackgroundSyncService : Service() {
    companion object {
        private const val CHANNEL = "background_sync"
        private const val NOTIFICATION = 3
        private const val GROUP_CHILD = 4
        var running = false
            private set(value) {
                if (field == value) return
                field = value
                FlutterEngineCache.getInstance().get("allium")?.let { engine ->
                    MethodChannel(engine.dartExecutor.binaryMessenger, "dev.nekoium.allium/files")
                        .invokeMethod("backgroundChanged", value)
                }
            }
    }

    override fun onCreate() {
        super.onCreate()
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
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = Notification.Builder(this, CHANNEL)
            .setContentTitle("Allium")
            .setContentText("Ready in background")
            .setSmallIcon(R.drawable.ic_notification)
            .setContentIntent(open)
            .setGroup(CHANNEL)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setDefaults(0)
        if (Build.VERSION.SDK_INT >= 36) {
            // Android 16 can regroup a notification whose group is missing a summary or child.
            // Let Android remove the child with the foreground summary when the service ends.
            val child = builder.build().clone()
            // Post both records together so Android sees the complete group.
            val summary = builder.setGroupSummary(true)
                .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                .build()
            startForeground(NOTIFICATION, summary, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            try {
                manager.notify(GROUP_CHILD, child)
            } catch (_: SecurityException) { /* Notification permission changed. */ }
        } else {
            startForeground(NOTIFICATION, builder.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        }
        running = true
    }

    // Do not resurrect a service without its in-process Dart engine after process death.
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int) = START_NOT_STICKY

    override fun onBind(intent: Intent?): IBinder? = null

    private fun finish() {
        running = false
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onTimeout(startId: Int) = finish()

    // Android 15+ limits dataSync foreground time; stop synchronously within its grace period.
    override fun onTimeout(startId: Int, fgsType: Int) = finish()

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }
}
