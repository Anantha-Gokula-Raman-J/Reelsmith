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
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * Foreground service that keeps the process alive while jobs run, so long
 * encodes continue when the user leaves the app. Shows overall progress.
 * Started by [ReelsmithEngine.run], stopped [STOP_DELAY_MS] after the last job
 * finishes unless another job starts in between.
 */
class ProcessingService : Service() {
    companion object {
        private const val CHANNEL = "processing"
        private const val ID = 4401
        /** Grace period before stopping: the queue sends the next job's `run`
         *  right after one finishes, so stopping at once would restart the
         *  service from the background (ForegroundServiceStartNotAllowed on
         *  Android 12+) and could stop it before startForeground ran. */
        private const val STOP_DELAY_MS = 3000L
        private val lock = Any()
        private val handler = Handler(Looper.getMainLooper())
        @Volatile private var running = false
        private var generation = 0
        private var lastUpdate = 0L

        fun start(context: Context) {
            synchronized(lock) {
                generation++ // cancels a pending debounced stop
                if (running) return
                running = true
            }
            // startForegroundService is API 26+; ContextCompat uses startService below that.
            try {
                androidx.core.content.ContextCompat.startForegroundService(context, Intent(context, ProcessingService::class.java))
            } catch (t: Throwable) {
                // Not allowed (e.g. started from the background): let the next job try again.
                android.util.Log.w("Reelsmith", "foreground service start failed", t)
                synchronized(lock) { running = false }
            }
        }

        fun stop(context: Context) {
            val app = context.applicationContext
            val gen = synchronized(lock) {
                if (!running) return
                generation
            }
            handler.postDelayed({
                try {
                    val stopNow = synchronized(lock) {
                        if (generation != gen || !running) false else { running = false; true }
                    }
                    if (stopNow) app.stopService(Intent(app, ProcessingService::class.java))
                } catch (t: Throwable) {
                    android.util.Log.w("Reelsmith", "foreground service stop failed", t) // rule 8
                }
            }, STOP_DELAY_MS)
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
