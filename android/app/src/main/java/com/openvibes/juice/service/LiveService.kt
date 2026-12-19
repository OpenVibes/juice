package com.openvibes.juice.service

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.openvibes.juice.JuiceApp
import com.openvibes.juice.MainActivity
import com.openvibes.juice.R
import com.openvibes.juice.data.JuiceChannels
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Optional "Live" foreground service: polls `/api/v1/feed?since=<cursor>` every 30 s with a
 * low-importance ongoing notification ("Watching your juice").
 */
class LiveService : Service() {
    private var job: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val app = applicationContext as JuiceApp
        app.notifier.createChannels()
        if (app.store.api() == null || !app.store.livePolling) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            startForeground(
                JuiceChannels.LIVE_NOTIFICATION_ID,
                buildNotification(),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } catch (_: Exception) {
            stopSelf()
            return START_NOT_STICKY
        }
        job?.cancel()
        job = app.appScope.launch {
            while (isActive && app.store.livePolling && app.store.api() != null) {
                runCatching { app.feedSync.run() }
                delay(POLL_INTERVAL_MS)
            }
            stopSelf()
        }
        return START_STICKY
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, JuiceChannels.LIVE)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Juice")
            .setContentText("Watching your juice")
            .setContentIntent(open)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
    }

    override fun onDestroy() {
        job?.cancel()
        super.onDestroy()
    }

    companion object {
        private const val POLL_INTERVAL_MS = 30_000L

        fun sync(ctx: Context, enabled: Boolean) {
            val i = Intent(ctx, LiveService::class.java)
            if (enabled) {
                try {
                    ContextCompat.startForegroundService(ctx, i)
                } catch (_: Exception) {
                    // Android may disallow starting FGS from background; next app open retries.
                }
            } else {
                ctx.stopService(i)
            }
        }
    }
}
