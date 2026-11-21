package com.reelsmith.reelsmith

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * Foreground service that keeps the process alive while jobs run, so long
 * encodes continue when the user leaves the app. Shows overall progress.
 * Started by [ReelsmithEngine.run], stopped when the last job finishes.
 */
class ProcessingService : Service() {
    companion object {
        private const val CHANNEL = "processing"
        private const val ID = 4401
        @Volatile private var running = false
        private var lastUpdate = 0L

        fun start(context: Context) {
            if (running) return
            running = true
            // startForegroundService is API 26+; ContextCompat uses startService below that.
            runCatching { androidx.core.content.ContextCompat.startForegroundService(context, Intent(context, ProcessingService::class.java)) }
        }

        fun stop(context: Context) {
            if (!running) return
            running = false
            context.stopService(Intent(context, ProcessingService::class.java))
        }

        fun update(context: Context, fractions: List<Double>, title: String) {
            if (!running) return
            val now = System.currentTimeMillis()
            if (now - lastUpdate < 700) return
            lastUpdate = now
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            val pct = if (fractions.isEmpty()) 0 else (fractions.average() * 100).toInt()
            runCatching { nm.notify(ID, build(context, fractions.size, pct, title)) }
        }

        private fun build(context: Context, count: Int, pct: Int, title: String): Notification {
            val nm = context.getSystemService(NotificationManager::class.java)
            // Notification channels exist from API 26; NotificationCompat ignores the id below that.
            if (Build.VERSION.SDK_INT >= 26 && nm?.getNotificationChannel(CHANNEL) == null) {
                nm?.createNotificationChannel(NotificationChannel(CHANNEL, "Processing", NotificationManager.IMPORTANCE_LOW))
            }
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            return NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(if (count <= 1) "Processing $title" else "Processing $count jobs")
                .setContentText("$pct%")
                .setProgress(100, pct, pct == 0)
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .setContentIntent(open)
                .build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val type = if (Build.VERSION.SDK_INT >= 35) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING else ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        runCatching { ServiceCompat.startForeground(this, ID, build(this, 1, 0, "video"), type) }
        if (!running) stopSelf()
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15+ caps mediaProcessing/dataSync time; stop cleanly.
        stopSelf()
    }
}
