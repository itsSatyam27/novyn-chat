package com.example.novyn

import android.content.Context
import android.graphics.Color
import android.content.ContentValues
import android.net.Uri
import androidx.core.content.FileProvider
import java.io.File
import java.util.UUID
import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter
import android.database.Cursor
import android.provider.OpenableColumns
import android.provider.MediaStore
import android.media.AudioManager
import android.media.AudioDeviceInfo
import android.media.AudioDeviceCallback
import android.os.Handler
import android.os.Looper
import android.content.pm.PackageManager
import android.content.ComponentName
import android.os.Vibrator
import android.os.VibrationEffect
import android.os.VibratorManager
import android.os.Build
import android.os.Environment
import android.content.res.Configuration
import android.app.PictureInPictureParams
import android.util.Rational
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import android.view.WindowManager
import android.webkit.MimeTypeMap

class MainActivity : FlutterFragmentActivity() {

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Keep Android's navigation gesture area visually continuous with the
        // app surface. Disable the OS contrast scrim and divider that can
        // otherwise appear as a full-width grey/white line above the gesture
        // handle, especially in dark mode.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.navigationBarDividerColor = Color.TRANSPARENT
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
        }
    }

    private val DEEP_LINK_CHANNEL = "com.example.novyn/deep_links"
    private var deepLinkChannel: MethodChannel? = null
    private var pendingDeepLink: String? = null

    private val MAX_INCOMING_SHARE_BYTES = 15L * 1024 * 1024
    private val SHARE_CHANNEL = "com.example.novyn/incoming_share"
    private val SHARE_EVENTS = "com.example.novyn/incoming_share_events"
    private val pendingSharedItems = mutableListOf<Map<String, Any?>>()
    private var shareEventSink: EventChannel.EventSink? = null

    private val CHANNEL = "com.example.novyn/audio"
    private val SECURITY_CHANNEL = "com.example.novyn/security"
    private val CALL_PIP_CHANNEL = "com.example.novyn/call_pip"
    private val CALL_FOREGROUND_CHANNEL = "com.example.novyn/call_foreground"
    private val INCOMING_CALL_ACTIONS_CHANNEL = "com.example.novyn/incoming_call_actions"
    private var callPipChannel: MethodChannel? = null
    @Volatile private var callActive = false
    private var callNotificationEventsReady = false
    private var pendingCallNotificationDetailsOpen = false
    private val pendingCallNotificationActions = mutableListOf<String>()
    private var incomingCallActionsReady = false
    private var incomingCallActionsChannel: MethodChannel? = null
    private val pendingIncomingCallActions = mutableListOf<Map<String, String>>()
    private val CALL_CHANNEL = "com.example.novyn/call"

    companion object {
        const val ACTION_OPEN_CALL_DETAILS = "com.example.novyn.action.OPEN_CALL_DETAILS"
        const val ACTION_CALL_NOTIFICATION_ACTION = "com.example.novyn.action.CALL_NOTIFICATION_ACTION"
        const val EXTRA_OPEN_CALL_DETAILS = "openCallDetails"
        const val EXTRA_CALL_NOTIFICATION_ACTION = "callNotificationAction"
        const val ACTION_INCOMING_CALL_NOTIFICATION = "com.example.novyn.action.INCOMING_CALL_NOTIFICATION"
        const val EXTRA_INCOMING_CALL_ACTION = "incomingCallAction"
        const val EXTRA_INCOMING_CALL_PAYLOAD = "incomingCallPayload"
    }
    private val AUDIO_ROUTE_EVENTS = "com.example.novyn/audio_routes"
    private var audioRouteSink: EventChannel.EventSink? = null
    private var audioDeviceCallback: AudioDeviceCallback? = null
    private var communicationDeviceListener: AudioManager.OnCommunicationDeviceChangedListener? = null
    private var scoStateReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        deepLinkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEEP_LINK_CHANNEL)
        deepLinkChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> {
                    val link = pendingDeepLink ?: intent?.dataString
                    pendingDeepLink = null
                    // Avoid replaying the same cold-start URL after an activity
                    // recreation once Flutter has consumed it.
                    if (intent?.dataString != null) {
                        setIntent(Intent(intent).setData(null))
                    }
                    result.success(link)
                }
                else -> result.notImplemented()
            }
        }
        // Preserve a link delivered before Flutter finished configuring its channels.
        intent?.dataString?.let { pendingDeepLink = it }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeInitialSharedItems" -> {
                        val items = pendingSharedItems.toList()
                        pendingSharedItems.clear()
                        result.success(items)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    shareEventSink = events
                    if (pendingSharedItems.isNotEmpty()) {
                        val items = pendingSharedItems.toList()
                        pendingSharedItems.clear()
                        events?.success(items)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    shareEventSink = null
                }
            })
        // A share can launch a cold app before the Flutter event listener exists.
        handleIncomingShareIntent(intent)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.example.novyn/accessibility"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openAccessibilitySettings" -> {
                    try {
                        startActivity(
                            Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    } catch (error: Exception) {
                        result.error(
                            "ACCESSIBILITY_SETTINGS_UNAVAILABLE",
                            error.message,
                            null
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.example.novyn/apk_installer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstallPackages" -> {
                        val allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
                        result.success(allowed)
                    }
                    "openInstallPermissionSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                                data = Uri.parse("package:$packageName")
                            }
                            startActivity(intent)
                        }
                        result.success(null)
                    }
                    "installApk" -> {
                        try {
                            val path = call.argument<String>("path") ?: throw IllegalArgumentException("Missing APK path")
                            val apk = File(path)
                            if (!apk.isFile || apk.name != "Novyn-Android-ARM64.apk") {
                                throw IllegalArgumentException("Only the verified Novyn ARM64 APK can be installed")
                            }
                            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("APK_INSTALL_FAILED", error.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALL_FOREGROUND_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startCall" -> {
                        val serviceIntent = Intent(this, CallForegroundService::class.java).apply {
                            action = CallForegroundService.ACTION_START
                            putExtra(CallForegroundService.EXTRA_PEER_NAME, call.argument<String>("peerName") ?: "Active call")
                            putExtra(CallForegroundService.EXTRA_IS_VIDEO, call.argument<Boolean>("isVideo") ?: false)
                        }
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(serviceIntent)
                            } else {
                                startService(serviceIntent)
                            }
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("CALL_FOREGROUND_START_FAILED", error.message, null)
                        }
                    }
                    "updateCall" -> {
                        try {
                            val serviceIntent = Intent(this, CallForegroundService::class.java).apply {
                                action = CallForegroundService.ACTION_UPDATE
                                putExtra(CallForegroundService.EXTRA_PEER_NAME, call.argument<String>("peerName") ?: "Active call")
                                putExtra(CallForegroundService.EXTRA_IS_VIDEO, call.argument<Boolean>("isVideo") ?: false)
                                putExtra(CallForegroundService.EXTRA_CONNECTED, call.argument<Boolean>("connected") ?: false)
                                putExtra(CallForegroundService.EXTRA_MUTED, call.argument<Boolean>("muted") ?: false)
                                putExtra(CallForegroundService.EXTRA_SPEAKER_ON, call.argument<Boolean>("speakerOn") ?: false)
                                putExtra(CallForegroundService.EXTRA_RECONNECTING, call.argument<Boolean>("reconnecting") ?: false)
                                putExtra(CallForegroundService.EXTRA_CALL_STARTED_AT, call.argument<Number>("callStartedAtMillis")?.toLong() ?: 0L)
                            }
                            startService(serviceIntent)
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("CALL_FOREGROUND_UPDATE_FAILED", error.message, null)
                        }
                    }
                    "stopCall" -> {
                        try {
                            stopService(Intent(this, CallForegroundService::class.java))
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("CALL_FOREGROUND_STOP_FAILED", error.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        callPipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALL_PIP_CHANNEL)
        callPipChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setCallActive" -> {
                    val active = call.argument<Boolean>("active") ?: false
                    val isVideo = call.argument<Boolean>("isVideo") ?: false
                    // System PiP is useful for video. Voice calls stay in the
                    // background and use the native call chip/notification.
                    callActive = active && isVideo
                    result.success(null)
                }
                "listenForCallNotificationEvents" -> {
                    callNotificationEventsReady = true
                    val pending = hashMapOf<String, Any>(
                        "openDetails" to pendingCallNotificationDetailsOpen,
                        "actions" to pendingCallNotificationActions.toList()
                    )
                    pendingCallNotificationDetailsOpen = false
                    pendingCallNotificationActions.clear()
                    result.success(pending)
                }
                else -> result.notImplemented()
            }
        }
        // Queue incoming CallStyle actions until Flutter's notification service is ready.
        incomingCallActionsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            INCOMING_CALL_ACTIONS_CHANNEL
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePendingIncomingCallActions" -> {
                        incomingCallActionsReady = true
                        val pending = pendingIncomingCallActions.toList()
                        pendingIncomingCallActions.clear()
                        result.success(pending)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        // Preserve notification taps/actions that arrive before Flutter is ready.
        handleCallNotificationIntent(intent)
        handleIncomingCallNotificationIntent(intent)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                val audioManager =
                    getSystemService(Context.AUDIO_SERVICE) as AudioManager

                when (call.method) {
                    // Call once at call start — sets mode, defaults to earpiece
                    "startCallMode" -> {
                        audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            audioManager.clearCommunicationDevice()
                        } else {
                            @Suppress("DEPRECATION")
                            audioManager.isSpeakerphoneOn = false
                            @Suppress("DEPRECATION")
                            audioManager.stopBluetoothSco()
                        }
                        result.success(null)
                    }
                    "getAudioRoutes" -> result.success(getCallAudioRoutes(audioManager))
                    "setAudioRoute" -> {
                        val routeId = call.argument<String>("routeId") ?: ""
                        result.success(selectCallAudioRoute(audioManager, routeId))
                    }
                    // Toggle only — mode already set, no re-negotiation, no pause
                    "setSpeakerphoneOn" -> {
                        val enable = call.argument<Boolean>("enable") ?: false
                        @Suppress("DEPRECATION")
                        audioManager.isSpeakerphoneOn = enable
                        result.success(null)
                    }
                    // Mute/unmute mic — works before WebRTC peer connection exists
                    "setMicMute" -> {
                        val mute = call.argument<Boolean>("mute") ?: false
                        audioManager.isMicrophoneMute = mute
                        result.success(null)
                    }
                    // Call when call ends — restores normal audio
                    "resetMode" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            audioManager.clearCommunicationDevice()
                        } else {
                            @Suppress("DEPRECATION")
                            audioManager.stopBluetoothSco()
                            @Suppress("DEPRECATION")
                            audioManager.isBluetoothScoOn = false
                            @Suppress("DEPRECATION")
                            audioManager.isSpeakerphoneOn = false
                        }
                        audioManager.isMicrophoneMute = false
                        audioManager.mode = AudioManager.MODE_NORMAL
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_ROUTE_EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    audioRouteSink = events
                    val manager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        communicationDeviceListener = AudioManager.OnCommunicationDeviceChangedListener {
                            publishCallAudioRoutes(manager)
                        }
                        manager.addOnCommunicationDeviceChangedListener(mainExecutor, communicationDeviceListener!!)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        audioDeviceCallback = object : AudioDeviceCallback() {
                            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
                                publishCallAudioRoutes(manager)
                            }
                            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
                                publishCallAudioRoutes(manager)
                            }
                        }
                        manager.registerAudioDeviceCallback(audioDeviceCallback, Handler(Looper.getMainLooper()))
                    }
                    // Android 7–11 use Bluetooth SCO for headset call audio. SCO
                    // connection is asynchronous, so wait for the system state
                    // broadcast before marking the route active.
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                        val receiver = object : BroadcastReceiver() {
                            override fun onReceive(context: Context?, intent: Intent?) {
                                if (intent?.action != AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED) return
                                val state = intent.getIntExtra(
                                    AudioManager.EXTRA_SCO_AUDIO_STATE,
                                    AudioManager.SCO_AUDIO_STATE_ERROR
                                )
                                @Suppress("DEPRECATION")
                                manager.isBluetoothScoOn = state == AudioManager.SCO_AUDIO_STATE_CONNECTED
                                publishCallAudioRoutes(manager)
                            }
                        }
                        scoStateReceiver = receiver
                        val filter = IntentFilter(AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
                        } else {
                            registerReceiver(receiver, filter)
                        }
                    }
                    publishCallAudioRoutes(manager)
                }

                override fun onCancel(arguments: Any?) {
                    val manager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        communicationDeviceListener?.let { manager.removeOnCommunicationDeviceChangedListener(it) }
                    }
                    communicationDeviceListener = null
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        audioDeviceCallback?.let { manager.unregisterAudioDeviceCallback(it) }
                    }
                    audioDeviceCallback = null
                    scoStateReceiver?.let {
                        try {
                            unregisterReceiver(it)
                        } catch (_: IllegalArgumentException) {
                        }
                    }
                    scoStateReceiver = null
                    audioRouteSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALL_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enterPictureInPicture" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            try {
                                val params = PictureInPictureParams.Builder()
                                    .setAspectRatio(Rational(9, 16))
                                    .build()
                                result.success(enterPictureInPictureMode(params))
                            } catch (error: IllegalArgumentException) {
                                result.success(false)
                            }
                        } else {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.example.novyn/storage")
            .setMethodCallHandler { call, result ->
                try {
                    val cacheDirectories = (listOf(cacheDir) + (externalCacheDirs?.filterNotNull() ?: emptyList()))
                        .distinctBy { it.absolutePath }
                    when (call.method) {
                        "saveToNovynDownloads" -> {
                            val sourcePath = call.argument<String>("sourcePath")
                                ?: throw IllegalArgumentException("Missing source file path.")
                            val fileName = call.argument<String>("fileName")
                                ?: throw IllegalArgumentException("Missing file name.")
                            val mimeType = call.argument<String>("mimeType")
                                ?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
                            val kind = call.argument<String>("kind") ?: "file"

                            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                                result.success(null)
                            } else {
                                Thread {
                                    try {
                                        val savedUri = saveToNovynDownloads(
                                            File(sourcePath), fileName, mimeType, kind
                                        )
                                        runOnUiThread { result.success(savedUri.toString()) }
                                    } catch (error: Exception) {
                                        runOnUiThread {
                                            result.error(
                                                "NOVYN_DOWNLOAD_FAILED",
                                                error.message ?: "Could not save the file.",
                                                null
                                            )
                                        }
                                    }
                                }.start()
                            }
                        }
                        "getStorageUsage" -> {
                            val appInfo = applicationInfo
                            val installedBytes = sequenceOf(appInfo.sourceDir)
                                .plus(appInfo.splitSourceDirs?.asSequence() ?: emptySequence())
                                .map { File(it) }
                                .filter { it.isFile }
                                .sumOf { it.length() }

                            val excludedCachePaths = cacheDirectories.mapNotNull {
                                try { it.canonicalPath } catch (_: Exception) { null }
                            }.toSet()
                            val appDataBytes = directoryBytes(File(appInfo.dataDir), excludedCachePaths) +
                                (getExternalFilesDirs(null)?.filterNotNull() ?: emptyList())
                                    .sumOf { directoryBytes(it, excludedCachePaths) }
                            val cacheBytes = cacheDirectories.sumOf { directoryBytes(it) }

                            result.success(
                                mapOf(
                                    "installed" to installedBytes,
                                    "appData" to appDataBytes,
                                    "cache" to cacheBytes
                                )
                            )
                        }
                        "clearStorageCache" -> {
                            cacheDirectories.forEach { directory ->
                                if (directory.exists()) {
                                    directory.listFiles()?.forEach { child ->
                                        try {
                                            if (child.isDirectory) child.deleteRecursively() else child.delete()
                                        } catch (_: Exception) {
                                            // Ignore cache entries temporarily held by the OS.
                                        }
                                    }
                                }
                            }
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("STORAGE_OPERATION_FAILED", error.message, null)
                }
            }

        // Security Channel for Stealth Mode
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SECURITY_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "setSafeMode") {
                    val enable = call.argument<Boolean>("enable") ?: false
                    if (enable) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } else if (call.method == "setStealthIcon") {
                    val enable = call.argument<Boolean>("enable") ?: false
                    val packageManager = packageManager
                    
                    val defaultAlias = ComponentName(this, "com.example.novyn.MainActivityDefault")
                    val stealthAlias = ComponentName(this, "com.example.novyn.MainActivityStealth")

                    if (enable) {
                        // Enable Stealth, Disable Default
                        packageManager.setComponentEnabledSetting(stealthAlias, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
                        packageManager.setComponentEnabledSetting(defaultAlias, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
                    } else {
                        // Enable Default, Disable Stealth
                        packageManager.setComponentEnabledSetting(defaultAlias, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
                        packageManager.setComponentEnabledSetting(stealthAlias, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
                    }
                    result.success(null)
                } else if (call.method == "vibratePattern") {
                    val timings = (call.argument<List<Number>>("timings") ?: emptyList())
                        .map { it.toLong().coerceAtLeast(0L) }.toLongArray()
                    val amplitudes = (call.argument<List<Number>>("amplitudes") ?: emptyList())
                        .map { it.toInt().coerceIn(0, 255) }.toIntArray()
                    val vibrator = getDefaultVibrator()
                    if (vibrator.hasVibrator() && timings.isNotEmpty() && timings.size == amplitudes.size) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            vibrator.vibrate(VibrationEffect.createWaveform(timings, amplitudes, -1))
                        } else {
                            vibrator.vibrate(timings, -1)
                        }
                    }
                    result.success(null)
                } else if (call.method == "vibrate") {
                    val duration = (call.argument<Int>("duration") ?: 50).coerceIn(1, 5000)
                    val amplitude = (call.argument<Int>("amplitude") ?: 255).coerceIn(1, 255)
                    val vibrator = getDefaultVibrator()
                    if (vibrator.hasVibrator()) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            vibrator.vibrate(VibrationEffect.createOneShot(duration.toLong(), amplitude))
                        } else {
                            vibrator.vibrate(duration.toLong())
                        }
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }

    /**
     * Export an attachment to public shared storage without broad storage access.
     * Android 10+ lets the app create files in its own MediaStore paths directly.
     */
    private fun saveToNovynDownloads(
        source: File,
        requestedName: String,
        requestedMimeType: String,
        kind: String
    ): Uri {
        if (!source.isFile || source.length() <= 0L) {
            throw IllegalArgumentException("The downloaded file is missing or empty.")
        }

        val safeName = requestedName
            .replace(Regex("[/\\\\:*?\\\"<>|]"), "_")
            .trim()
            .take(180)
            .ifBlank { "Novyn download" }
        val folder = when (kind.lowercase()) {
            "image" -> "Images"
            "audio" -> "Audio"
            "video" -> "Videos"
            else -> "Files"
        }
        val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/Novyn/$folder/"
        val collection = when (kind.lowercase()) {
            "image" -> MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            "audio" -> MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            "video" -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            else -> MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        }

        // Keep the original filename readable and only add a suffix on collision.
        val dot = safeName.lastIndexOf('.').takeIf { it > 0 } ?: safeName.length
        val baseName = safeName.substring(0, dot)
        val extension = safeName.substring(dot)
        var displayName = safeName
        var suffix = 1
        while (true) {
            val duplicate = contentResolver.query(
                collection,
                arrayOf("_id"),
                "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ?",
                arrayOf(displayName, relativePath),
                null
            )?.use { it.moveToFirst() } ?: false
            if (!duplicate) break
            displayName = "$baseName ($suffix)$extension"
            suffix++
        }

        val resolvedMimeType = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(source.extension.lowercase())
            ?: requestedMimeType
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, resolvedMimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(collection, values)
            ?: throw IllegalStateException("Android could not create the Novyn download.")

        try {
            val output = contentResolver.openOutputStream(uri, "w")
                ?: throw IllegalStateException("Android could not open the Novyn download.")
            source.inputStream().use { input ->
                output.use { destination -> input.copyTo(destination) }
            }
            val ready = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            contentResolver.update(uri, ready, null, null)
            return uri
        } catch (error: Exception) {
            contentResolver.delete(uri, null, null)
            throw error
        }
    }

    private fun directoryBytes(root: File, excludedPaths: Set<String> = emptySet()): Long {
        if (!root.exists() || !root.isDirectory) return 0L
        return try {
            root.walkTopDown()
                .onEnter { directory ->
                    try { directory.canonicalPath !in excludedPaths } catch (_: Exception) { false }
                }
                .filter { it.isFile }
                .sumOf { it.length() }
        } catch (_: Exception) {
            0L
        }
    }

    @Suppress("DEPRECATION")
    private fun getDefaultVibrator(): Vibrator {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
            manager.defaultVibrator
        } else {
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
    }


    private fun handleIncomingShareIntent(incoming: Intent?) {
        if (incoming == null) return
        val action = incoming.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        val items = mutableListOf<Map<String, Any?>>()
        val sharedText = incoming.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        if (sharedText.isNotEmpty()) {
            items.add(
                mapOf(
                    "type" to "text",
                    "text" to sharedText,
                    "mimeType" to "text/plain",
                    "name" to "Shared text"
                )
            )
        }

        val sharedUris = linkedSetOf<Uri>()
        when (val stream = incoming.extras?.get(Intent.EXTRA_STREAM)) {
            is Uri -> sharedUris.add(stream)
            is ArrayList<*> -> stream.filterIsInstance<Uri>().forEach { sharedUris.add(it) }
        }
        val clip = incoming.clipData
        if (clip != null) {
            for (index in 0 until clip.itemCount) {
                clip.getItemAt(index).uri?.let { sharedUris.add(it) }
            }
        }

        for (uri in sharedUris) {
            try {
                val copied = copySharedUriToCache(uri, incoming.type)
                if (copied != null) items.add(copied)
            } catch (error: Exception) {
                android.util.Log.w("NovynShare", "Could not copy shared item: $uri", error)
                items.add(
                    mapOf(
                        "type" to "error",
                        "text" to (error.message ?: "This shared file could not be opened."),
                        "name" to resolveSharedDisplayName(uri).orEmpty()
                    )
                )
            }
        }

        if (items.isEmpty()) return
        runOnUiThread {
            val sink = shareEventSink
            if (sink != null) {
                sink.success(items)
            } else {
                pendingSharedItems.addAll(items)
            }
        }
    }

    private fun copySharedUriToCache(uri: Uri, fallbackMimeType: String?): Map<String, Any?>? {
        val mimeType = contentResolver.getType(uri)
            ?.takeIf { it.isNotBlank() && it != "*/*" }
            ?: fallbackMimeType?.takeIf { it.isNotBlank() && it != "*/*" }
            ?: "application/octet-stream"
        val originalName = resolveSharedDisplayName(uri)
            ?: "shared_${System.currentTimeMillis()}"
        val safeName = originalName.replace(Regex("[/\\\\:*?\"<>|]"), "_")
            .take(120)
            .ifBlank { "shared_file" }
        val directory = File(cacheDir, "incoming_shares")
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("Could not create the shared-file cache.")
        }
        val destination = File(directory, "${UUID.randomUUID()}_$safeName")

        val input = if (uri.scheme == "file") {
            val source = uri.path?.let(::File) ?: return null
            if (!source.isFile) return null
            source.inputStream()
        } else {
            contentResolver.openInputStream(uri) ?: return null
        }
        try {
            input.use { source ->
                destination.outputStream().use { output ->
                    val buffer = ByteArray(8192)
                    var totalBytes = 0L
                    while (true) {
                        val count = source.read(buffer)
                        if (count < 0) break
                        totalBytes += count
                        if (totalBytes > MAX_INCOMING_SHARE_BYTES) {
                            throw IllegalArgumentException("Shared files must be smaller than 15 MB.")
                        }
                        output.write(buffer, 0, count)
                    }
                }
            }
        } catch (error: Exception) {
            destination.delete()
            throw error
        }

        val type = when {
            mimeType.startsWith("image/") -> "image"
            mimeType.startsWith("video/") -> "video"
            mimeType.startsWith("audio/") -> "audio"
            else -> "file"
        }
        return mapOf(
            "type" to type,
            "path" to destination.absolutePath,
            "name" to safeName,
            "mimeType" to mimeType
        )
    }

    private fun resolveSharedDisplayName(uri: Uri): String? {
        if (uri.scheme == "file") return uri.lastPathSegment
        var cursor: Cursor? = null
        return try {
            cursor = contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null
            )
            if (cursor != null && cursor.moveToFirst()) {
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIndex >= 0) cursor.getString(nameIndex) else null
            } else null
        } catch (_: Exception) {
            null
        } finally {
            cursor?.close()
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingShareIntent(intent)
        handleCallNotificationIntent(intent)
        handleIncomingCallNotificationIntent(intent)
        val link = intent.dataString
        if (!link.isNullOrEmpty()) {
            val channel = deepLinkChannel
            if (channel != null) {
                channel.invokeMethod("onLink", link)
            } else {
                pendingDeepLink = link
            }
        }
    }

    private fun handleCallNotificationIntent(source: Intent?) {
        val notificationIntent = source ?: return
        when (notificationIntent.action) {
            ACTION_OPEN_CALL_DETAILS -> {
                if (callNotificationEventsReady) {
                    callPipChannel?.invokeMethod("onCallNotificationTap", null)
                } else {
                    pendingCallNotificationDetailsOpen = true
                }
            }
            ACTION_CALL_NOTIFICATION_ACTION -> {
                val actionId = notificationIntent
                    .getStringExtra(EXTRA_CALL_NOTIFICATION_ACTION)
                    ?.takeIf { it in setOf("call_toggle_mute", "call_toggle_speaker", "call_end") }
                    ?: return
                if (callNotificationEventsReady) {
                    callPipChannel?.invokeMethod("onCallNotificationAction", actionId)
                } else {
                    pendingCallNotificationActions.add(actionId)
                }
            }
        }
        // Do not replay a notification action if Android later recreates this
        // Activity with its last delivered Intent.
        if (notificationIntent.action == ACTION_OPEN_CALL_DETAILS ||
            notificationIntent.action == ACTION_CALL_NOTIFICATION_ACTION) {
            notificationIntent.action = null
            notificationIntent.removeExtra(EXTRA_OPEN_CALL_DETAILS)
            notificationIntent.removeExtra(EXTRA_CALL_NOTIFICATION_ACTION)
        }
    }

    private fun handleIncomingCallNotificationIntent(source: Intent?) {
        val notificationIntent = source ?: return
        if (notificationIntent.action != ACTION_INCOMING_CALL_NOTIFICATION) return
        val actionId = notificationIntent.getStringExtra(EXTRA_INCOMING_CALL_ACTION)
            ?.takeIf { it in setOf("incoming_call_open", "incoming_call_answer", "incoming_call_decline") }
            ?: return
        val payload = notificationIntent.getStringExtra(EXTRA_INCOMING_CALL_PAYLOAD).orEmpty()
        val event = mapOf("actionId" to actionId, "payload" to payload)
        if (incomingCallActionsReady) {
            incomingCallActionsChannel?.invokeMethod("onIncomingCallAction", event)
        } else {
            pendingIncomingCallActions.add(event)
        }
        // Prevent Android Activity recreation from replaying the same call action.
        notificationIntent.action = null
        notificationIntent.removeExtra(EXTRA_INCOMING_CALL_ACTION)
        notificationIntent.removeExtra(EXTRA_INCOMING_CALL_PAYLOAD)
    }

    private fun getCallAudioRoutes(audioManager: AudioManager): List<Map<String, Any>> {
        val routes = mutableListOf<Map<String, Any>>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val available = audioManager.availableCommunicationDevices
            val selectedId = audioManager.communicationDevice?.id
            for (device in available) {
                val bluetooth = device.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    device.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                val id = when (device.type) {
                    AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "earpiece"
                    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
                    else -> if (bluetooth) "bluetooth:${device.id}" else continue
                }
                routes.add(mapOf(
                    "id" to id,
                    "name" to if (bluetooth) (device.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Bluetooth") else if (id == "speaker") "Speaker" else "Phone",
                    "kind" to if (bluetooth) "bluetooth" else id,
                    "selected" to (selectedId == device.id)
                ))
            }
        } else {
            routes.add(mapOf("id" to "earpiece", "name" to "Phone", "kind" to "earpiece", "selected" to (!audioManager.isSpeakerphoneOn && !audioManager.isBluetoothScoOn)))
            routes.add(mapOf("id" to "speaker", "name" to "Speaker", "kind" to "speaker", "selected" to audioManager.isSpeakerphoneOn))
            @Suppress("DEPRECATION")
            val sco = audioManager.isBluetoothScoOn
            val bluetoothAvailable = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                .any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }
            if (bluetoothAvailable || sco) routes.add(mapOf("id" to "bluetooth:legacy", "name" to "Bluetooth headset", "kind" to "bluetooth", "selected" to sco))
        }
        return routes
    }

    private fun selectCallAudioRoute(audioManager: AudioManager, routeId: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val target = if (routeId.startsWith("bluetooth:")) {
                val deviceId = routeId.substringAfter(":").toIntOrNull() ?: return false
                audioManager.availableCommunicationDevices.firstOrNull { it.id == deviceId }
            } else {
                val type = if (routeId == "speaker") AudioDeviceInfo.TYPE_BUILTIN_SPEAKER else AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                audioManager.availableCommunicationDevices.firstOrNull { it.type == type }
            } ?: return false
            val changed = audioManager.setCommunicationDevice(target)
            publishCallAudioRoutes(audioManager)
            return changed
        }

        @Suppress("DEPRECATION")
        if (routeId.startsWith("bluetooth:")) {
            // SCO negotiation can take a moment; the receiver above marks it
            // active only after Android reports SCO_AUDIO_STATE_CONNECTED.
            audioManager.isSpeakerphoneOn = false
            audioManager.isBluetoothScoOn = false
            audioManager.startBluetoothSco()
        } else if (routeId == "speaker") {
            audioManager.stopBluetoothSco()
            audioManager.isBluetoothScoOn = false
            audioManager.isSpeakerphoneOn = true
        } else {
            audioManager.stopBluetoothSco()
            audioManager.isBluetoothScoOn = false
            audioManager.isSpeakerphoneOn = false
        }
        publishCallAudioRoutes(audioManager)
        return true
    }

    private fun publishCallAudioRoutes(audioManager: AudioManager) {
        runOnUiThread {
            audioRouteSink?.success(getCallAudioRoutes(audioManager))
        }
    }


    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (!callActive || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(9, 16))
                .build()
            enterPictureInPictureMode(params)
        } catch (_: IllegalStateException) {
            // PiP can be unavailable while the activity is transitioning.
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        callPipChannel?.invokeMethod(
            "onPipModeChanged",
            mapOf("isInPip" to isInPictureInPictureMode)
        )
    }
}
