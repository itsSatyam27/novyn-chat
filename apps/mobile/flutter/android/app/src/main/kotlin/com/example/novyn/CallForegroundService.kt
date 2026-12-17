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
import androidx.core.app.Person

/**
 * Owns the persistent Android notification and wake lock for an active WebRTC
 * call. Flutter/WebRTC continues to own the actual media and call session.
 */
class CallForegroundService : Service() {
    companion object {
        const val ACTION_START = "com.example.novyn.action.START_CALL_SERVICE"
        const val ACTION_UPDATE = "com.example.novyn.action.UPDATE_CALL_SERVICE"
        const val ACTION_STOP = "com.example.novyn.action.STOP_CALL_SERVICE"

        const val EXTRA_PEER_NAME = "peerName"
        const val EXTRA_IS_VIDEO = "isVideo"
        const val EXTRA_CONNECTED = "connected"
        const val EXTRA_CALL_STARTED_AT = "callStartedAtMillis"
        const val EXTRA_MUTED = "muted"
        const val EXTRA_SPEAKER_ON = "speakerOn"
        const val EXTRA_RECONNECTING = "reconnecting"

        // Versioned channel moves older HIGH-priority call alerts to a quiet ongoing-call channel.
        private const val CHANNEL_ID = "novyn_ongoing_calls_v3"
        private const val NOTIFICATION_ID = 7401
        private const val WAKE_LOCK_TAG = "Novyn:ActiveCall"
        private const val REQUEST_OPEN_DETAILS = 7402
        private const val REQUEST_MUTE = 7403
        private const val REQUEST_SPEAKER = 7404
        private const val REQUEST_END = 7405
    }

    private var callWakeLock: PowerManager.WakeLock? = null
    private var peerName = "Active call"
    private var isVideo = false
    private var isConnected = false
    private var isMuted = false
    private var speakerOn = false
    private var isReconnecting = false
    private var callStartedAtMillis = 0L
    private var serviceStarted = false

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                releaseWakeLock()
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START -> {
                applyCallState(intent)
                try {
                    val notification = buildCallNotification()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        val foregroundTypes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                                (if (isVideo) ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0)
                        } else {
                            0
                        }
                        startForeground(NOTIFICATION_ID, notification, foregroundTypes)
                    } else {
                        startForeground(NOTIFICATION_ID, notification)
                    }
                    serviceStarted = true
                    acquireWakeLock()
                } catch (error: Exception) {
                    android.util.Log.e("NovynCallService", "Could not start call foreground service", error)
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
            ACTION_UPDATE -> {
                if (!serviceStarted) return START_NOT_STICKY
                applyCallState(intent)
                try {
                    val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    manager.notify(NOTIFICATION_ID, buildCallNotification())
                } catch (error: Exception) {
                    android.util.Log.e("NovynCallService", "Could not update call notification", error)
                }
            }
            else -> {
                stopSelf()
                return START_NOT_STICKY
            }
        }

        // A killed process cannot restore an existing peer connection. Avoid
        // restarting a stale foreground-call notification without live media.
        return START_NOT_STICKY
    }

    private fun applyCallState(intent: Intent) {
        peerName = intent.getStringExtra(EXTRA_PEER_NAME)
            ?.trim()
            ?.take(60)
            ?.takeIf { it.isNotEmpty() }
            ?: peerName
        isVideo = intent.getBooleanExtra(EXTRA_IS_VIDEO, isVideo)
        isConnected = intent.getBooleanExtra(EXTRA_CONNECTED, isConnected)
        isMuted = intent.getBooleanExtra(EXTRA_MUTED, isMuted)
        speakerOn = intent.getBooleanExtra(EXTRA_SPEAKER_ON, speakerOn)
        isReconnecting = intent.getBooleanExtra(EXTRA_RECONNECTING, isReconnecting)
        val suppliedStartTime = intent.getLongExtra(EXTRA_CALL_STARTED_AT, 0L)
        if (suppliedStartTime > 0L) callStartedAtMillis = suppliedStartTime
        if (!isConnected) {
            isReconnecting = false
            callStartedAtMillis = 0L
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Active calls",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Live call preview, status and controls for ongoing Novyn calls."
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun openCallDetailsPendingIntent(): PendingIntent {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            action = MainActivity.ACTION_OPEN_CALL_DETAILS
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_NEW_TASK
            putExtra(MainActivity.EXTRA_OPEN_CALL_DETAILS, true)
        }
        return PendingIntent.getActivity(
            this,
            REQUEST_OPEN_DETAILS,
            openIntent,
            pendingIntentFlags()
        )
    }

    private fun callActionPendingIntent(actionId: String, requestCode: Int): PendingIntent {
        val actionIntent = Intent(this, CallNotificationActionReceiver::class.java).apply {
            putExtra(CallNotificationActionReceiver.EXTRA_ACTION_ID, actionId)
        }
        return PendingIntent.getBroadcast(
            this,
            requestCode,
            actionIntent,
            pendingIntentFlags()
        )
    }

    private fun pendingIntentFlags(): Int =
        PendingIntent.FLAG_UPDATE_CURRENT or (
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_IMMUTABLE
            } else {
                0
            }
        )

    private fun callStatusText(): String {
        if (isReconnecting) return "Connection interrupted · Reconnecting…"
        if (!isConnected) return "Connecting · Waiting for the other person"

        val details = mutableListOf("Connected")
        details += if (isMuted) "Microphone muted" else "Microphone on"
        details += if (speakerOn) "Speaker on" else "Earpiece"
        return details.joinToString(" · ")
    }

    private fun buildCallNotification(): Notification {
        val openDetails = openCallDetailsPendingIntent()
        val muteIntent = callActionPendingIntent("call_toggle_mute", REQUEST_MUTE)
        val speakerIntent = callActionPendingIntent("call_toggle_speaker", REQUEST_SPEAKER)
        val hangUpIntent = callActionPendingIntent("call_end", REQUEST_END)
        val callKind = if (isVideo) "Video call" else "Voice call"
        val startedAt = callStartedAtMillis.takeIf { isConnected && it > 0L }
            ?: System.currentTimeMillis()
        val statusText = callStatusText()

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.novyn_heart_icon)
            .setContentTitle("$callKind with $peerName")
            // Put the current call state directly in the notification rather
            // than hiding all useful information behind a generic prompt.
            .setContentText(statusText)
            .setContentIntent(openDetails)
            .setTicker("$callKind with $peerName")
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(true)
            .setWhen(startedAt)
            .setUsesChronometer(isConnected && !isReconnecting)
            .setChronometerCountDown(false)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setLocalOnly(true)

        // Android 16 Live Updates may promote an ongoing CallStyle notification
        // into the compact status-bar chip. System/OEM policy and user settings
        // still decide whether the requested promotion is actually shown.
        if (Build.VERSION.SDK_INT >= 36) {
            builder.setRequestPromotedOngoing(true)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val caller = Person.Builder()
                .setName(peerName)
                .setImportant(true)
                .build()
            val callStyle = NotificationCompat.CallStyle
                .forOngoingCall(caller, hangUpIntent)
                .setIsVideo(isVideo)
            builder
                .addPerson(caller)
                .setStyle(callStyle)
                .addAction(
                    if (isMuted) android.R.drawable.ic_lock_silent_mode_off
                    else android.R.drawable.ic_lock_silent_mode,
                    if (isMuted) "Unmute" else "Mute",
                    muteIntent
                )
                .addAction(
                    if (speakerOn) android.R.drawable.ic_lock_silent_mode
                    else android.R.drawable.ic_lock_silent_mode_off,
                    if (speakerOn) "Earpiece" else "Speaker",
                    speakerIntent
                )
        } else {
            builder
                .addAction(android.R.drawable.ic_lock_silent_mode, if (isMuted) "Unmute" else "Mute", muteIntent)
                .addAction(android.R.drawable.ic_lock_silent_mode_off, if (speakerOn) "Earpiece" else "Speaker", speakerIntent)
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, "End call", hangUpIntent)
        }

        return builder.build()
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
        serviceStarted = false
    }

    override fun onDestroy() {
        releaseWakeLock()
        stopForegroundCompat()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
