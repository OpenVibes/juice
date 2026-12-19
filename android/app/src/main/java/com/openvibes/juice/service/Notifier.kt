package com.openvibes.juice.service

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.openvibes.juice.MainActivity
import com.openvibes.juice.R
import com.openvibes.juice.data.FeedEvent
import com.openvibes.juice.data.JuiceChannels
import com.openvibes.juice.data.NotifyRules

/** Creates notification channels and posts alerts for feed events. */
class Notifier(private val ctx: Context) {
    private val nm = NotificationManagerCompat.from(ctx)

    fun createChannels() {
        val manager = ctx.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(JuiceChannels.EMPTY, "Out of juice", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "When a glass runs empty"
                enableVibration(true)
            }
        )
        manager.createNotificationChannel(
            NotificationChannel(JuiceChannels.REFILLED, "Refilled", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "When an empty glass refills"
            }
        )
        manager.createNotificationChannel(
            NotificationChannel(JuiceChannels.OTHER, "Other", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "Low juice, errors, and computer status"
            }
        )
        manager.createNotificationChannel(
            NotificationChannel(JuiceChannels.LIVE, "Live watching", NotificationManager.IMPORTANCE_MIN).apply {
                description = "Ongoing notification while Live watching polls every 30 seconds"
                setShowBadge(false)
            }
        )
    }

    fun hasPermission(): Boolean =
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED

    fun post(event: FeedEvent) {
        if (!hasPermission()) return
        val channel = NotifyRules.channelFor(event.type)
        val openIntent = Intent(ctx, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            if (!event.glassId.isNullOrBlank()) {
                putExtra(MainActivity.EXTRA_OPEN_GLASS, event.glassId)
            } else {
                putExtra(MainActivity.EXTRA_OPEN_TAB, "feed")
            }
        }
        val pi = PendingIntent.getActivity(
            ctx,
            event.id.toInt(),
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val accent = when (event.type) {
            "refilled", "computer_online" -> 0xFF7FE0C4.toInt()
            "low", "error" -> 0xFFFFC24B.toInt()
            else -> 0xFFFF6F91.toInt()
        }
        val priority = if (event.type == "empty") {
            NotificationCompat.PRIORITY_HIGH
        } else {
            NotificationCompat.PRIORITY_DEFAULT
        }
        val n = NotificationCompat.Builder(ctx, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(event.title.ifBlank { "Juice" })
            .setContentText(event.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(event.body))
            .setColor(accent)
            .setPriority(priority)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .build()
        try {
            nm.notify(2000 + (event.id % 100_000L).toInt(), n)
        } catch (_: SecurityException) {
            // Permission revoked between check and notify.
        }
    }

    fun cancelAll() {
        nm.cancelAll()
    }
}
