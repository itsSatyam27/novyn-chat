package com.example.novyn.callnotifications

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.core.app.Person
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap

class NovynCallNotificationsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var appContext: Context
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        channel = MethodChannel(
            binding.binaryMessenger,
            "com.example.novyn/incoming_call_notification"
        ).also { it.setMethodCallHandler(this) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "showIncomingCall" -> {
                    @Suppress("UNCHECKED_CAST")
                    val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                    showIncomingCall(args)
                    result.success(null)
                }
                "cancelIncomingCall" -> {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    val id = (args["id"] as? Number)?.toInt()
                        ?: throw IllegalArgumentException("Missing notification id.")
                    dismissedCallIds.add(id)
                    NotificationManagerCompat.from(appContext).cancel(id)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("INCOMING_CALL_NOTIFICATION_FAILED", error.message, null)
        }
    }

    private fun showIncomingCall(args: Map<String, Any?>) {
        val id = (args["id"] as? Number)?.toInt()
            ?: throw IllegalArgumentException("Missing notification id.")
        val callId = args["callId"]?.toString().orEmpty()
        val callerName = args["callerName"]?.toString()?.trim()
            ?.takeIf { it.isNotEmpty() } ?: "Novyn contact"
        val payload = args["payload"]?.toString().orEmpty()
        val channelId = args["channelId"]?.toString()
            ?.takeIf { it.isNotBlank() } ?: "novyn_incoming_calls"
        val channelName = args["channelName"]?.toString()
            ?.takeIf { it.isNotBlank() } ?: "Incoming calls"
        val isVideo = args["isVideo"] == true
        val playSound = args["playSound"] != false
        val vibrate = args["vibrate"] != false
        val timeoutAfterMs = (args["timeoutAfterMs"] as? Number)?.toLong()
            ?.coerceIn(1L, 45_000L) ?: 45_000L

        // A repeated avatar refresh for a notification the user already acted
        // on must never recreate the incoming-call alert.
        if (dismissedCallIds.contains(id)) return

        createNotificationChannel(channelId, channelName, playSound, vibrate)

        val avatarBytes = args["avatarBytes"] as? ByteArray
        val avatar = avatarBytes?.let(::decodeAvatar)
            ?.let(::toCircularAvatar)
            ?: createInitialsAvatar(callerName)
        val caller = Person.Builder()
            .setName(callerName)
            .setImportant(true)
            .setIcon(IconCompat.createWithBitmap(avatar))
            .build()

        val openIntent = actionPendingIntent(id, "incoming_call_open", payload, 0)
        val answerIntent = actionPendingIntent(id, "incoming_call_answer", payload, 1)
        val declineIntent = actionPendingIntent(id, "incoming_call_decline", payload, 2)

        val smallIcon = appContext.resources.getIdentifier(
            "novyn_heart_icon",
            "drawable",
            appContext.packageName
        ).takeIf { it != 0 } ?: appContext.applicationInfo.icon

        val builder = NotificationCompat.Builder(appContext, channelId)
            .setSmallIcon(smallIcon)
            .setLargeIcon(avatar)
            .setContentTitle(callerName)
            .setContentText(null)
            .setContentIntent(openIntent)
            .setFullScreenIntent(openIntent, true)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setTimeoutAfter(timeoutAfterMs)
            .setColorized(true)
            .setColor(Color.rgb(250, 249, 255))
            .setLocalOnly(true)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val style = NotificationCompat.CallStyle
                .forIncomingCall(caller, declineIntent, answerIntent)
                .setIsVideo(isVideo)
                .setAnswerButtonColorHint(ANSWER_GREEN)
                .setDeclineButtonColorHint(DECLINE_RED)
            builder
                .addPerson(caller)
                .setStyle(style)
        } else {
            // Android versions without CallStyle retain functional call actions.
            builder
                .addAction(
                    android.R.drawable.sym_call_missed,
                    "Decline",
                    declineIntent
                )
                .addAction(
                    android.R.drawable.sym_action_call,
                    "Answer",
                    answerIntent
                )
        }

        NotificationManagerCompat.from(appContext).notify(id, builder.build())
    }

    private fun createNotificationChannel(
        channelId: String,
        channelName: String,
        playSound: Boolean,
        vibrate: Boolean
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val existing = manager.getNotificationChannel(channelId)
        if (existing != null) return

        val channel = NotificationChannel(
            channelId,
            channelName,
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Incoming voice and video call alerts"
            setShowBadge(false)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PRIVATE
            if (!playSound) setSound(null, null)
            enableVibration(vibrate)
        }
        manager.createNotificationChannel(channel)
    }

    private fun actionPendingIntent(
        notificationId: Int,
        actionId: String,
        payload: String,
        slot: Int
    ): PendingIntent {
        val intent = appContext.packageManager
            .getLaunchIntentForPackage(appContext.packageName)
            ?: Intent().setClassName(
                appContext.packageName,
                "com.example.novyn.MainActivity"
            )
        intent.action = ACTION_INCOMING_CALL_NOTIFICATION
        intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK or
            Intent.FLAG_ACTIVITY_CLEAR_TOP or
            Intent.FLAG_ACTIVITY_SINGLE_TOP
        intent.putExtra(EXTRA_ACTION_ID, actionId)
        intent.putExtra(EXTRA_PAYLOAD, payload)
        return PendingIntent.getActivity(
            appContext,
            notificationId xor (slot * 7919),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun decodeAvatar(bytes: ByteArray): Bitmap? {
        if (bytes.isEmpty()) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

        var sampleSize = 1
        while (
            bounds.outWidth / sampleSize > MAX_AVATAR_DIMENSION ||
            bounds.outHeight / sampleSize > MAX_AVATAR_DIMENSION
        ) {
            sampleSize *= 2
        }
        val options = BitmapFactory.Options().apply {
            inSampleSize = sampleSize
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    }

    /**
     * Android's CallStyle/Person templates may render a bitmap icon as a square.
     * Crop to a centered square and apply an alpha circle mask before passing it
     * to Person, so real photos match the circular initials fallback.
     */
    private fun toCircularAvatar(source: Bitmap): Bitmap {
        val size = minOf(source.width, source.height)
        val left = (source.width - size) / 2
        val top = (source.height - size) / 2
        val output = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        val path = android.graphics.Path().apply {
            addCircle(size / 2f, size / 2f, size / 2f, android.graphics.Path.Direction.CW)
        }
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val sourceRect = android.graphics.Rect(left, top, left + size, top + size)
        val targetRect = android.graphics.Rect(0, 0, size, size)
        canvas.save()
        canvas.clipPath(path)
        canvas.drawBitmap(source, sourceRect, targetRect, paint)
        canvas.restore()
        if (source !== output && !source.isRecycled) source.recycle()
        return output
    }

    private fun createInitialsAvatar(name: String): Bitmap {
        val size = 144
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val hash = name.lowercase().hashCode()
        val hue = ((hash and 0x7fffffff) % 360).toFloat()
        val background = android.graphics.Color.HSVToColor(
            floatArrayOf(hue, 0.22f, 0.96f)
        )
        val foreground = android.graphics.Color.HSVToColor(
            floatArrayOf(hue, 0.72f, 0.48f)
        )
        val circle = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = background }
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, circle)

        val initials = name.trim().split(Regex("\\s+"))
            .filter { it.isNotBlank() }
            .take(2)
            .mapNotNull { it.firstOrNull()?.uppercaseChar() }
            .joinToString("")
            .ifBlank { "?" }
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = foreground
            textAlign = Paint.Align.CENTER
            textSize = 56f
            typeface = android.graphics.Typeface.create(
                "sans-serif-medium",
                android.graphics.Typeface.NORMAL
            )
        }
        val baseline = size / 2f - (text.ascent() + text.descent()) / 2f
        canvas.drawText(initials, size / 2f, baseline, text)
        return bitmap
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    companion object {
        private const val ACTION_INCOMING_CALL_NOTIFICATION =
            "com.example.novyn.action.INCOMING_CALL_NOTIFICATION"
        private const val EXTRA_ACTION_ID = "incomingCallAction"
        private const val EXTRA_PAYLOAD = "incomingCallPayload"
        private const val MAX_AVATAR_DIMENSION = 256
        private const val ANSWER_GREEN = 0xFF16A34A.toInt()
        private const val DECLINE_RED = 0xFFEF4444.toInt()
        private val dismissedCallIds = ConcurrentHashMap.newKeySet<Int>()
    }
}
