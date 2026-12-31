import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide Message;
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    as fln;
import 'package:shared_preferences/shared_preferences.dart';
import 'message_encryption_service.dart';
import 'api_service.dart';
import 'backup_progress.dart';
import 'firebase_configuration.dart';
import 'notification_delivery_policy.dart';
import '../models/chat_models.dart';
import '../models/user_model.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'auth_service.dart';
import 'settings_service.dart';
import 'haptic_service.dart';
import 'socket_service.dart';
import 'friend_service.dart';
import 'notification_inbox_service.dart';
import '../screens/chats/chat_detail_screen.dart';
import '../screens/calls/calls_screen.dart';
import '../screens/calls/call_screen.dart';
import '../screens/calls/group_call_screen.dart';
import '../widgets/user_avatar.dart';
import '../widgets/in_app_notification_banner.dart';
import 'package:novyn_call_notifications/novyn_call_notifications.dart';
import 'package:novyn/widgets/novyn_icon.dart';

int _callNotificationId(String callId) {
  var hash = 0x811c9dc5;
  for (final unit in callId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash == 0 ? 1 : hash;
}

DateTime? _callExpiryFromData(Map<String, dynamic> data) {
  final raw = data['callExpiresAt']?.toString();
  final milliseconds = int.tryParse(raw ?? '');
  if (milliseconds == null || milliseconds <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(milliseconds);
}

bool _preferenceEnabled(SharedPreferences prefs, String key) =>
    prefs.getBool(key) ?? true;

bool _isQuietHoursActiveFromPrefs(SharedPreferences prefs, [DateTime? now]) {
  if (prefs.getBool('notification_quiet_hours_enabled') != true) return false;
  final start = prefs.getString('notification_quiet_hours_start') ?? '22:00';
  final end = prefs.getString('notification_quiet_hours_end') ?? '07:00';
  final pattern = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
  if (!pattern.hasMatch(start) || !pattern.hasMatch(end) || start == end) {
    return false;
  }
  int minutes(String value) {
    final parts = value.split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }
  final offset = prefs.getInt('notification_quiet_hours_offset') ??
      (now ?? DateTime.now()).timeZoneOffset.inMinutes;
  final local = (now ?? DateTime.now()).toUtc().add(Duration(minutes: offset));
  final current = local.hour * 60 + local.minute;
  final from = minutes(start);
  final until = minutes(end);
  return from < until
      ? current >= from && current < until
      : current >= from || current < until;
}

bool _canDisplayNotification(
  SharedPreferences prefs,
  String type, {
  bool isGroup = false,
  bool mentionOrReply = false,
  bool forPush = true,
}) {
  if (!(prefs.getBool('notifications_on') ?? true)) return false;
  switch (type) {
    case 'message':
      if (mentionOrReply) {
        if (!_preferenceEnabled(prefs, 'notification_mentions_replies')) return false;
      } else if (isGroup) {
        if (!_preferenceEnabled(prefs, 'notification_group_messages')) return false;
      } else if (!_preferenceEnabled(prefs, 'notification_direct_messages')) {
        return false;
      }
      break;
    case 'friend_request':
    case 'friend_request_declined':
      if (!_preferenceEnabled(prefs, 'notification_friend_requests')) return false;
      break;
    case 'friend_request_accepted':
      if (!_preferenceEnabled(prefs, 'notification_friend_request_accepted')) return false;
      break;
    case 'group_invite':
      if (!_preferenceEnabled(prefs, 'notification_group_invitations')) return false;
      break;
    case 'call':
      break; // Calls intentionally remain available during quiet hours.
    case 'game_invitation':
      if (!_preferenceEnabled(prefs, 'notification_game_invitations')) return false;
      break;
    case 'game_turn':
      // Game-turn alerts were removed from Novyn's notification experience.
      return false;
    case 'game_result':
      if (!_preferenceEnabled(prefs, 'notification_game_results')) return false;
      break;
  }
  if (type != 'call' && _isQuietHoursActiveFromPrefs(prefs)) return false;
  return true;
}

String _notificationChannelVariant(
  String base,
  bool sound,
  bool vibration,
) => base + '_' + (sound ? 'sound' : 'silent') + '_' +
    (vibration ? 'vibrate' : 'no_vibrate');

// Top-level handler — must be a top-level function
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: FirebaseConfiguration.options);
  ui.DartPluginRegistrant.ensureInitialized();
  final data = message.data;
  await NotificationInboxService.recordPush(data);
  // FCM automatically posts notification-payload messages while Android is
  // backgrounded. Let the OS own those alerts; posting them again through
  // flutter_local_notifications creates two tray entries for one message.
  // Keep the local renderer for data-only pushes (including legacy encrypted DMs).
  if (!shouldRenderLocalBackgroundNotification(
    hasSystemNotification: message.notification != null,
  )) {
    debugPrint('[NovynNotifications] Skipped local rendering; FCM already owns the system alert.');
    return;
  }
  if (data['type'] == 'call') {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final callStatus = data['callStatus']?.toString() ?? 'missed';
    final recipient = data['recipient']?.toString().trim().toLowerCase() ?? '';
    final notificationAccount =
        (prefs.getString('novyn_notification_account') ?? '')
            .trim()
            .toLowerCase();
    if (recipient.isNotEmpty && recipient != notificationAccount) {
      debugPrint(
          '[NovynNotifications] Ignored call alert for another account.');
      return;
    }
    final alertCaller = data['chat']?.toString().trim().toLowerCase() ?? '';
    if (callStatus == 'missed' &&
        notificationAccount.isNotEmpty &&
        alertCaller == notificationAccount) {
      debugPrint(
          '[NovynNotifications] Ignored a missed-call alert for the caller account.');
      return;
    }
    final isIncoming = callStatus == 'incoming';
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
      iOS: DarwinInitializationSettings(),
    ));
    final caller = data['chat']?.toString() ?? 'Novyn contact';
    final callId = data['callId']?.toString() ?? '';
    final callExpiresAt = _callExpiryFromData(data);
    if (callStatus == 'ended') {
      if (callId.isNotEmpty) {
        await plugin.cancel(_callNotificationId(callId));
        if (Platform.isAndroid) {
          await NovynCallNotifications.cancelIncomingCall(_callNotificationId(callId));
        }
      }
      return;
    }
    if (isIncoming && callExpiresAt != null &&
        !callExpiresAt.isAfter(DateTime.now())) return;
    if (!(prefs.getBool('notifications_on') ?? true)) return;
    final presenceMode =
        (prefs.getString('active_smart_presence_mode_v1') ?? 'online')
            .toLowerCase();
    if (presenceMode == 'busy' || presenceMode == 'invisible') return;
    final dndEnabled = prefs.getBool('do_not_disturb_enabled') ?? false;
    final favoriteIds = (prefs.getStringList('favorite_chat_ids') ?? [])
        .map((value) => value.toLowerCase())
        .toSet();
    if (dndEnabled && !favoriteIds.contains(caller.trim().toLowerCase()))
      return;
    final isVideo = data['isVideo']?.toString() == '1' ||
        data['isVideo']?.toString().toLowerCase() == 'true';
    if (!_preferenceEnabled(
      prefs,
      isIncoming
          ? (isVideo ? 'notification_video_calls' : 'notification_voice_calls')
          : 'notification_missed_calls',
    )) return;
    final sound = _preferenceEnabled(prefs, 'notification_sound_enabled');
    final vibration = _preferenceEnabled(prefs, 'notification_vibration_enabled');
    final channelId = _notificationChannelVariant(
      isIncoming ? 'novyn_incoming_calls' : 'novyn_calls',
      sound,
      vibration,
    );
    final androidPlugin = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(AndroidNotificationChannel(
      channelId,
      isIncoming ? 'Incoming calls' : 'Missed calls',
      description: 'Voice and video call alerts',
      importance: Importance.max,
      playSound: sound,
      enableVibration: vibration,
    ));
    final incomingTimeoutMs = callExpiresAt == null
        ? 45000
        : callExpiresAt.difference(DateTime.now()).inMilliseconds.clamp(1, 45000).toInt();
    if (isIncoming && Platform.isAndroid) {
      await NotificationService.showIncomingCallSystemNotification(
        data: data,
        caller: caller,
        callId: callId,
        isVideo: isVideo,
        channelId: channelId,
        playSound: sound,
        vibrate: vibration,
        timeoutAfterMs: incomingTimeoutMs,
        expiresAt: callExpiresAt,
      );
      return;
    }
    final title = data['title']?.toString() ??
        (isIncoming
            ? (isVideo ? 'Incoming video call' : 'Incoming voice call')
            : 'Missed call');
    final body = data['body']?.toString() ??
        (isIncoming ? caller + ' is calling you' : 'You missed a call from ' + caller);
    await plugin.show(
        _callNotificationId(callId),
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
              channelId,
              isIncoming ? 'Incoming calls' : 'Missed calls',
              channelDescription: 'Voice and video call alerts',
              importance: Importance.max,
              priority: Priority.max,
              category: isIncoming
                  ? AndroidNotificationCategory.call
                  : AndroidNotificationCategory.missedCall,
              fullScreenIntent: isIncoming,
              ongoing: isIncoming,
              autoCancel: !isIncoming,
              timeoutAfter: isIncoming ? incomingTimeoutMs : null,
              playSound: sound,
              enableVibration: vibration,
              icon: '@drawable/novyn_heart_icon'),
          iOS: DarwinNotificationDetails(
              presentAlert: true, presentBadge: true, presentSound: sound),
        ),
        payload: data['groupCall']?.toString().toLowerCase() == 'true'
            ? 'groupcall:' + callId + '|' +
                (data['groupCallId']?.toString() ?? '') + '|' + caller + '|' +
                (isVideo ? '1' : '0') + '|' +
                (callExpiresAt?.millisecondsSinceEpoch.toString() ?? '')
            : 'call:' + callId + '|' + caller + '|' +
                (isVideo ? '1' : '0') + '|' +
                (callExpiresAt?.millisecondsSinceEpoch.toString() ?? ''));
    return;
  }
  final notificationType = data['type']?.toString() ?? '';
  if (notificationType == 'friend_request' ||
      notificationType == 'friend_request_accepted' ||
      notificationType == 'friend_request_declined' ||
      notificationType == 'group_invite') {
    await NotificationService.showSocialNotification(data);
    return;
  }
  if (notificationType == 'game_invitation' ||
      notificationType == 'game_result') {
    await NotificationService.showGameNotification(data);
    return;
  }
  if (notificationType != 'message') return;

  final prefs = await SharedPreferences.getInstance();
  // Background FCM runs in its own isolate; refresh the plugin cache before
  // reading account and preview preferences written by the foreground isolate.
  await prefs.reload();
  // FCM retries or duplicate server transports can repeat a message. Persist a
  // short message-ID dedupe window so only one local notification is posted.
  final backgroundMessageId =
      (data['messageId']?.toString().trim().isNotEmpty == true)
          ? data['messageId'].toString().trim()
          : (message.messageId?.trim() ?? '');
  if (backgroundMessageId.isNotEmpty) {
    final dedupeKey = 'novyn_notif_seen_$backgroundMessageId';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final seenAt = prefs.getInt(dedupeKey) ?? 0;
    if (seenAt > 0 && nowMs - seenAt < 60000) {
      debugPrint('[NovynNotifications] Suppressed duplicate background message.');
      return;
    }
    await prefs.setInt(dedupeKey, nowMs);
  }
  final notificationsEnabled = prefs.getBool('notifications_on') ?? true;
  final presenceMode =
      (prefs.getString('active_smart_presence_mode_v1') ?? 'online')
          .toLowerCase();
  if (!notificationsEnabled ||
      presenceMode == 'busy' ||
      presenceMode == 'invisible') return;
  final isGroup = data['kind'] == 'group';
  final mentionOrReply = data['mentionOrReply']?.toString() == '1' ||
      data['mentionOrReply']?.toString().toLowerCase() == 'true';
  if (!_canDisplayNotification(
    prefs,
    notificationType,
    isGroup: isGroup,
    mentionOrReply: mentionOrReply,
  )) return;
  // Resolve and validate the recipient account before reading account-scoped
  // archive preferences or attempting E2EE decryption.
  final storedNotificationAccount =
      (prefs.getString('novyn_notification_account') ?? '').trim().toLowerCase();
  final pushRecipient = data['recipient']?.toString().trim().toLowerCase() ?? '';
  if (storedNotificationAccount.isNotEmpty &&
      pushRecipient.isNotEmpty &&
      storedNotificationAccount != pushRecipient) {
    debugPrint(
        '[NovynNotifications] Ignored message push for a different signed-in account.');
    return;
  }
  // The recipient in the signed FCM payload is bound to this registered device
  // token. Use it only when the local account marker is absent.
  final notificationAccount = storedNotificationAccount.isNotEmpty
      ? storedNotificationAccount
      : pushRecipient;
  if (notificationAccount.isNotEmpty && storedNotificationAccount.isEmpty) {
    await prefs.setString('novyn_notification_account', notificationAccount);
  }

  // Keep honoring explicit silent pushes and account-scoped chat preferences.
  final sender = (data['chat'] ?? '').toString().trim();
  final archivedChats =
      (prefs.getStringList('novyn_archived_$notificationAccount') ?? [])
          .map((value) => value.trim().toLowerCase())
          .toSet();
  if (archivedChats.contains(sender.toLowerCase())) return;
  if (prefs.getBool('novyn_mute_${sender.toLowerCase()}') == true) return;
  final dndEnabled = prefs.getBool('do_not_disturb_enabled') ?? false;
  final favoriteIds = (prefs.getStringList('favorite_chat_ids') ?? [])
      .map((value) => value.toLowerCase())
      .toSet();
  if (dndEnabled && !favoriteIds.contains(sender.toLowerCase())) return;
  if (data['silent']?.toString().toLowerCase() == 'true' ||
      data['silent']?.toString() == '1') {
    debugPrint(
        '[NovynNotifications] Message alert suppressed by a silent push.');
    return;
  }

  // Respect both the locally persisted preference and the server-side value
  // carried with encrypted pushes; either can disable previews.
  final previewEnabled = (prefs.getBool('message_preview') ?? true) &&
      prefs.getBool('app_lock_enabled') != true &&
      data['previewEnabled']?.toString() != '0';
  final hideContent = prefs.getBool('hide_notification_content') ?? false;
  if (sender.isEmpty) {
    debugPrint(
        '[NovynNotifications] Background message has no sender chat id.');
    return;
  }

  var body = isGroup ? 'New group message' : 'You have a new message';
  if (previewEnabled && !hideContent) {
    // Plaintext Flutter messages carry a safe preview in the FCM data payload.
    // Older encrypted messages still use the legacy local decryption path below.
    final plaintextPreview = data['body']?.toString().trim() ?? '';
    if (plaintextPreview.isNotEmpty &&
        plaintextPreview != 'You have a new message' &&
        plaintextPreview != 'New message') {
      body = plaintextPreview;
    }
  }
  if (previewEnabled && !hideContent && notificationAccount.isNotEmpty && !isGroup) {
    final ciphertext = data['ciphertext']?.toString() ?? '';
    final iv = data['iv']?.toString() ?? '';
    final peerKey = data['senderPublicKey']?.toString() ?? '';
    if (ciphertext.isNotEmpty && iv.isNotEmpty && peerKey.isNotEmpty) {
      try {
        final encrypted = Message(
          id: data['messageId']?.toString() ?? 'notification',
          text: '🔒 Encrypted message',
          isFromMe: false,
          chatId: sender,
          senderId: sender,
          isEncrypted: true,
          ciphertext: ciphertext,
          iv: iv,
        );
        final encryption = MessageEncryptionService();
        Message decrypted;
        // Android may schedule the FCM isolate while the app process is gone.
        // Give the keystore-backed identity a short bounded warm-up window.
        final retryDelays = <int>[350, 700, 1200];
        Object? lastDecryptError;
        while (true) {
          try {
            decrypted = await encryption.decryptForNotification(
              encrypted,
              notificationAccount,
              peerKey,
            );
            lastDecryptError = null;
            break;
          } catch (error) {
            lastDecryptError = error;
            if (retryDelays.isEmpty) rethrow;
            final delay = retryDelays.first;
            retryDelays.removeAt(0);
            await Future<void>.delayed(Duration(milliseconds: delay));
          }
        }
        if (!decrypted.needsMessageKey &&
            decrypted.text != '🔒 Encrypted message' &&
            decrypted.text.trim().isNotEmpty) {
          body = decrypted.text.trim();
          await prefs.remove('novyn_notification_preview_last_failure');
          debugPrint(
              '[NovynNotifications] Background E2EE preview decrypted locally.');
        } else {
          throw lastDecryptError ??
              StateError('Background E2EE preview remained encrypted.');
        }
      } catch (error) {
        final failureCode = error is StateError
            ? 'local_identity_or_conversation_key_unavailable'
            : error is FormatException
                ? 'invalid_encryption_envelope'
                : error.runtimeType.toString();
        await prefs.setString(
          'novyn_notification_preview_last_failure',
          failureCode,
        );
        await prefs.setInt(
          'novyn_notification_preview_last_failure_at',
          DateTime.now().millisecondsSinceEpoch,
        );
        debugPrint(
          '[NovynNotifications] Background E2EE preview could not be decrypted '
          'locally ($failureCode). The notification remains private.');
        // Never expose ciphertext or server-side plaintext as a fallback.
      }
    } else {
      debugPrint(
          '[NovynNotifications] Encrypted push is missing preview key material (ciphertext: ${ciphertext.isNotEmpty}, iv: ${iv.isNotEmpty}, sender key: ${peerKey.isNotEmpty}, account: ${notificationAccount.isNotEmpty}).');
    }
  } else {
    debugPrint(
        '[NovynNotifications] Message preview is disabled or content is hidden.');
  }

  await NotificationInboxService.recordPush({...data, 'body': body});

  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(const InitializationSettings(
    android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
    iOS: DarwinInitializationSettings(),
  ));
  final sound = _preferenceEnabled(prefs, 'notification_sound_enabled');
  final vibration = _preferenceEnabled(prefs, 'notification_vibration_enabled');
  final channelId = _notificationChannelVariant('novyn_messages', sound, vibration);
  final channel = AndroidNotificationChannel(
    channelId,
    isGroup ? 'Group messages' : 'Direct messages',
    description: 'New messages from your Novyn conversations',
    importance: Importance.max,
    playSound: sound,
    enableVibration: vibration,
  );
  await plugin
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(channel);
  final timestamp = DateTime.now();
  final senderPerson = fln.Person(name: sender, key: sender);
  final mePerson = fln.Person(name: 'You', key: notificationAccount);
  await plugin.show(
    DateTime.now().millisecondsSinceEpoch ~/ 1000,
    sender,
    body,
    NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        isGroup ? 'Group messages' : 'Direct messages',
        channelDescription: 'New messages from your Novyn conversations',
        importance: Importance.max,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        styleInformation: fln.MessagingStyleInformation(
          mePerson,
          messages: [fln.Message(body, timestamp, senderPerson)],
          groupConversation: isGroup,
        ),
        playSound: sound,
        enableVibration: vibration,
        icon: '@drawable/novyn_heart_icon',
        ticker: '$sender: $body',
        onlyAlertOnce: false,
        autoCancel: true,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: sound,
      ),
    ),
    payload: isGroup ? 'group:$sender' : sender,
  );
}

class NotificationService {
  static final FirebaseMessaging _fcm = FirebaseMessaging.instance;
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  static const MethodChannel _incomingCallActionsChannel =
      MethodChannel('com.example.novyn/incoming_call_actions');
  static const String _messageChannelId = 'novyn_messages';
  static const String _messageChannelName = 'Messages';
  static bool _localNotificationsReady = false;
  static final Map<int, Timer> _callReminderTimers = {};
  static OverlayEntry? _inAppBannerEntry;
  static Timer? _inAppBannerTimer;
  // Deduplicate socket-driven banners/system alerts in the foreground when
  // the server or transport briefly repeats the same sender+content event.
  static final Map<String, DateTime> _recentForegroundMessages = <String, DateTime>{};
  // A socket retry can repeat the same move packet; buzz once per game update.
  static final Set<String> _recentGameTurnHapticKeys = <String>{};
  static bool _isDuplicateForegroundMessage(String sender, String body) {
    final key = sender.trim().toLowerCase() + '|' + body.trim();
    final now = DateTime.now();
    final previous = _recentForegroundMessages[key];
    _recentForegroundMessages.removeWhere(
      (_, value) => now.difference(value) > const Duration(seconds: 5),
    );
    if (previous != null && now.difference(previous) < const Duration(seconds: 3)) {
      return true;
    }
    _recentForegroundMessages[key] = now;
    return false;
  }
  static AuthService? _presenceAuth;
  static SettingsService? _settings;
  static SocketService? _socket;
  static String? _activeUsername;
  static String? _lastRegisteredToken;
  static String? _lastSyncedPreferences;
  static String? _preferencesLoadedForUser;
  static bool _syncingPreferences = false;
  static bool _syncingDeviceToken = false;
  static int _preferenceRetryCount = 0;
  static int _tokenRetryCount = 0;
  static StreamSubscription<String>? _tokenRefreshSubscription;
  static StreamSubscription<RemoteMessage>? _foregroundSubscription;
  static StreamSubscription<RemoteMessage>? _openedSubscription;
  static bool? _lastAlertsEnabled;
  static bool? _lastSoundEnabled;
  static ValueChanged<String>? _activeCallActionHandler;
  static ValueChanged<String>? _socialNotificationTapHandler;
  static VoidCallback? _groupNotificationTapHandler;
  static final Set<String> _archivedChatNotificationIds = <String>{};
  static const int _activeCallNotificationId = 781204;
  static const int _appUpdateNotificationId = 781205;
  static const int _appUpdateDownloadNotificationId = 781206;
  static const int _backupProgressNotificationId = 781207;
  static VoidCallback? _backupCancelHandler;
  static ValueChanged<BuildContext>? _appUpdateTapHandler;

  /// Routes foreground socket calls straight to the Flutter call screen.
  /// Native Android CallStyle is only used while the app is backgrounded, so
  /// the OS full-screen notification and Flutter call UI are never stacked.
  static Future<void> handleIncomingCallFromSocket(
    Map<String, dynamic> data,
    BuildContext context,
  ) async {
    if (!context.mounted) return;
    final caller = (data['from'] ?? data['callerId'] ?? '').toString().trim();
    final callId = data['callId']?.toString().trim() ?? '';
    if (caller.isEmpty || callId.isEmpty) return;

    final isVideo = data['isVideo'] == true ||
        data['isVideo']?.toString() == '1' ||
        data['isVideo']?.toString().toLowerCase() == 'true';
    final expiresAt = _callExpiryFromData(data);

    if (WidgetsBinding.instance.lifecycleState ==
        AppLifecycleState.resumed) {
      await _openIncomingCall(
        caller,
        callId,
        isVideo,
        context,
        expiresAt: expiresAt?.millisecondsSinceEpoch,
      );
      return;
    }

    await showIncomingCallSystemNotificationFromSocket(data);
  }

  /// Posts an incoming call using Android's native CallStyle notification.
  /// The caller avatar is hydrated after the alert is visible, so image loading
  /// never delays the ringing notification itself.
  /// Shows the standard Android CallStyle notification for backgrounded
  /// socket-delivered calls. Foreground calls use the Flutter CallScreen.
  static Future<void> showIncomingCallSystemNotificationFromSocket(
    Map<String, dynamic> data,
  ) async {
    final caller = (data['from'] ?? data['callerId'] ?? '').toString().trim();
    final callId = data['callId']?.toString().trim() ?? '';
    if (caller.isEmpty || callId.isEmpty) return;

    final settings = _settings;
    if (!(settings?.notificationsOn ?? false)) return;
    final presenceMode = _presenceAuth?.user?.presenceMode;
    if (presenceMode == 'busy' || presenceMode == 'invisible') return;
    if (settings?.doNotDisturbEnabled == true &&
        !settings!.favoriteChatIds
            .contains(caller.toLowerCase())) {
      return;
    }

    final isVideo = data['isVideo'] == true ||
        data['isVideo']?.toString() == '1' ||
        data['isVideo']?.toString().toLowerCase() == 'true';
    if (!(settings?.notificationPreference(
          isVideo ? 'videoCallsEnabled' : 'voiceCallsEnabled',
        ) ??
        true)) {
      return;
    }

    final expiresAt = _callExpiryFromData(data);
    if (expiresAt != null && !expiresAt.isAfter(DateTime.now())) return;

    final sound =
        settings?.notificationPreference('notificationSoundEnabled') ?? true;
    final vibration =
        settings?.notificationPreference('notificationVibrationEnabled') ??
            true;
    final channelId = _notificationChannelVariant(
      'novyn_incoming_calls',
      sound,
      vibration,
    );
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(AndroidNotificationChannel(
      channelId,
      'Incoming calls',
      description: 'Voice and video call alerts',
      importance: Importance.max,
      playSound: sound,
      enableVibration: vibration,
    ));

    final normalizedData = Map<String, dynamic>.from(data)
      ..['displayName'] = data['fromDisplayName'] ??
          data['displayName'] ??
          caller
      ..['avatarUrl'] = data['fromAvatarUrl'] ??
          data['avatarUrl'] ??
          '';
    final remainingMs = expiresAt == null
        ? 45000
        : expiresAt
            .difference(DateTime.now())
            .inMilliseconds
            .clamp(1, 45000)
            .toInt();

    await showIncomingCallSystemNotification(
      data: normalizedData,
      caller: caller,
      callId: callId,
      isVideo: isVideo,
      channelId: channelId,
      playSound: sound,
      vibrate: vibration,
      timeoutAfterMs: remainingMs,
      expiresAt: expiresAt,
    );
  }

  static Future<void> showIncomingCallSystemNotification({
    required Map<String, dynamic> data,
    required String caller,
    required String callId,
    required bool isVideo,
    required String channelId,
    required bool playSound,
    required bool vibrate,
    required int timeoutAfterMs,
    DateTime? expiresAt,
  }) async {
    if (callId.trim().isEmpty) return;
    final isGroup = data['groupCall'] == true ||
        data['groupCall']?.toString().toLowerCase() == 'true';
    final displayName = (data['displayName'] ??
            data['invitedByDisplayName'] ??
            data['title'] ??
            caller)
        .toString()
        .trim();
    final callerName = displayName.isEmpty ? caller : displayName;
    final expiry = expiresAt?.millisecondsSinceEpoch;
    final payload = isGroup
        ? 'groupcall:$callId|'
            '${data['groupCallId']?.toString() ?? ''}|'
            '${data['invitedBy']?.toString() ?? caller}|'
            '${isVideo ? '1' : '0'}|'
            '${expiry?.toString() ?? ''}'
        : 'call:$callId|$caller|${isVideo ? '1' : '0'}|'
            '${expiry?.toString() ?? ''}';
    final id = _callNotificationId(callId);
    final avatarUrl = data['avatarUrl']?.toString().trim() ?? '';

    await NovynCallNotifications.showIncomingCall(
      id: id,
      callId: callId,
      callerName: callerName,
      isVideo: isVideo,
      payload: payload,
      channelId: channelId,
      channelName: 'Incoming calls',
      playSound: playSound,
      vibrate: vibrate,
      timeoutAfterMs: timeoutAfterMs,
    );

    if (avatarUrl.isNotEmpty) {
      unawaited(_refreshIncomingCallAvatar(
        id: id,
        callId: callId,
        callerName: callerName,
        isVideo: isVideo,
        payload: payload,
        channelId: channelId,
        playSound: playSound,
        vibrate: vibrate,
        timeoutAfterMs: timeoutAfterMs,
        avatarUrl: avatarUrl,
        expiresAt: expiresAt,
      ));
    }
  }

  static Future<void> _refreshIncomingCallAvatar({
    required int id,
    required String callId,
    required String callerName,
    required bool isVideo,
    required String payload,
    required String channelId,
    required bool playSound,
    required bool vibrate,
    required int timeoutAfterMs,
    required String avatarUrl,
    DateTime? expiresAt,
  }) async {
    try {
      final bytes = await ApiService.downloadMediaBytes(avatarUrl)
          .timeout(const Duration(seconds: 5));
      if (expiresAt != null && !expiresAt.isAfter(DateTime.now())) return;
      await NovynCallNotifications.showIncomingCall(
        id: id,
        callId: callId,
        callerName: callerName,
        isVideo: isVideo,
        payload: payload,
        channelId: channelId,
        channelName: 'Incoming calls',
        playSound: playSound,
        vibrate: vibrate,
        timeoutAfterMs: timeoutAfterMs,
        avatarBytes: bytes,
      );
    } catch (error) {
      debugPrint('[NovynCalls] Could not load caller avatar for notification: $error');
    }
  }

  static void setSocialNotificationTapHandler(ValueChanged<String>? handler) {
    _socialNotificationTapHandler = handler;
  }

  static void setGroupNotificationTapHandler(VoidCallback? handler) {
    _groupNotificationTapHandler = handler;
  }

  static void setChatArchivedForNotifications(String chatId, bool archived) {
    final normalizedChatId = chatId.trim().toLowerCase();
    if (normalizedChatId.isEmpty) return;
    if (archived) {
      _archivedChatNotificationIds.add(normalizedChatId);
    } else {
      _archivedChatNotificationIds.remove(normalizedChatId);
    }
    unawaited(_persistArchivedChatsForNotifications());
  }

  static Future<void> _persistArchivedChatsForNotifications() async {
    final account = (_presenceAuth?.user?.username ?? _activeUsername ?? '')
        .trim()
        .toLowerCase();
    if (account.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'novyn_archived_$account',
      _archivedChatNotificationIds.toList()..sort(),
    );
  }

  static void _handleSocialTap(String type) {
    if (type == 'group_invite') {
      _groupNotificationTapHandler?.call();
    } else {
      _socialNotificationTapHandler?.call(type);
    }
  }

  static void _presentInAppNotification(
    BuildContext context, {
    required Widget Function(VoidCallback dismiss) builder,
    Duration duration = const Duration(seconds: 4),
    bool persistent = false,
  }) {
    if (!context.mounted) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    _inAppBannerTimer?.cancel();
    _inAppBannerEntry?.remove();
    late final OverlayEntry entry;
    void dismiss() {
      _inAppBannerTimer?.cancel();
      if (identical(_inAppBannerEntry, entry)) {
        entry.remove();
        _inAppBannerEntry = null;
      }
    }

    entry = OverlayEntry(
      builder: (overlayContext) {
        final topInset = MediaQuery.paddingOf(overlayContext).top;
        return Positioned(
          top: topInset + 8,
          left: 12,
          right: 12,
          child: SafeArea(
            top: false,
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: TweenAnimationBuilder<Offset>(
                  tween: Tween<Offset>(
                    begin: const Offset(0, -1.08),
                    end: Offset.zero,
                  ),
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  builder: (context, offset, child) => FractionalTranslation(
                    translation: offset,
                    child: child,
                  ),
                  child: builder(dismiss),
                ),
              ),
            ),
          ),
        );
      },
    );
    _inAppBannerEntry = entry;
    overlay.insert(entry);
    if (!persistent) {
      _inAppBannerTimer = Timer(duration, dismiss);
    }
  }

  static Widget _notificationIcon(
    BuildContext context,
    IconData icon, {
    Color? tone,
  }) {
    final colors = Theme.of(context).colorScheme;
    final accent = tone ?? colors.primary;
    return Container(
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.withValues(
          alpha: Theme.of(context).brightness == Brightness.dark ? .20 : .11,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: NovynIcon(icon, color: accent, size: 22),
    );
  }

  static Future<void> showSocialNotification(
    Map<String, dynamic> data, {
    BuildContext? context,
  }) async {
    final type = data['type']?.toString() ?? '';
    const supportedTypes = <String>{
      'friend_request',
      'friend_request_accepted',
      'friend_request_declined',
      'group_invite',
    };
    if (!supportedTypes.contains(type)) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final account = (prefs.getString('novyn_notification_account') ?? '')
        .trim()
        .toLowerCase();
    final recipient = data['recipient']?.toString().trim().toLowerCase() ?? '';
    if (account.isEmpty || (recipient.isNotEmpty && recipient != account)) return;
    if (!_canDisplayNotification(prefs, type)) return;
    final sender = (data['from']?.toString() ?? data['chat']?.toString() ?? '')
        .trim().toLowerCase();
    final dndEnabled = prefs.getBool('do_not_disturb_enabled') ?? false;
    final favorites = (prefs.getStringList('favorite_chat_ids') ?? [])
        .map((value) => value.trim().toLowerCase())
        .toSet();
    if (dndEnabled && !favorites.contains(sender)) return;
    final presence = (prefs.getString('active_smart_presence_mode_v1') ?? 'online')
        .toLowerCase();
    if (presence == 'busy' || presence == 'invisible') return;

    if (context != null &&
        context.mounted &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      final profile = sender.isEmpty ? null : _socket?.contacts.findUser(sender);
      final name = profile?.name.trim().isNotEmpty == true
          ? profile!.name.trim()
          : (data['displayName']?.toString().trim().isNotEmpty == true
              ? data['displayName'].toString().trim()
              : (sender.isEmpty ? 'Novyn' : sender));
      final title = data['title']?.toString().trim().isNotEmpty == true
          ? data['title'].toString().trim()
          : switch (type) {
              'friend_request' => name,
              'friend_request_accepted' => 'Request accepted',
              'friend_request_declined' => 'Request declined',
              'group_invite' => 'Group invitation',
              _ => 'Novyn',
            };
      final body = data['body']?.toString().trim().isNotEmpty == true
          ? data['body'].toString().trim()
          : switch (type) {
              'friend_request' => 'sent you a friend request',
              'friend_request_accepted' => 'accepted your friend request',
              'friend_request_declined' => 'declined your friend request',
              'group_invite' => 'invited you to a group',
              _ => 'You have a new notification',
            };
      final mutualCount = data['mutualFriendsCount']?.toString();
      final groupMembers = data['membersCount']?.toString();
      final subtitle = type == 'friend_request' && mutualCount != null
          ? '$mutualCount mutual friends'
          : type == 'group_invite' && groupMembers != null
              ? '$groupMembers members'
              : null;
      final icon = switch (type) {
        'group_invite' => Icons.groups_rounded,
        'friend_request_accepted' => Icons.person_add_alt_1_rounded,
        'friend_request_declined' => Icons.person_remove_alt_1_rounded,
        _ => Icons.person_add_alt_1_rounded,
      };
      _presentInAppNotification(
        context,
        builder: (dismiss) {
          final leading = type == 'friend_request' && profile != null
              ? UserAvatar(
                  name: name,
                  photoUrl: profile.photoUrl,
                  radius: 21,
                )
              : _notificationIcon(
                  context,
                  icon,
                  tone: type == 'friend_request_declined'
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.primary,
                );
          final actions = <InAppNotificationAction>[];
          if (type == 'friend_request' && sender.isNotEmpty) {
            actions.add(InAppNotificationAction(
              label: 'Decline',
              destructive: true,
              onPressed: () {
                dismiss();
                unawaited(_respondToFriendRequest(context, sender, accept: false));
              },
            ));
            actions.add(InAppNotificationAction(
              label: 'Accept',
              primary: true,
              onPressed: () {
                dismiss();
                unawaited(_respondToFriendRequest(context, sender, accept: true));
              },
            ));
          } else if (type == 'friend_request_accepted') {
            actions.add(InAppNotificationAction(
              label: 'View contacts',
              primary: true,
              onPressed: () {
                dismiss();
                _handleSocialTap(type);
              },
            ));
          } else if (type == 'group_invite') {
            actions.add(InAppNotificationAction(
              label: 'Open chats',
              primary: true,
              onPressed: () {
                dismiss();
                _handleSocialTap(type);
              },
            ));
          }
          return InAppNotificationBanner(
            title: title,
            body: body,
            subtitle: subtitle,
            leading: leading,
            actions: actions,
            onDismiss: dismiss,
            onTap: type == 'friend_request_accepted' || type == 'group_invite'
                ? () {
                    dismiss();
                    _handleSocialTap(type);
                  }
                : null,
          );
        },
      );
      return;
    }

    final sound = _preferenceEnabled(prefs, 'notification_sound_enabled');
    final vibration = _preferenceEnabled(prefs, 'notification_vibration_enabled');
    final channelId = _notificationChannelVariant('novyn_social', sound, vibration);
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
      iOS: DarwinInitializationSettings(),
    ));
    final android = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(AndroidNotificationChannel(
      channelId,
      'Social notifications',
      description: 'Friend requests and group invitations',
      importance: Importance.high,
      playSound: sound,
      enableVibration: vibration,
    ));
    final eventId = data['eventId']?.toString() ??
        (type + ':' + (data['from']?.toString() ?? ''));
    await plugin.show(
      eventId.hashCode,
      data['title']?.toString() ?? 'Novyn',
      data['body']?.toString() ?? 'You have a new notification',
      NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          'Social notifications',
          channelDescription: 'Friend requests and group invitations',
          importance: Importance.high,
          priority: Priority.high,
          playSound: sound,
          enableVibration: vibration,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: sound,
        ),
      ),
      payload: 'social:' + type,
    );
  }

  static Future<void> _respondToFriendRequest(
    BuildContext context,
    String username, {
    required bool accept,
  }) async {
    try {
      final socket = context.read<SocketService>();
      if (accept) {
        await socket.acceptFriendRequest(username);
      } else {
        await socket.rejectFriendRequest(username);
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              accept
                  ? 'Could not accept friend request: $error'
                  : 'Could not decline friend request: $error',
            ),
          ),
        );
      }
    }
  }

  static Future<void> showGameNotification(
    Map<String, dynamic> data, {
    BuildContext? context,
  }) async {
    final type = data['type']?.toString() ?? '';
    if (!const {'game_invitation', 'game_result'}.contains(type)) return;
    if (type == 'game_invitation') {
      final expiresAt = int.tryParse(data['expiresAt']?.toString() ?? '');
      if (expiresAt != null &&
          expiresAt <= DateTime.now().millisecondsSinceEpoch) {
        return;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final account = (prefs.getString('novyn_notification_account') ?? '')
        .trim()
        .toLowerCase();
    final recipient = data['recipient']?.toString().trim().toLowerCase() ?? '';
    if (account.isEmpty || (recipient.isNotEmpty && recipient != account)) return;

    final isGroup = data['kind']?.toString() == 'group';
    if (!_canDisplayNotification(prefs, type, isGroup: isGroup)) return;
    final presence = (prefs.getString('active_smart_presence_mode_v1') ?? 'online')
        .toLowerCase();
    if (presence == 'busy' || presence == 'invisible') return;

    final chatId = data['chat']?.toString().trim() ?? '';
    if (chatId.isEmpty ||
        prefs.getBool('novyn_mute_' + chatId.toLowerCase()) == true) return;
    final dndEnabled = prefs.getBool('do_not_disturb_enabled') ?? false;
    final favorites = (prefs.getStringList('favorite_chat_ids') ?? [])
        .map((value) => value.toLowerCase()).toSet();
    if (dndEnabled && !favorites.contains(chatId.toLowerCase())) return;

    if (context != null &&
        context.mounted &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      final gameType = data['gameType']?.toString().toLowerCase() ?? '';
      final gameName = switch (gameType) {
        'tictactoe' || 'tic_tac_toe' => 'Tic-Tac-Toe',
        'rps' || 'rock_paper_scissors' => 'Rock Paper Scissors',
        'chess' => 'Chess',
        'rajamantri' => 'Raja Mantri',
        _ => 'Novyn game',
      };
      final sender = data['fromDisplayName']?.toString().trim().isNotEmpty == true
          ? data['fromDisplayName'].toString().trim()
          : data['from']?.toString().trim().isNotEmpty == true
              ? data['from'].toString().trim()
              : 'Your friend';
      final isInvitation = type == 'game_invitation';
      final title = data['title']?.toString().trim().isNotEmpty == true
          ? data['title'].toString().trim()
          : (isInvitation ? 'Game invitation' : 'Game complete');
      final body = data['body']?.toString().trim().isNotEmpty == true
          ? data['body'].toString().trim()
          : (isInvitation
              ? '$sender invited you to play $gameName'
              : 'Your $gameName match has finished');
      final xp = data['xp']?.toString() ?? data['xpEarned']?.toString();
      final subtitle = xp != null && xp.isNotEmpty ? '$gameName · +$xp XP' : gameName;
      _presentInAppNotification(
        context,
        builder: (dismiss) => InAppNotificationBanner(
          title: title,
          body: body,
          subtitle: subtitle,
          leading: _notificationIcon(
            context,
            isInvitation ? Icons.sports_esports_rounded : Icons.emoji_events_rounded,
            tone: isInvitation
                ? Theme.of(context).colorScheme.primary
                : const Color(0xFF0F9D78),
          ),
          actions: [
            InAppNotificationAction(
              label: isInvitation ? 'Open invite' : 'View result',
              primary: true,
              onPressed: () {
                dismiss();
                unawaited(_openChatFromNotification(
                  chatId,
                  context,
                  isGroup: isGroup,
                ));
              },
            ),
            InAppNotificationAction(
              label: 'Dismiss',
              onPressed: dismiss,
            ),
          ],
          onDismiss: dismiss,
          onTap: () {
            dismiss();
            unawaited(_openChatFromNotification(
              chatId,
              context,
              isGroup: isGroup,
            ));
          },
        ),
      );
      return;
    }

    final sound = _preferenceEnabled(prefs, 'notification_sound_enabled');
    final vibration = _preferenceEnabled(prefs, 'notification_vibration_enabled');
    final channelId = _notificationChannelVariant('novyn_games', sound, vibration);
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
      iOS: DarwinInitializationSettings(),
    ));
    final android = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(AndroidNotificationChannel(
      channelId,
      'Novyn Games',
      description: 'Game invitations and results',
      importance: Importance.high,
      playSound: sound,
      enableVibration: vibration,
    ));
    final eventId = data['eventId']?.toString() ??
        (type + ':' + (data['gameId']?.toString() ?? chatId));
    await plugin.show(
      eventId.hashCode,
      data['title']?.toString() ?? 'Novyn Games',
      data['body']?.toString() ?? 'You have a game notification',
      NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          'Novyn Games',
          channelDescription: 'Game invitations and results',
          importance: Importance.high,
          priority: Priority.high,
          playSound: sound,
          enableVibration: vibration,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: sound,
        ),
      ),
      payload: 'game:' + (isGroup ? 'group:' : 'friend:') + chatId,
    );
  }

  static void setAppUpdateTapHandler(ValueChanged<BuildContext>? handler) {
    _appUpdateTapHandler = handler;
  }

  static void setBackupCancelHandler(VoidCallback? handler) {
    _backupCancelHandler = handler;
  }

  static Future<void> showBackupProgress(BackupProgress progress) async {
    const channelId = 'novyn_backup_progress';
    if (!_localNotificationsReady) {
      await _localNotifications.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
          iOS: DarwinInitializationSettings(),
        ),
        onDidReceiveNotificationResponse: (response) {
          if (response.actionId == 'backup_cancel') {
            _backupCancelHandler?.call();
          }
        },
      );
      _localNotificationsReady = true;
    }
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(const AndroidNotificationChannel(
      channelId,
      'Backup progress',
      description: 'Progress and controls for encrypted Novyn backups',
      importance: Importance.low,
      playSound: false,
      enableVibration: false,
    ));

    final title = progress.cancelled
        ? 'Backup cancelled'
        : progress.failed
            ? 'Backup could not finish'
            : progress.completed
                ? 'Novyn backup complete'
                : 'Backing up Novyn · ${progress.percent}%';
    final body = progress.failed
        ? 'The backup could not be saved. Open Backup & restore to try again.'
        : progress.cancelled
            ? 'The backup was stopped. Your previous Drive backup remains available.'
            : progress.stage;
    await _localNotifications.show(
      _backupProgressNotificationId,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          'Backup progress',
          channelDescription: 'Progress and controls for encrypted Novyn backups',
          importance: progress.completed ? Importance.defaultImportance : Importance.low,
          priority: progress.completed ? Priority.defaultPriority : Priority.low,
          icon: '@drawable/novyn_heart_icon',
          showProgress: !progress.completed,
          maxProgress: 100,
          progress: progress.percent,
          onlyAlertOnce: true,
          ongoing: !progress.completed,
          autoCancel: progress.completed,
          playSound: false,
          enableVibration: false,
          actions: progress.completed
              ? const <AndroidNotificationAction>[]
              : const <AndroidNotificationAction>[
                  AndroidNotificationAction(
                    'backup_cancel',
                    'Cancel',
                    showsUserInterface: true,
                    cancelNotification: false,
                  ),
                ],
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: progress.completed,
          presentBadge: false,
          presentSound: false,
        ),
      ),
      payload: 'backup_progress',
    );
  }

  static Future<void> showAppUpdateAvailable({
    int? buildNumber,
    bool allowRepeat = false,
  }) async {
    if (!_localNotificationsReady) {
      await _localNotifications.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
          iOS: DarwinInitializationSettings(),
        ),
      );
    }
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        'novyn_app_updates',
        'App updates',
        description: 'Notifications when a new Novyn version is available',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      ),
    );
    final buildText = buildNumber == null ? '' : ' (build $buildNumber)';
    await _localNotifications.show(
      _appUpdateNotificationId,
      'A new Novyn version is available',
      'Novyn$buildText is ready. Tap to open About Novyn and check for updates.',
      NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_app_updates',
          'App updates',
          channelDescription:
              'Notifications when a new Novyn version is available',
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
          onlyAlertOnce: !allowRepeat,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: 'app_update',
    );
  }

  static Future<void> _ensureUpdateNotificationChannel() async {
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(const AndroidNotificationChannel(
      'novyn_app_updates',
      'App updates',
      description: 'Notifications for Novyn app updates and downloads',
      importance: Importance.high,
      playSound: true,
      enableVibration: true,
    ));
  }

  static String _formatUpdateBytes(int bytes) {
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static Future<void> showUpdateDownloadProgress({
    required int downloadedBytes,
    required int totalBytes,
    required double speedBytesPerSecond,
  }) async {
    await _ensureUpdateNotificationChannel();
    final percent = totalBytes <= 0
        ? 0
        : ((downloadedBytes / totalBytes) * 100).round().clamp(0, 100).toInt();
    final speed = speedBytesPerSecond >= 1024 * 1024
        ? '${(speedBytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s'
        : '${(speedBytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
    await _localNotifications.show(
      _appUpdateDownloadNotificationId,
      'Downloading Novyn update — $percent%',
      '${_formatUpdateBytes(downloadedBytes)} of ${_formatUpdateBytes(totalBytes)} · $speed',
      NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_app_updates',
          'App updates',
          channelDescription:
              'Notifications for Novyn app updates and downloads',
          importance: Importance.low,
          priority: Priority.low,
          icon: '@drawable/novyn_heart_icon',
          showProgress: true,
          maxProgress: 100,
          progress: percent,
          onlyAlertOnce: true,
          ongoing: true,
          autoCancel: false,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: false,
          presentSound: false,
        ),
      ),
      payload: 'app_update',
    );
  }

  static Future<void> showUpdateDownloadComplete() async {
    await _ensureUpdateNotificationChannel();
    await _localNotifications.show(
      _appUpdateDownloadNotificationId,
      'Novyn update downloaded',
      'Tap to open About Novyn and install the update.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_app_updates',
          'App updates',
          channelDescription:
              'Notifications for Novyn app updates and downloads',
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: 'app_update',
    );
  }

  static Future<void> showUpdateDownloadPaused({
    required int downloadedBytes,
    required int totalBytes,
    required String message,
  }) async {
    await _ensureUpdateNotificationChannel();
    await _localNotifications.show(
      _appUpdateDownloadNotificationId,
      'Novyn update download paused',
      '$message (${_formatUpdateBytes(downloadedBytes)} of ${_formatUpdateBytes(totalBytes)})',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_app_updates',
          'App updates',
          channelDescription:
              'Notifications for Novyn app updates and downloads',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: false,
          presentSound: false,
        ),
      ),
      payload: 'app_update',
    );
  }

  /// Registers the currently visible call screen as the owner of notification
  /// actions. The notification itself stays ongoing while the call is active.
  static void setActiveCallActionHandler(ValueChanged<String>? handler) {
    _activeCallActionHandler = handler;
  }

  static Future<void> clearIncomingCallNotification(String callId) async {
    if (callId.trim().isEmpty) return;
    final id = _callNotificationId(callId);
    try {
      await _localNotifications.cancel(id);
      if (Platform.isAndroid) {
        await NovynCallNotifications.cancelIncomingCall(id);
      }
    } catch (error) {
      debugPrint('[NovynCalls] Could not clear incoming notification: $error');
    }
  }

  /// Schedules a local reminder while the application process is alive.
  /// Force-stopping the app clears this in-process timer.
  static Future<void> scheduleCallReminder({
    required String caller,
    required Duration delay,
  }) async {
    if (delay <= Duration.zero) return;
    final id = DateTime.now().millisecondsSinceEpoch.remainder(2147483647);
    _callReminderTimers.remove(id)?.cancel();
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(const AndroidNotificationChannel(
      'novyn_call_reminders',
      'Call reminders',
      description: 'Reminders to return calls later',
      importance: Importance.high,
    ));
    _callReminderTimers[id] = Timer(delay, () async {
      _callReminderTimers.remove(id);
      try {
        await _localNotifications.show(
          id,
          'Call $caller back',
          'You asked Novyn to remind you to return this call.',
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'novyn_call_reminders',
              'Call reminders',
              channelDescription: 'Reminders to return calls later',
              importance: Importance.high,
              priority: Priority.high,
              icon: '@drawable/novyn_heart_icon',
            ),
            iOS: DarwinNotificationDetails(),
          ),
        );
      } catch (error) {
        debugPrint('[NovynCalls] Could not show call reminder: $error');
      }
    });
  }

  static Future<void> showActiveCallNotification({
    required String callId,
    required String caller,
    required bool isVideo,
    required bool muted,
    required bool speakerOn,
  }) async {
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(const AndroidNotificationChannel(
      'novyn_active_call',
      'Active calls',
      description: 'Controls for ongoing Novyn calls',
      importance: Importance.low,
      playSound: false,
      enableVibration: false,
    ));
    await _localNotifications.show(
      _activeCallNotificationId,
      isVideo ? 'Video call with $caller' : 'Voice call with $caller',
      'Tap an action to manage your call',
      NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_active_call',
          'Active calls',
          channelDescription: 'Controls for ongoing Novyn calls',
          importance: Importance.low,
          priority: Priority.low,
          category: AndroidNotificationCategory.call,
          ongoing: true,
          autoCancel: false,
          onlyAlertOnce: true,
          playSound: false,
          enableVibration: false,
          actions: <AndroidNotificationAction>[
            AndroidNotificationAction(
              'call_toggle_mute',
              muted ? 'Unmute' : 'Mute',
              showsUserInterface: true,
              cancelNotification: false,
            ),
            AndroidNotificationAction(
              'call_toggle_speaker',
              speakerOn ? 'Earpiece' : 'Speaker',
              showsUserInterface: true,
              cancelNotification: false,
            ),
            const AndroidNotificationAction(
              'call_end',
              'End call',
              showsUserInterface: true,
              cancelNotification: false,
            ),
          ],
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: false,
          presentBadge: false,
          presentSound: false,
        ),
      ),
      payload: 'active_call:$callId',
    );
  }

  static Future<void> clearActiveCallNotification() async {
    await _localNotifications.cancel(_activeCallNotificationId);
    _activeCallActionHandler = null;
  }

  static void _onSettingsChanged() {
    _syncPresentation();
    unawaited(_syncBackgroundPreviewPreferences());
    unawaited(_syncUserPreferences());
    unawaited(_syncDeviceToken());
  }

  static Future<void> _syncBackgroundPreviewPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final settings = _settings;
      if (settings == null) return;
      await prefs.setBool('notifications_on', settings.notificationsOn);
      await prefs.setBool('message_preview', settings.messagePreview);
      await prefs.setBool('app_lock_enabled', settings.appLockEnabled);
      await prefs.setBool(
          'hide_notification_content', settings.hideNotificationContent);
      await prefs.setBool(
          'do_not_disturb_enabled', settings.doNotDisturbEnabled);
      await prefs.setStringList('favorite_chat_ids', settings.favoriteChatIds);
      for (final entry in SettingsService.notificationPreferenceStorageKeys.entries) {
        await prefs.setBool(
          entry.value,
          settings.notificationPreference(entry.key),
        );
      }
      await prefs.setString('notification_game_turn_delivery', settings.gameTurnDelivery);
      await prefs.setString('notification_quiet_hours_start', settings.quietHoursStart);
      await prefs.setString('notification_quiet_hours_end', settings.quietHoursEnd);
      await prefs.setInt(
        'notification_quiet_hours_offset',
        DateTime.now().timeZoneOffset.inMinutes,
      );
      await prefs.setBool('group_notifications', settings.groupNotifications);
      await prefs.setString(
        'novyn_notification_account',
        (_presenceAuth?.user?.username ?? _activeUsername ?? '').trim().toLowerCase(),
      );
    } catch (_) {
      // The foreground preference store remains the source of truth.
    }
  }

  /// Reads the current operating-system notification permission.
  /// This does not display a prompt; the settings UI calls the request method
  /// only after the user explicitly turns Push notifications on.
  static Future<PermissionStatus> deviceNotificationPermissionStatus() async {
    final nativeStatus = await Permission.notification.status;
    if (nativeStatus.isGranted) return nativeStatus;

    // Firebase Messaging also reports the platform's effective authorization
    // state. Use it as a fallback for devices where permission_handler's
    // Android/iOS status mapping differs from the Firebase SDK result.
    final messagingSettings = await _fcm.getNotificationSettings();
    final authorization = messagingSettings.authorizationStatus;
    if (authorization == AuthorizationStatus.authorized ||
        authorization == AuthorizationStatus.provisional) {
      return PermissionStatus.granted;
    }
    return nativeStatus;
  }

  /// Requests the real OS permission only after the user explicitly enables
  /// Push notifications. Firebase Messaging handles Android 13+/iOS; the
  /// local-notifications and permission_handler requests act as native
  /// fallbacks so the prompt is not silently skipped on supported Androids.
  static Future<PermissionStatus> requestDeviceNotificationPermission() async {
    var status = await deviceNotificationPermissionStatus();
    if (status.isGranted) {
      await _enableForegroundPresentationAndSyncToken();
      return status;
    }

    NotificationSettings messagingSettings;
    if (Platform.isAndroid) {
      // Use one Android runtime permission request. The plugin invokes
      // ActivityCompat.requestPermissions for POST_NOTIFICATIONS on API 33+.
      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      messagingSettings = await _fcm.getNotificationSettings();
    } else {
      // Firebase Messaging owns the iOS notification authorization prompt.
      messagingSettings = await _fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
    }

    status = await Permission.notification.status;

    final authorization = messagingSettings.authorizationStatus;
    final firebaseGranted =
        authorization == AuthorizationStatus.authorized ||
        authorization == AuthorizationStatus.provisional;
    if (status.isGranted || firebaseGranted) {
      await _enableForegroundPresentationAndSyncToken();
      return PermissionStatus.granted;
    }
    return status;
  }

  static Future<void> _enableForegroundPresentationAndSyncToken() async {
    await _fcm.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );
    await _syncDeviceToken();
  }

  static Future<void> _initializeLocalNotifications(
      BuildContext context) async {
    await _localNotifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
        iOS: DarwinInitializationSettings(),
      ),
      onDidReceiveNotificationResponse: (response) {
        final actionId = response.actionId ?? '';
        if (actionId == 'backup_cancel') {
          _backupCancelHandler?.call();
          return;
        }
        if (actionId == 'incoming_call_open' ||
            actionId == 'incoming_call_answer' ||
            actionId == 'incoming_call_decline') {
          unawaited(_handleIncomingCallAction(
            actionId,
            response.payload,
            context,
          ));
          return;
        }
        if (actionId.startsWith('call_')) {
          _activeCallActionHandler?.call(actionId);
          return;
        }
        final payload = response.payload?.trim() ?? '';
        if (!context.mounted || payload.isEmpty) return;
        if (payload == 'app_update') {
          _appUpdateTapHandler?.call(context);
          return;
        }
        if (payload.startsWith('social:')) {
          _handleSocialTap(payload.substring('social:'.length));
          return;
        }
        if (payload.startsWith('game:') || payload.startsWith('group:')) {
          final parts = payload.split(':');
          final isGame = parts.first == 'game';
          final isGroup = isGame ? parts.length >= 3 && parts[1] == 'group' : true;
          final chatId = isGame
              ? (parts.length >= 3 ? parts.sublist(2).join(':') : '')
              : parts.sublist(1).join(':');
          if (chatId.isNotEmpty) {
            unawaited(_openChatFromNotification(chatId, context, isGroup: isGroup));
          }
          return;
        }
        if (payload.startsWith('call:')) {
          final parts = payload.substring(5).split('|');
          if (parts.length >= 3 && parts[0].isNotEmpty) {
            unawaited(_openIncomingCall(
              parts[1],
              parts[0],
              parts[2] == '1',
              context,
              expiresAt: parts.length > 3 ? int.tryParse(parts[3]) : null,
            ));
          } else {
            Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const CallsScreen()));
          }
        } else {
          unawaited(_openChatFromNotification(payload, context));
        }
      },
    );
    _incomingCallActionsChannel.setMethodCallHandler((call) async {
      if (call.method != 'onIncomingCallAction' || !context.mounted) return;
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : <String, dynamic>{};
      final actionId = args['actionId']?.toString() ?? '';
      final payload = args['payload']?.toString() ?? '';
      if (actionId.isNotEmpty && payload.isNotEmpty) {
        unawaited(_handleIncomingCallAction(actionId, payload, context));
      }
    });
    try {
      final pending = await _incomingCallActionsChannel
          .invokeMethod<List<dynamic>>('takePendingIncomingCallActions');
      for (final item in pending ?? const <dynamic>[]) {
        if (!context.mounted || item is! Map) continue;
        final args = Map<String, dynamic>.from(item);
        final actionId = args['actionId']?.toString() ?? '';
        final payload = args['payload']?.toString() ?? '';
        if (actionId.isNotEmpty && payload.isNotEmpty) {
          unawaited(_handleIncomingCallAction(actionId, payload, context));
        }
      }
    } on PlatformException catch (error) {
      debugPrint('[NovynCalls] Could not receive incoming notification actions: $error');
    } on MissingPluginException {
      // The native CallStyle bridge is Android-only.
    }
    if (_localNotificationsReady) return;
    const channel = AndroidNotificationChannel(
      _messageChannelId,
      _messageChannelName,
      description: 'New direct messages from your Novyn contacts',
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
    );
    final androidNotifications =
        _localNotifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidNotifications?.createNotificationChannel(channel);
    // FCM may display alert payloads directly from Android while the Dart
    // process is stopped. Pre-create every channel ID sent by the backend so
    // the OS never falls back to a low-importance default channel.
    for (final base in const [
      'novyn_messages',
      'novyn_social',
      'novyn_games',
      'novyn_app_updates',
    ]) {
      for (final sound in const [true, false]) {
        for (final vibration in const [true, false]) {
          final id = _notificationChannelVariant(base, sound, vibration);
          final name = base == 'novyn_messages'
              ? 'Messages'
              : base == 'novyn_social'
                  ? 'Social notifications'
                  : base == 'novyn_games'
                      ? 'Novyn Games'
                      : 'App updates';
          await androidNotifications?.createNotificationChannel(
            AndroidNotificationChannel(
              id,
              name,
              description: 'Novyn notifications',
              importance: Importance.max,
              playSound: sound,
              enableVibration: vibration,
            ),
          );
        }
      }
    }
    await androidNotifications?.createNotificationChannel(
      const AndroidNotificationChannel(
        'novyn_incoming_calls',
        'Incoming calls',
        description: 'Incoming voice and video calls',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
      ),
    );
    await androidNotifications?.createNotificationChannel(
      const AndroidNotificationChannel(
        'novyn_calls',
        'Missed calls',
        description: 'Missed voice and video calls',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
      ),
    );
    // Clear legacy incoming-call alerts created before the 45-second timeout
    // existed. Keep missed-call and message notifications untouched.
    try {
      final active = await _localNotifications.getActiveNotifications();
      for (final notification in active) {
        if (notification.channelId == 'novyn_incoming_calls' &&
            notification.id != null) {
          await _localNotifications.cancel(notification.id!);
        }
      }
    } catch (error) {
      debugPrint('[NovynCalls] Could not clean legacy call alerts: $error');
    }
    _localNotificationsReady = true;
  }

  static Future<void> showInAppMessage(
    String username,
    String messageBody,
    BuildContext context, {
    bool isGroup = false,
    bool mentionOrReply = false,
    String notificationType = 'message',
    String? titleOverride,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.reload();
    if (_isDuplicateForegroundMessage(username, messageBody)) {
      debugPrint('[NovynNotifications] Suppressed duplicate foreground banner.');
      return;
    }
    final chatKey = username.trim().toLowerCase();
    if (!_canDisplayNotification(
      preferences,
      notificationType,
      isGroup: isGroup,
      mentionOrReply: mentionOrReply,
      forPush: false,
    ) || preferences.getBool('novyn_mute_' + chatKey) == true) return;
    final navigationContext = context;
    final settings = _settings;
    if (!context.mounted ||
        settings == null ||
        !settings.notificationsOn ||
        _archivedChatNotificationIds.contains(chatKey) ||
        (settings.doNotDisturbEnabled &&
            !settings.favoriteChatIds.contains(chatKey)) ||
        (_presenceAuth?.user?.presenceMode == 'busy' ||
            _presenceAuth?.user?.presenceMode == 'invisible')) {
      return;
    }

    final preview = settings.messagePreview && !settings.hideNotificationContent
        ? messageBody.trim()
        : (isGroup ? 'New group message' : 'You have a new message');
    final senderProfile = isGroup ? null : _socket?.contacts.findUser(username);
    String? groupTitle;
    if (isGroup) {
      for (final conversation in _socket?.conversations ?? const []) {
        if (conversation.isGroup &&
            conversation.chatId.toLowerCase() == chatKey) {
          groupTitle = conversation.peer.name.trim();
          break;
        }
      }
    }
    final title = titleOverride ?? (isGroup
        ? (groupTitle?.isNotEmpty == true ? groupTitle! : 'Group message')
        : (senderProfile?.name.trim().isNotEmpty == true
            ? senderProfile!.name.trim()
            : username));

    _presentInAppNotification(
      context,
      builder: (dismiss) => InAppNotificationBanner(
        title: title,
        body: preview.isEmpty ? 'New message' : preview,
        leading: isGroup
            ? _notificationIcon(context, Icons.groups_rounded)
            : UserAvatar(
                name: title,
                photoUrl: senderProfile?.photoUrl ?? '',
                radius: 21,
              ),
        actions: [
          InAppNotificationAction(
            label: 'Open chat',
            primary: true,
            onPressed: () {
              dismiss();
              if (navigationContext.mounted) {
                unawaited(_openChatFromNotification(
                  username,
                  navigationContext,
                  isGroup: isGroup,
                ));
              }
            },
          ),
        ],
        onTap: () {
          dismiss();
          if (navigationContext.mounted) {
            unawaited(_openChatFromNotification(
              username,
              navigationContext,
              isGroup: isGroup,
            ));
          }
        },
        onDismiss: dismiss,
      ),
    );
  }

  static void _onSocketChanged() {
    unawaited(_syncUserPreferences());
    unawaited(_syncDeviceToken());
  }

  static Future<void> syncDeviceTokenIfPermitted() => _syncDeviceToken();

  static Future<void> _syncDeviceToken() async {
    final socket = _socket;
    if (socket == null ||
        !socket.isConnected ||
        !socket.isAuthenticated ||
        _activeUsername == null ||
        !(_settings?.notificationsOn ?? false) ||
        _syncingDeviceToken) {
      return;
    }
    _syncingDeviceToken = true;
    try {
      final permission = await deviceNotificationPermissionStatus();
      if (!permission.isGranted) {
        debugPrint('[NovynNotifications] Skipped token registration; device permission is not granted.');
        return;
      }
      final token = await _fcm.getToken();
      if (token == null) {
        debugPrint('[NovynNotifications] FCM token is not available yet.');
        if (_tokenRetryCount < 3) {
          _tokenRetryCount++;
          Future.delayed(
              const Duration(seconds: 3), () => unawaited(_syncDeviceToken()));
        }
        return;
      }
      if (token == _lastRegisteredToken) return;
      final result = await socket.registerFcmToken(token);
      if (result['ok'] == true) {
        _lastRegisteredToken = token;
        _tokenRetryCount = 0;
        debugPrint('[NovynNotifications] Device token registered with Novyn.');
      } else {
        debugPrint(
            '[NovynNotifications] Device token registration failed: ${result['message']}');
        if (_tokenRetryCount < 3) {
          _tokenRetryCount++;
          Future.delayed(
              const Duration(seconds: 3), () => unawaited(_syncDeviceToken()));
        }
      }
    } catch (error) {
      debugPrint('[NovynNotifications] Device token sync failed: $error');
      if (_tokenRetryCount < 3) {
        _tokenRetryCount++;
        Future.delayed(
            const Duration(seconds: 3), () => unawaited(_syncDeviceToken()));
      }
    } finally {
      _syncingDeviceToken = false;
    }
  }

  static Future<void> _syncUserPreferences() async {
    final socket = _socket;
    final settings = _settings;
    final username = _activeUsername;
    if (socket == null ||
        settings == null ||
        username == null ||
        !socket.isConnected ||
        _syncingPreferences) {
      return;
    }

    _syncingPreferences = true;
    try {
      // Restore server preferences before any local defaults are uploaded.
      if (_preferencesLoadedForUser != username) {
        final remote = await socket.fetchAccountSettings();
        if (remote['ok'] != true || remote['settings'] is! Map) {
          throw StateError(remote['message']?.toString() ??
              'Could not load notification preferences.');
        }
        final values = Map<String, dynamic>.from(remote['settings'] as Map);
        final activeMode = SettingsService.normalizeSmartPresenceMode(
          _presenceAuth?.user?.presenceMode ?? 'online',
        );
        await settings.hydrateSmartPresenceModeFromServer(activeMode, values);
        await settings.applySmartPresenceLocalPolicy(activeMode);
        await settings.hydrateNotificationPreferencesFromServer(values);
        final mutedValues = values['mutedChats'];
        if (mutedValues is List) {
          final mutedIds = mutedValues
              .map((value) => value.toString().trim().toLowerCase())
              .where((value) => value.isNotEmpty)
              .toSet();
          final local = await SharedPreferences.getInstance();
          await local.reload();
          const mutePrefix = 'novyn_mute_';
          for (final key in local.getKeys().where((key) => key.startsWith(mutePrefix))) {
            final chatId = key.substring(mutePrefix.length).toLowerCase();
            await local.setBool(key, mutedIds.contains(chatId));
          }
          for (final chatId in mutedIds) {
            await local.setBool(mutePrefix + chatId, true);
          }
        }
        _preferencesLoadedForUser = username;
        await _syncBackgroundPreviewPreferences();
      }

      final payload = <String, dynamic>{
        'notificationsEnabled': settings.notificationsOn,
        'messagePreviewEnabled': settings.messagePreview,
        'hideNotificationContent': settings.hideNotificationContent,
        'doNotDisturbEnabled': settings.doNotDisturbEnabled,
        'favoriteChatIds': settings.favoriteChatIds,
        'groupNotificationsEnabled': settings.groupNotifications,
        ...settings.notificationPreferencesPayload(),
      };
      payload['groupMessagesEnabled'] =
          settings.notificationPreference('groupMessagesEnabled');
      payload['quietHoursOffsetMinutes'] =
          DateTime.now().timeZoneOffset.inMinutes;
      final signature = payload.entries
          .map((entry) => entry.key + ':' + entry.value.toString())
          .join('|');
      if (_lastSyncedPreferences == signature) return;

      final result = await socket.updateAccountSettings(payload);
      if (result['ok'] != true) {
        throw StateError(result['message']?.toString() ??
            'Could not sync notification preferences.');
      }
      _lastSyncedPreferences = signature;
      _preferenceRetryCount = 0;
      await _syncBackgroundPreviewPreferences();
    } catch (_) {
      if (_preferenceRetryCount < 1) {
        _preferenceRetryCount++;
        Future.delayed(
          const Duration(seconds: 2),
          () => unawaited(_syncUserPreferences()),
        );
      }
    } finally {
      _syncingPreferences = false;
    }
  }

  static void _syncPresentation() {
    final settings = _settings;
    final notificationsEnabled = settings?.notificationsOn ?? true;
    final soundsEnabled = (settings?.inAppSounds ?? true) &&
        (settings?.notificationPreference('notificationSoundEnabled') ?? true);
    final soundEnabled = notificationsEnabled &&
        soundsEnabled &&
        _presenceAuth?.user?.presenceMode != 'busy';
    if (_lastAlertsEnabled == notificationsEnabled &&
        _lastSoundEnabled == soundEnabled) return;
    _lastAlertsEnabled = notificationsEnabled;
    _lastSoundEnabled = soundEnabled;
    _fcm
        .setForegroundNotificationPresentationOptions(
          alert: notificationsEnabled,
          badge: notificationsEnabled,
          sound: soundEnabled,
        )
        .catchError((Object _) {});
  }

  // ── Initialize ────────────────────────────────────────────────────────────
  static Future<void> init(BuildContext context) async {
    if (!context.mounted) return;

    // 1. Bind local preferences before requesting permission.
    _settings?.removeListener(_onSettingsChanged);
    _settings = context.read<SettingsService>();
    _settings!.addListener(_onSettingsChanged);
    _socket?.removeListener(_onSocketChanged);
    _socket = context.read<SocketService>();
    _lastSyncedPreferences = null;
    _socket!.addListener(_onSocketChanged);
    _presenceAuth?.removeListener(_syncPresentation);
    _presenceAuth = context.read<AuthService>();
    _presenceAuth!.addListener(_syncPresentation);
    _syncPresentation();
    await _initializeLocalNotifications(context);
    // A new turn is a quiet haptic cue only. No popup, sound, or system alert.
    _socket!.onGameMoveUpdated = (data) {
      if (!context.mounted ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final rawGame = data['game'];
      if (rawGame is! Map) return;
      final game = Map<String, dynamic>.from(rawGame);
      if (game['state']?.toString().toLowerCase() == 'finished') return;

      final account = (_presenceAuth?.user?.username ?? _activeUsername ?? '')
          .trim()
          .toLowerCase();
      final nextTurn = game['turn']?.toString().trim().toLowerCase() ?? '';
      final updatedBy = data['updatedBy']?.toString().trim().toLowerCase() ?? '';
      if (account.isEmpty ||
          nextTurn != account ||
          updatedBy.isEmpty ||
          updatedBy == account) {
        return;
      }

      final messageId = data['messageId']?.toString().trim() ?? '';
      final updatedAt = game['updatedAt']?.toString().trim() ?? '';
      if (messageId.isEmpty || updatedAt.isEmpty) return;
      final eventKey = '$messageId:$updatedAt:$updatedBy';
      if (!_recentGameTurnHapticKeys.add(eventKey)) return;
      if (_recentGameTurnHapticKeys.length > 128) {
        _recentGameTurnHapticKeys.remove(_recentGameTurnHapticKeys.first);
      }

      unawaited(HapticService.vibrate(
        NovynHapticType.light,
        category: HapticCategory.notifications,
      ));
    };
    _socket!.onIncomingMessage = (
      username,
      body,
      isGroup,
      mentionOrReply,
      messageId,
    ) {
      final account =
          (_presenceAuth?.user?.username ?? _activeUsername ?? '').trim();
      if (account.isNotEmpty && messageId.trim().isNotEmpty) {
        final showPreview = (_settings?.messagePreview ?? true) &&
            !(_settings?.hideNotificationContent ?? false);
        unawaited(NotificationInboxService.instance.record(
          account: account,
          id: 'message:' + messageId,
          category: InboxNotificationCategory.message,
          type: 'message',
          title: username,
          body: showPreview
              ? body
              : (isGroup ? 'New group message' : 'You have a new message'),
          username: username,
          chatId: username,
          isGroup: isGroup,
        ));
      }
      if (!context.mounted) return;
      final lifecycleState = WidgetsBinding.instance.lifecycleState;
      if (lifecycleState != AppLifecycleState.resumed) {
        // Socket delivery owns only the visible in-app banner. FCM owns OS
        // notifications as soon as the app is not actively resumed, including
        // the inactive transition while Android is moving the app to background.
        // Rendering from both transports during that transition creates twins.
        return;
      }
      unawaited(showInAppMessage(
        username,
        body,
        context,
        isGroup: isGroup,
        mentionOrReply: mentionOrReply,
      ));
    };
    _socket!.onGroupCallInvitationCallback = (data) {
      if (!context.mounted) return;
      final inviter = data['invitedBy']?.toString().trim() ?? '';
      if (inviter.isEmpty) return;
      // A live invitation has already passed backend call-privacy checks.
      // Notification settings only control notification delivery, not the
      // foreground incoming-call prompt.
      unawaited(_openIncomingGroupCall(data, context));
    };
    // Direct socket invitations are owned by MainScreen. Keeping a second
    // callback here used to overwrite that handler during async notification
    // initialization and could leave a caller ringing until "missed call".
    _socket!.onAuthenticated = () {
      unawaited(_syncUserPreferences());
      unawaited(_syncDeviceToken());
    };
    if (_socket!.isAuthenticated) {
      unawaited(_syncDeviceToken());
      unawaited(_syncUserPreferences());
    }

    // Permission is requested after server preferences are restored on sign-in.

    // 2. Handle foreground messages and notification taps once per app session.
    await _foregroundSubscription?.cancel();
    await _openedSubscription?.cancel();
    _foregroundSubscription = FirebaseMessaging.onMessage.listen((message) {
      if (context.mounted) _handleForegroundMessage(message, context);
    });

    // 4. App opened from background notification tap
    _openedSubscription =
        FirebaseMessaging.onMessageOpenedApp.listen((message) {
      if (context.mounted) unawaited(_handleNotificationTap(message, context));
    });

    // 5. App opened from terminated state
    final initial = await _fcm.getInitialMessage();
    if (initial != null && context.mounted) {
      unawaited(_handleNotificationTap(initial, context));
    }
    final localLaunch =
        await _localNotifications.getNotificationAppLaunchDetails();
    final localPayload =
        localLaunch?.notificationResponse?.payload?.trim() ?? '';
    if (localLaunch?.didNotificationLaunchApp == true &&
        localPayload.isNotEmpty &&
        context.mounted) {
      final response = localLaunch?.notificationResponse;
      final actionId = response?.actionId ?? '';
      if (actionId == 'backup_cancel') {
        _backupCancelHandler?.call();
      } else if (actionId == 'incoming_call_answer' ||
          actionId == 'incoming_call_decline') {
        unawaited(_handleIncomingCallAction(
          actionId,
          localPayload,
          context,
        ));
      } else if (localPayload == 'app_update') {
        _appUpdateTapHandler?.call(context);
      } else if (localPayload.startsWith('social:')) {
        _handleSocialTap(localPayload.substring('social:'.length));
      } else if (localPayload.startsWith('game:') || localPayload.startsWith('group:')) {
        final parts = localPayload.split(':');
        final isGame = parts.first == 'game';
        final isGroup = isGame ? parts.length >= 3 && parts[1] == 'group' : true;
        final chatId = isGame
            ? (parts.length >= 3 ? parts.sublist(2).join(':') : '')
            : parts.sublist(1).join(':');
        if (chatId.isNotEmpty) {
          unawaited(_openChatFromNotification(chatId, context, isGroup: isGroup));
        }
      } else if (localPayload.startsWith('groupcall:')) {
        unawaited(_handleIncomingCallAction(
          actionId == 'incoming_call_decline'
              ? 'incoming_call_decline'
              : 'incoming_call_answer',
          localPayload,
          context,
        ));
      } else if (localPayload.startsWith('call:')) {
        final parts = localPayload.substring(5).split('|');
        if (parts.length >= 3 && parts[0].isNotEmpty) {
          unawaited(
              _openIncomingCall(
            parts[1],
            parts[0],
            parts[2] == '1',
            context,
            expiresAt: parts.length > 3 ? int.tryParse(parts[3]) : null,
          ));
        }
      } else {
        unawaited(_openChatFromNotification(localPayload, context));
      }
    }
  }

  // ── Save FCM token for a user ─────────────────────────────────────────────
  static Future<void> saveTokenForUser(String uid) async {
    if (_activeUsername != uid) {
      _lastSyncedPreferences = null;
      _preferencesLoadedForUser = null;
      _lastRegisteredToken = null;
    }
    _activeUsername = uid;
    final prefs = await SharedPreferences.getInstance();
    _archivedChatNotificationIds
      ..clear()
      ..addAll(
        (prefs.getStringList('novyn_archived_${uid.trim().toLowerCase()}') ??
                [])
            .map((value) => value.trim().toLowerCase())
            .where((value) => value.isNotEmpty),
      );
    await prefs.setString('novyn_notification_account', uid);
    await prefs.setBool('notifications_on', _settings?.notificationsOn ?? true);
    await prefs.setBool('message_preview', _settings?.messagePreview ?? true);
    await prefs.setBool('app_lock_enabled', _settings?.appLockEnabled ?? false);
    await prefs.setBool('hide_notification_content',
        _settings?.hideNotificationContent ?? false);
    await _syncUserPreferences();
    await _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = _fcm.onTokenRefresh.listen((_) {
      _lastRegisteredToken = null;
      unawaited(_syncDeviceToken());
    });
    await _syncDeviceToken();
  }

  // ── Clear token on logout ─────────────────────────────────────────────────
  static Future<void> clearToken(String uid) async {
    if (_activeUsername != null && _activeUsername != uid) return;
    await _tokenRefreshSubscription?.cancel();
    await _foregroundSubscription?.cancel();
    await _openedSubscription?.cancel();
    _tokenRefreshSubscription = null;
    _foregroundSubscription = null;
    _openedSubscription = null;
    if (_socket?.isConnected == true) {
      try {
        await _socket!.clearFcmToken();
      } catch (_) {}
    }
    if (_socket != null) {
      _socket!.onIncomingMessage = null;
      _socket!.onGameMoveUpdated = null;
      _socket!.onCallInviteCallback = null;
      _socket!.onAuthenticated = null;
    }
    _inAppBannerTimer?.cancel();
    _inAppBannerEntry?.remove();
    _inAppBannerEntry = null;
    _activeUsername = null;
    _archivedChatNotificationIds.clear();
    _recentGameTurnHapticKeys.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('novyn_notification_account');
    _lastRegisteredToken = null;
    _lastSyncedPreferences = null;
    _preferencesLoadedForUser = null;
    _tokenRetryCount = 0;
    _preferenceRetryCount = 0;
    _syncingDeviceToken = false;
    _settings?.removeListener(_onSettingsChanged);
    _socket?.removeListener(_onSocketChanged);
    _presenceAuth?.removeListener(_syncPresentation);
    _settings = null;
    _socket = null;
    _presenceAuth = null;
    _lastAlertsEnabled = null;
    _lastSoundEnabled = null;
    try {
      await _fcm.deleteToken();
    } catch (_) {}
  }

  // ── Handle foreground message ─────────────────────────────────────────────
  static void _handleForegroundMessage(
      RemoteMessage message, BuildContext context) {
    unawaited(NotificationInboxService.recordPush(message.data));
    final type = message.data['type'];
    if (type == 'game_invitation') {
      final appIsResumed =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      final socketCanShowInvitation =
          _socket?.isConnected == true && _socket?.isAuthenticated == true;

      // The app-wide invitation overlay handles live invitations when the
      // authenticated socket is connected. Use the compact card as a
      // foreground fallback when that live surface is unavailable.
      if (!appIsResumed || !socketCanShowInvitation) {
        unawaited(showGameNotification(
          message.data,
          context: appIsResumed ? context : null,
        ));
      }
      return;
    }
    if (type == 'game_result') {
      final appIsResumed =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      unawaited(showGameNotification(
        message.data,
        context: appIsResumed ? context : null,
      ));
      return;
    }
    if (type == 'friend_request' ||
        type == 'friend_request_accepted' ||
        type == 'friend_request_declined' ||
        type == 'group_invite') {
      final appIsResumed =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      unawaited(showSocialNotification(
        message.data,
        context: appIsResumed ? context : null,
      ));
      return;
    }
    if (type == 'call') {
      final callStatus = message.data['callStatus']?.toString() ?? 'missed';
      final recipient =
          message.data['recipient']?.toString().trim().toLowerCase() ?? '';
      final notificationAccount =
          (_presenceAuth?.user?.username ?? _activeUsername ?? '')
              .trim()
              .toLowerCase();
      if (recipient.isNotEmpty && recipient != notificationAccount) {
        debugPrint(
            '[NovynNotifications] Ignored foreground call alert for another account.');
        return;
      }
      final alertCaller =
          message.data['chat']?.toString().trim().toLowerCase() ?? '';
      if (callStatus == 'missed' &&
          notificationAccount.isNotEmpty &&
          alertCaller == notificationAccount) {
        debugPrint(
            '[NovynNotifications] Ignored a missed-call alert for the caller account.');
        return;
      }
      final callId = message.data['callId']?.toString() ?? '';
      if (callStatus == 'ended') {
        if (callId.isNotEmpty) {
          unawaited(_localNotifications.cancel(_callNotificationId(callId)));
          if (Platform.isAndroid) {
            unawaited(NovynCallNotifications.cancelIncomingCall(_callNotificationId(callId)));
          }
        }
        return;
      }
      final isIncoming = callStatus == 'incoming';
      final isAppResumed =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
              context.mounted;
      if (isIncoming && isAppResumed) {
        final caller = message.data['chat']?.toString().trim() ?? '';
        if (caller.isNotEmpty && callId.isNotEmpty) {
          final expiry = _callExpiryFromData(message.data);
          final isVideo = message.data['isVideo']?.toString() == '1' ||
              message.data['isVideo']?.toString().toLowerCase() == 'true';
          // Foreground calls always use the redesigned Flutter CallScreen.
          // Do not show the legacy in-app/OS incoming-call presentation here.
          unawaited(_openIncomingCall(
            caller,
            callId,
            isVideo,
            context,
            expiresAt: expiry?.millisecondsSinceEpoch,
          ));
        }
        return;
      }
      if (!(_settings?.notificationsOn ?? false) ||
          _presenceAuth?.user?.presenceMode == 'busy' ||
          _presenceAuth?.user?.presenceMode == 'invisible') return;
      final caller = message.data['chat']?.toString() ?? 'Novyn contact';
      final activeSettings = _settings;
      if (activeSettings?.doNotDisturbEnabled == true &&
          !activeSettings!.favoriteChatIds
              .contains(caller.trim().toLowerCase())) return;
      if (_socket?.isConnected == true && callStatus == 'incoming') return;
      final callExpiresAt = _callExpiryFromData(message.data);
      if (isIncoming && callExpiresAt != null &&
          !callExpiresAt.isAfter(DateTime.now())) {
        if (callId.isNotEmpty) {
          unawaited(clearIncomingCallNotification(callId));
        }
        return;
      }
      final isVideo = message.data['isVideo']?.toString() == '1' ||
          message.data['isVideo']?.toString().toLowerCase() == 'true';
      if (isIncoming &&
          !(_settings?.notificationPreference(
                isVideo ? 'videoCallsEnabled' : 'voiceCallsEnabled',
              ) ?? true)) return;
      if (!isIncoming &&
          !(_settings?.notificationPreference('missedCallsEnabled') ?? true)) return;

      final isGroupCall =
          message.data['groupCall']?.toString().toLowerCase() == 'true';
      if (isAppResumed && !isGroupCall && !isIncoming) {
        _presentInAppNotification(
          context,
          builder: (dismiss) => InAppNotificationBanner(
            title: isVideo ? 'Missed video call' : 'Missed voice call',
            body: 'You missed a call from $caller',
            leading: _notificationIcon(
              context,
              isVideo ? Icons.videocam_rounded : Icons.call_rounded,
              tone: isVideo
                  ? Theme.of(context).colorScheme.tertiary
                  : Theme.of(context).colorScheme.error,
            ),
            actions: [
              InAppNotificationAction(
                label: 'Dismiss',
                onPressed: dismiss,
              ),
              InAppNotificationAction(
                label: 'Call back',
                primary: true,
                onPressed: () {
                  unawaited(_callBackFromNotification(
                    caller,
                    isVideo,
                    context,
                    dismiss: dismiss,
                  ));
                },
              ),
            ],
            onDismiss: dismiss,
          ),
        );
        return;
      }

      final sound = _settings?.notificationPreference('notificationSoundEnabled') ?? true;
      final vibration = _settings?.notificationPreference('notificationVibrationEnabled') ?? true;
      final channelId = _notificationChannelVariant(
        isIncoming ? 'novyn_incoming_calls' : 'novyn_calls',
        sound,
        vibration,
      );
      final android = _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      unawaited(android?.createNotificationChannel(AndroidNotificationChannel(
        channelId,
        isIncoming ? 'Incoming calls' : 'Missed calls',
        description: 'Voice and video call alerts',
        importance: Importance.max,
        playSound: sound,
        enableVibration: vibration,
      )) ?? Future<void>.value());
      final incomingTimeoutMs = callExpiresAt == null
          ? 45000
          : callExpiresAt
              .difference(DateTime.now())
              .inMilliseconds
              .clamp(1, 45000)
              .toInt();
      if (isIncoming && Platform.isAndroid) {
        unawaited(showIncomingCallSystemNotification(
          data: message.data,
          caller: caller,
          callId: callId,
          isVideo: isVideo,
          channelId: channelId,
          playSound: sound,
          vibrate: vibration,
          timeoutAfterMs: incomingTimeoutMs,
          expiresAt: callExpiresAt,
        ));
        return;
      }
      unawaited(_localNotifications.show(
        _callNotificationId(callId),
        message.data['title']?.toString() ??
            (isIncoming
                ? (isVideo ? 'Incoming video call' : 'Incoming voice call')
                : 'Missed call'),
        message.data['body']?.toString() ??
            (isIncoming
                ? caller + ' is calling you'
                : 'You missed a call from ' + caller),
        NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            isIncoming ? 'Incoming calls' : 'Missed calls',
            channelDescription: 'Voice and video call alerts',
            importance: Importance.max,
            priority: Priority.max,
            category: isIncoming
                ? AndroidNotificationCategory.call
                : AndroidNotificationCategory.missedCall,
            fullScreenIntent: isIncoming,
            ongoing: isIncoming,
            autoCancel: !isIncoming,
            timeoutAfter: isIncoming ? incomingTimeoutMs : null,
            playSound: sound,
            enableVibration: vibration,
          ),
          iOS: DarwinNotificationDetails(
              presentAlert: true, presentBadge: true, presentSound: sound),
        ),
        payload: 'call:' + callId + '|' + caller + '|' + (isVideo ? '1' : '0') + '|' + (callExpiresAt?.millisecondsSinceEpoch.toString() ?? ''),
      ));
      return;
    }
    // Prefer the live socket callback; FCM is a fallback for disconnected
    // sockets or app lifecycle states where the socket callback was missed.
    if (type == 'message') {
      // While Novyn is resumed, an authenticated socket owns the in-app
      // banner. If Android is in the inactive transition, its socket callback
      // intentionally stays quiet and FCM becomes the single notification path.
      // iOS keeps native foreground presentation when the socket is connected.
      final lifecycleState = WidgetsBinding.instance.lifecycleState;
      final socketOwnsVisibleBanner =
          lifecycleState == AppLifecycleState.resumed &&
          _socket?.isConnected == true &&
          _socket?.isAuthenticated == true;
      if (socketOwnsVisibleBanner) return;
      if (!Platform.isAndroid && _socket?.isConnected == true) return;
      // FCM is the fallback when the socket cannot present a visible banner or
      // when Android is no longer in the resumed foreground state. Encrypted
      // previews are decrypted locally; ciphertext is never shown.
      unawaited(_showPushMessageNotification(message.data));
    }
  }

  static Future<bool> _ensureNotificationSocketReady(
    BuildContext context,
  ) async {
    final socket = context.read<SocketService>();
    if (socket.isConnected && socket.isAuthenticated) return true;
    await socket.reconnectWithCurrentSession();
    for (var attempt = 0; attempt < 24; attempt++) {
      if (!context.mounted) return false;
      if (socket.isConnected && socket.isAuthenticated) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return socket.isConnected && socket.isAuthenticated;
  }

  static void _showNotificationConnectionError(BuildContext context) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Could not connect. Please try again.')),
    );
  }

  static Future<void> _callBackFromNotification(
    String username,
    bool isVideo,
    BuildContext context, {
    required VoidCallback dismiss,
  }) async {
    if (!await _ensureNotificationSocketReady(context)) {
      _showNotificationConnectionError(context);
      return;
    }
    if (!context.mounted) return;
    try {
      final peer = await context.read<FriendService>().getUser(username);
      if (!context.mounted) return;
      final user = peer ?? UserModel(
        uid: username,
        name: username,
        username: username,
        email: '',
        bio: '',
        createdAt: DateTime.now(),
      );
      dismiss();
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => CallScreen(
            peer: user,
            callType: isVideo ? 'video' : 'voice',
          ),
        ),
      );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Could not start the call: $error')),
        );
      }
    }
  }

  static Future<void> _showPushMessageNotification(
    Map<String, dynamic> data,
  ) async {
    final sender = data['chat']?.toString().trim() ?? '';
    if (sender.isEmpty) return;
    final isGroup = data['kind']?.toString() == 'group';
    final mentionOrReply = data['mentionOrReply']?.toString() == '1' ||
        data['mentionOrReply']?.toString().toLowerCase() == 'true';
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final storedAccount =
        (prefs.getString('novyn_notification_account') ?? '').trim().toLowerCase();
    final activeAccount =
        (_presenceAuth?.user?.username ?? _activeUsername ?? '').trim().toLowerCase();
    final recipient = data['recipient']?.toString().trim().toLowerCase() ?? '';
    final account = activeAccount.isNotEmpty
        ? activeAccount
        : storedAccount.isNotEmpty
            ? storedAccount
            : recipient;
    if (recipient.isNotEmpty && account.isNotEmpty && recipient != account) {
      debugPrint('[NovynNotifications] Ignored foreground push for another account.');
      return;
    }

    var body = data['body']?.toString().trim() ?? '';
    final previewEnabled = (prefs.getBool('message_preview') ?? true) &&
        prefs.getBool('app_lock_enabled') != true &&
        data['previewEnabled']?.toString() != '0';
    final hideContent = prefs.getBool('hide_notification_content') ?? false;
    if (!previewEnabled || hideContent) {
      body = isGroup ? 'New group message' : 'You have a new message';
    } else if (!isGroup) {
      final ciphertext = data['ciphertext']?.toString() ?? '';
      final iv = data['iv']?.toString() ?? '';
      final peerKey = data['senderPublicKey']?.toString() ?? '';
      final isGeneric = body.isEmpty ||
          body == 'You have a new message' ||
          body == 'New message';
      if (isGeneric && ciphertext.isNotEmpty && iv.isNotEmpty &&
          peerKey.isNotEmpty && account.isNotEmpty) {
        try {
          final encrypted = Message(
            id: data['messageId']?.toString() ?? 'notification',
            text: '🔒 Encrypted message',
            isFromMe: false,
            chatId: sender,
            senderId: sender,
            isEncrypted: true,
            ciphertext: ciphertext,
            iv: iv,
          );
          final decrypted = await MessageEncryptionService().decryptForNotification(
            encrypted,
            account,
            peerKey,
          );
          if (!decrypted.needsMessageKey &&
              decrypted.text.trim().isNotEmpty &&
              decrypted.text != '🔒 Encrypted message') {
            body = decrypted.text.trim();
            await prefs.remove('novyn_notification_preview_last_failure');
          } else {
            throw StateError('The local conversation key is unavailable.');
          }
        } catch (error) {
          await prefs.setString(
            'novyn_notification_preview_last_failure',
            error is StateError
                ? 'local_identity_or_conversation_key_unavailable'
                : error is FormatException
                    ? 'invalid_encryption_envelope'
                    : error.runtimeType.toString(),
          );
          debugPrint('[NovynNotifications] Foreground E2EE preview could not be decrypted: $error');
          body = isGroup ? 'New group message' : 'You have a new message';
        }
      }
    }
    if (body.isEmpty || body == 'New message') {
      body = isGroup ? 'New group message' : 'You have a new message';
    }
    await NotificationInboxService.recordPush({...data, 'body': body});
    await _showForegroundMessageNotification(
      sender,
      body,
      isGroup: isGroup,
      mentionOrReply: mentionOrReply,
    );
  }

  static Future<void> _showForegroundMessageNotification(
    String username,
    String messageBody, {
    bool isGroup = false,
    bool mentionOrReply = false,
  }) async {
    final sender = username.trim();
    if (_isDuplicateForegroundMessage(sender, messageBody)) {
      debugPrint('[NovynNotifications] Suppressed duplicate foreground system alert.');
      return;
    }
    final settings = _settings;
    if (sender.isEmpty || settings == null || !settings.notificationsOn) return;
    final preferences = await SharedPreferences.getInstance();
    await preferences.reload();
    if (!_canDisplayNotification(
      preferences,
      'message',
      isGroup: isGroup,
      mentionOrReply: mentionOrReply,
    )) return;
    if (preferences.getBool('novyn_mute_' + sender.toLowerCase()) == true) return;
    if (_archivedChatNotificationIds.contains(sender.toLowerCase())) return;
    if (settings.doNotDisturbEnabled &&
        !settings.favoriteChatIds.contains(sender.toLowerCase())) return;
    if (_presenceAuth?.user?.presenceMode == 'busy' ||
        _presenceAuth?.user?.presenceMode == 'invisible') return;

    final body = settings.messagePreview && !settings.hideNotificationContent
        ? (messageBody.trim().isNotEmpty
            ? messageBody.trim()
            : (isGroup ? 'New group message' : 'You have a new message'))
        : (isGroup ? 'New group message' : 'You have a new message');
    final sound = settings.notificationPreference('notificationSoundEnabled');
    final vibration = settings.notificationPreference('notificationVibrationEnabled');
    final channelId = _notificationChannelVariant('novyn_messages', sound, vibration);
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(AndroidNotificationChannel(
      channelId,
      isGroup ? 'Group messages' : 'Direct messages',
      description: 'New messages from your Novyn conversations',
      importance: Importance.max,
      playSound: sound,
      enableVibration: vibration,
    ));
    final notificationId = DateTime.now().millisecondsSinceEpoch % 2147483647;
    try {
      await _localNotifications.show(
        notificationId,
        sender,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            isGroup ? 'Group messages' : 'Direct messages',
            channelDescription: 'New messages from your Novyn conversations',
            importance: Importance.max,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            playSound: sound,
            enableVibration: vibration,
            icon: '@drawable/novyn_heart_icon',
            onlyAlertOnce: false,
            autoCancel: true,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: sound,
          ),
        ),
        payload: isGroup ? 'group:' + sender : sender,
      );
    } catch (error) {
      debugPrint(
          '[NovynNotifications] Foreground system notification failed: $error');
    }
  }

  // ── Handle notification tap ───────────────────────────────────────────────
  static Future<void> _handleNotificationTap(
      RemoteMessage message, BuildContext context) async {
    final type = message.data['type'];

    if (type == 'group_invite') {
      _handleSocialTap('group_invite');
      return;
    }
    if (type == 'friend_request' ||
        type == 'friend_request_accepted' ||
        type == 'friend_request_declined') {
      _handleSocialTap(type.toString());
      return;
    }

    if (type == 'game_invitation' || type == 'game_result') {
      final chatId = message.data['chat']?.toString().trim() ?? '';
      if (chatId.isNotEmpty && context.mounted) {
        await _openChatFromNotification(
          chatId,
          context,
          isGroup: message.data['kind'] == 'group',
        );
      }
      return;
    }

    if (type == 'call') {
      if (!context.mounted) return;
      final groupCallId = message.data['groupCallId']?.toString().trim() ?? '';
      if (groupCallId.isNotEmpty ||
          message.data['groupCall']?.toString().toLowerCase() == 'true') {
        await _openIncomingGroupCall({
          'groupCallId': groupCallId,
          'callId': message.data['callId']?.toString() ?? '',
          'isVideo': message.data['isVideo']?.toString() == '1' ||
              message.data['isVideo']?.toString().toLowerCase() == 'true',
          'invitedBy': message.data['chat']?.toString() ?? '',
          'invitedByDisplayName': message.data['body']?.toString() ?? 'A contact',
          'expiresAt': message.data['callExpiresAt']?.toString() ?? '',
        }, context);
        return;
      }
      final caller = message.data['chat']?.toString().trim() ?? '';
      final callId = message.data['callId']?.toString().trim() ?? '';
      if (message.data['callStatus'] == 'incoming' &&
          caller.isNotEmpty &&
          callId.isNotEmpty) {
        final expiry = _callExpiryFromData(message.data);
        await _openIncomingCall(
          caller,
          callId,
          message.data['isVideo'] == '1',
          context,
          expiresAt: expiry?.millisecondsSinceEpoch,
        );
        return;
      }
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const CallsScreen()));
      return;
    }

    if (type != 'message') return;
    final username = message.data['chat']?.toString().trim() ?? '';
    if (username.isEmpty || !context.mounted) return;

    await _openChatFromNotification(
      username,
      context,
      isGroup: message.data['kind'] == 'group',
    );
  }

  // Socket.IO and FCM can report the same message during app resume.
  // Keep one active destination route per conversation.
  static final Set<String> _openingNotificationChats = <String>{};
  static final Set<String> _openingCallIds = <String>{};
  static final Set<String> _openingGroupCallIds = <String>{};

  static Future<void> _openIncomingGroupCall(
    Map invitation,
    BuildContext context, {
    bool autoAccept = false,
  }) async {
    final groupCallId = invitation['groupCallId']?.toString().trim() ?? '';
    final callId = invitation['callId']?.toString().trim() ?? '';
    final inviter = invitation['invitedBy']?.toString().trim() ??
        invitation['from']?.toString().trim() ?? '';
    if (groupCallId.isEmpty || inviter.isEmpty || !context.mounted ||
        !_openingGroupCallIds.add(groupCallId)) return;

    AudioPlayer? invitationRingtone;
    try {
      final expiresAt = int.tryParse(invitation['expiresAt']?.toString() ??
          invitation['callExpiresAt']?.toString() ?? '');
      if (expiresAt != null && expiresAt <= DateTime.now().millisecondsSinceEpoch) {
        await context.read<SocketService>().declineGroupCall(groupCallId);
        return;
      }
      if (!autoAccept) {
        final inviterName = invitation['invitedByDisplayName']?.toString() ??
            invitation['fromDisplayName']?.toString() ?? inviter;
        final ringtoneName = _settings?.callRingtone ?? 'Default';
        if (ringtoneName != 'None') {
          invitationRingtone = AudioPlayer();
          try {
            await invitationRingtone!.setReleaseMode(ReleaseMode.loop);
            await invitationRingtone!.setVolume(
              (_settings?.callVolume ?? 0.8).clamp(0.0, 1.0).toDouble(),
            );
            Source ringtoneSource;
            if (ringtoneName == 'Custom') {
              final customPath = _settings?.customRingtonePath;
              ringtoneSource = customPath != null && await File(customPath).exists()
                  ? DeviceFileSource(customPath)
                  : AssetSource('audio/ringtone.mp3');
            } else {
              final asset = switch (ringtoneName) {
                'Classic' => 'audio/call_ring.mp3',
                'Soft chime' => 'audio/notification.mp3',
                _ => 'audio/ringtone.mp3',
              };
              ringtoneSource = AssetSource(asset);
            }
            await invitationRingtone!.play(ringtoneSource);
          } catch (error) {
            debugPrint('[NovynCalls] Could not play group-call ringtone: $error');
          }
        }
        Timer? invitationExpiryTimer;
        final remaining = expiresAt == null
            ? const Duration(seconds: 45)
            : Duration(milliseconds: (expiresAt - DateTime.now().millisecondsSinceEpoch)
                .clamp(1, 45000).toInt());
        final accepted = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) {
            invitationExpiryTimer ??= Timer(remaining, () {
              if (dialogContext.mounted && Navigator.of(dialogContext).canPop()) {
                Navigator.of(dialogContext).pop(false);
              }
            });
            return Dialog(
              backgroundColor: const Color(0xFF202127),
              insetPadding: const EdgeInsets.symmetric(horizontal: 28),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    UserAvatar(name: inviterName, photoUrl: '', radius: 38),
                    const SizedBox(height: 18),
                    Text(
                      inviterName,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      'Incoming group ${invitation['isVideo'] == true ? 'video' : 'voice'} call',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                    const SizedBox(height: 26),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => Navigator.pop(dialogContext, false),
                            icon: const NovynIcon(Icons.call_end_rounded),
                            label: const Text('Decline'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFFF7373),
                              side: const BorderSide(color: Color(0x66FF7373)),
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            icon: const NovynIcon(Icons.call_rounded),
                            label: const Text('Join'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF20B866),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
        invitationExpiryTimer?.cancel();
        if (!context.mounted) return;
        if (accepted != true) {
          await context.read<SocketService>().declineGroupCall(groupCallId);
          return;
        }
      }

      final socket = context.read<SocketService>();
      final result = await socket.acceptGroupCall(groupCallId);
      if (!context.mounted) {
        if (result['ok'] == true) {
          await socket.leaveGroupCall(groupCallId);
        }
        return;
      }
      if (result['ok'] != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result['message']?.toString() ??
                'This group call is no longer available.'),
          ),
        );
        return;
      }
      if (callId.isNotEmpty) {
        await clearIncomingCallNotification(callId);
      }
      final raw = result['participants'];
      final participants = raw is List
          ? raw.whereType<Map>()
              .map((person) => Map<String, dynamic>.from(person))
              .toList()
          : <Map<String, dynamic>>[];
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => GroupCallScreen(
          groupCallId: groupCallId,
          callId: callId.isNotEmpty
              ? callId
              : (result['callId']?.toString() ?? ''),
          isVideo: invitation['isVideo'] == true || result['isVideo'] == true,
          participants: participants,
          initialMediaStates: result['mediaStates'] is Map
              ? Map<String, dynamic>.from(result['mediaStates'] as Map)
              : const <String, dynamic>{},
          initialPendingInvitations: result['pendingInvitations'] is List
              ? (result['pendingInvitations'] as List)
                  .whereType<Map>()
                  .map((item) => Map<String, dynamic>.from(item))
                  .toList()
              : const <Map<String, dynamic>>[],
          initialScreenSharer: result['screenSharer']?.toString(),
          initialScreenStreamId: result['screenStreamId']?.toString(),
        ),
      ));
    } catch (error) {
      debugPrint('[NovynCalls] Could not join group call: $error');
    } finally {
      if (invitationRingtone != null) {
        try { await invitationRingtone!.stop(); } catch (_) {}
        try { await invitationRingtone!.dispose(); } catch (_) {}
      }
      _openingGroupCallIds.remove(groupCallId);
    }
  }

  static Future<void> _handleIncomingCallAction(
    String actionId,
    String? rawPayload,
    BuildContext context,
  ) async {
    final payload = rawPayload?.trim() ?? '';
    if (!context.mounted) return;
    if (payload.startsWith('groupcall:')) {
      final parts = payload.substring('groupcall:'.length).split('|');
      if (parts.length < 4 || parts[0].isEmpty || parts[1].isEmpty) return;
      final callId = parts[0];
      final groupCallId = parts[1];
      await clearIncomingCallNotification(callId);
      if (actionId == 'incoming_call_decline') {
        await context.read<SocketService>().declineGroupCall(groupCallId);
        return;
      }
      await _openIncomingGroupCall({
        'callId': callId,
        'groupCallId': groupCallId,
        'invitedBy': parts[2],
        'isVideo': parts[3] == '1',
        if (parts.length > 4) 'expiresAt': parts[4],
      }, context, autoAccept: actionId == 'incoming_call_answer');
      return;
    }
    if (!payload.startsWith('call:')) return;
    final parts = payload.substring(5).split('|');
    if (parts.length < 3 || parts[0].isEmpty || parts[1].isEmpty) return;
    final callId = parts[0];
    final caller = parts[1];
    final isVideo = parts[2] == '1';
    final expiresAt = parts.length > 3 ? int.tryParse(parts[3]) : null;
    await clearIncomingCallNotification(callId);
    if (expiresAt != null && expiresAt <= DateTime.now().millisecondsSinceEpoch) {
      return;
    }

    final socket = _socket;
    for (var attempt = 0;
        attempt < 60 &&
            !(socket?.isConnected == true && socket?.isAuthenticated == true);
        attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!context.mounted) return;
    }
    if (socket?.isConnected != true || socket?.isAuthenticated != true) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not connect to answer this call.')),
        );
      }
      return;
    }

    if (actionId == 'incoming_call_decline') {
      socket!.rejectCall(caller, callId);
      return;
    }
    await _openIncomingCall(
      caller,
      callId,
      isVideo,
      context,
      expiresAt: expiresAt,
      autoAccept: actionId == 'incoming_call_answer',
    );
  }

  static Future<void> _openIncomingCall(
    String caller,
    String callId,
    bool isVideo,
    BuildContext context, {
    int? expiresAt,
    bool autoAccept = false,
  }) async {
    if (callId.trim().isEmpty || !_openingCallIds.add(callId)) return;
    if (expiresAt != null &&
        expiresAt <= DateTime.now().millisecondsSinceEpoch) {
      await clearIncomingCallNotification(callId);
      _openingCallIds.remove(callId);
      return;
    }
    try {
      UserModel? peer;
      try {
        peer = await context.read<FriendService>().getUser(caller);
      } catch (error) {
        debugPrint('[NovynCalls] Caller profile lookup failed; using username: $error');
      }
      if (!context.mounted) return;
      // A stale local contacts cache must not suppress an incoming call UI.
      peer ??= UserModel(
        uid: caller,
        name: caller,
        username: caller,
        email: '',
        bio: '',
        createdAt: DateTime.now(),
      );
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CallScreen(
          peer: peer!,
          callType: isVideo ? 'video' : 'voice',
          isIncoming: true,
          callerId: caller,
          callId: callId,
          callExpiresAt: expiresAt == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(expiresAt),
          autoAccept: autoAccept,
        ),
      ));
    } catch (error) {
      debugPrint('[NovynCalls] Could not open incoming call: $error');
    } finally {
      _openingCallIds.remove(callId);
    }
  }

  static Future<void> openInboxChat(
    String username,
    BuildContext context, {
    bool isGroup = false,
  }) =>
      _openChatFromNotification(username, context, isGroup: isGroup);

  static void openSocialInboxNotification(String type) {
    _handleSocialTap(type);
  }

  static Future<void> _openChatFromNotification(
    String username,
    BuildContext context, {
    bool isGroup = false,
  }) async {
    final target = username.trim();
    if (target.isEmpty || !context.mounted) return;
    final routeKey = '${isGroup ? 'group' : 'friend'}:${target.toLowerCase()}';
    if (!_openingNotificationChats.add(routeKey)) {
      debugPrint('[NovynNotifications] Ignored duplicate chat navigation: $routeKey');
      return;
    }

    try {
      final auth = context.read<AuthService>();
      final socket = context.read<SocketService>();

      // Notification taps can arrive before the app has restored its secure
      // cookie and the socket has completed authentication.
      for (var attempt = 0; attempt < 40; attempt++) {
        if (!context.mounted) return;
        if (auth.authReady && auth.isLoggedIn && socket.isAuthenticated) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (!context.mounted || !auth.isLoggedIn || !socket.isAuthenticated) {
        _showNotificationChatOpenError(context);
        return;
      }

      final normalizedTarget = target.toLowerCase();
      UserModel? peer;

      // Prefer the authenticated conversation snapshot when it is ready.
      for (final conversation in socket.conversations) {
        final matches = conversation.chatId.trim().toLowerCase() == normalizedTarget ||
            conversation.peerUid.trim().toLowerCase() == normalizedTarget ||
            conversation.peer.uid.trim().toLowerCase() == normalizedTarget ||
            conversation.peer.username.trim().toLowerCase() == normalizedTarget;
        if (conversation.isGroup == isGroup && matches) {
          peer = conversation.peer;
          break;
        }
      }

      if (peer == null && isGroup) {
        // Authentication can complete before friend_list/group-list hydration.
        // Resolve the group directly instead of dropping the notification tap.
        final group = await socket.getGroupInfo(target);
        if (!context.mounted) return;
        final groupId = group['id']?.toString().trim();
        if (groupId != null && groupId.isNotEmpty) {
          peer = UserModel(
            uid: groupId,
            name: group['name']?.toString().trim().isNotEmpty == true
                ? group['name'].toString().trim()
                : groupId,
            username: groupId,
            email: '',
            bio: '',
            createdAt: DateTime.tryParse(group['createdAt']?.toString() ?? '') ??
                DateTime.now(),
          );
        }
      } else if (peer == null) {
        // Covers message-request chats that are not yet normal friend rows.
        peer = await context.read<FriendService>().getUser(target);
      }

      if (peer == null || !context.mounted) {
        _showNotificationChatOpenError(context);
        return;
      }

      // Normalize the root stack so a stale Profile/Details page cannot remain
      // underneath a notification-opened conversation.
      final navigator = Navigator.of(context, rootNavigator: true);
      navigator.popUntil((route) => route.isFirst);
      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ChatDetailScreen(peer: peer!, isGroup: isGroup),
        ),
      );
    } catch (error) {
      debugPrint(
          '[NovynNotifications] Could not open chat from notification: $error');
      if (context.mounted) _showNotificationChatOpenError(context);
    } finally {
      _openingNotificationChats.remove(routeKey);
    }
  }

  static void _showNotificationChatOpenError(BuildContext context) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('Could not open this conversation. Check your connection and try again.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
  // ── Get current token ─────────────────────────────────────────────────────
  static Future<String?> getToken() async {
    return await _fcm.getToken();
  }
}
