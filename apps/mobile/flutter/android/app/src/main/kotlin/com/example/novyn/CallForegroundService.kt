package com.example.novyn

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
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/**
 * Keeps the app process and call media alive while an active WebRTC call is
 * running outside the activity. This service does not own or recreate media;
 * the Flutter/WebRTC engine remains the call owner.
 */
class CallForegroundService : Service() {
    companion object {
        const val ACTION_START = "com.example.novyn.action.START_CALL_SERVICE"
        const val ACTION_STOP = "com.example.novyn.action.STOP_CALL_SERVICE"
        const val EXTRA_PEER_NAME = "peerName"
        const val EXTRA_IS_VIDEO = "isVideo"

        private const val CHANNEL_ID = "novyn_active_calls"
        private const val NOTIFICATION_ID = 7401
        private const val WAKE_LOCK_TAG = "Novyn:ActiveCall"
    }

    private var callWakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val startIntent = intent ?: return START_NOT_STICKY
        when (startIntent.action) {
            ACTION_STOP -> {
                releaseWakeLock()
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START -> Unit
            else -> {
                stopSelf()
                return START_NOT_STICKY
            }
        }

        val peerName = startIntent.getStringExtra(EXTRA_PEER_NAME)
            ?.trim()
            ?.take(60)
            ?.takeIf { it.isNotEmpty() }
            ?: "Active call"
        val isVideo = startIntent.getBooleanExtra(EXTRA_IS_VIDEO, false)

        try {
            val notification = buildCallNotification(peerName, isVideo)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val foregroundTypes = when {
                    Build.VERSION.SDK_INT >= 34 -> {
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                            (if (isVideo) ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0)
                    }
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && isVideo ->
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                    else -> 0
                }
                startForeground(NOTIFICATION_ID, notification, foregroundTypes)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            acquireWakeLock()
        } catch (error: Exception) {
            android.util.Log.e("NovynCallService", "Could not start call foreground service", error)
            stopSelf()
            return START_NOT_STICKY
        }

        // A killed process cannot restore the existing peer connection. Avoid
        // restarting a stale foreground-call notification without a live call.
        return START_NOT_STICKY
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Ongoing calls",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps active Novyn voice and video calls connected."
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildCallNotification(peerName: String, isVideo: Boolean): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or (
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_IMMUTABLE
            } else {
                0
            }
        )
        val openApp = PendingIntent.getActivity(
            this,
            NOTIFICATION_ID,
            openAppIntent,
            pendingFlags
        )
        val callKind = if (isVideo) "Video call" else "Voice call"
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.novyn_heart_icon)
            .setContentTitle("$callKind with $peerName")
            .setContentText("Call is active · Tap to return to Novyn")
            .setContentIntent(openApp)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .build()
    }

    private fun acquireWakeLock() {
        val existing = callWakeLock
        if (existing?.isHeld == true) return
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        callWakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            WAKE_LOCK_TAG
        ).apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseWakeLock() {
        val wakeLock = callWakeLock
        callWakeLock = null
        if (wakeLock?.isHeld == true) {
            try {
                wakeLock.release()
            } catch (error: RuntimeException) {
                android.util.Log.w("NovynCallService", "Wake lock release failed", error)
            }
        }
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    override fun onDestroy() {
        releaseWakeLock()
        stopForegroundCompat()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
