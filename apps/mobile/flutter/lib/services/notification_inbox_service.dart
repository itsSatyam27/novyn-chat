import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum InboxNotificationCategory { message, call, request, activity, security }

class InboxNotification {
  const InboxNotification({
    required this.id,
    required this.category,
    required this.type,
    required this.title,
    required this.body,
    required this.createdAt,
    this.username = '',
    this.chatId = '',
    this.isGroup = false,
    this.isRead = false,
    this.actionHandled = false,
  });

  final String id;
  final InboxNotificationCategory category;
  final String type;
  final String title;
  final String body;
  final DateTime createdAt;
  final String username;
  final String chatId;
  final bool isGroup;
  final bool isRead;
  final bool actionHandled;

  InboxNotification copyWith({
    String? title,
    String? body,
    bool? isRead,
    bool? actionHandled,
  }) =>
      InboxNotification(
        id: id,
        category: category,
        type: type,
        title: title ?? this.title,
        body: body ?? this.body,
        createdAt: createdAt,
        username: username,
        chatId: chatId,
        isGroup: isGroup,
        isRead: isRead ?? this.isRead,
        actionHandled: actionHandled ?? this.actionHandled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category.name,
        'type': type,
        'title': title,
        'body': body,
        'createdAt': createdAt.toIso8601String(),
        'username': username,
        'chatId': chatId,
        'isGroup': isGroup,
        'isRead': isRead,
        'actionHandled': actionHandled,
      };

  factory InboxNotification.fromJson(Map<String, dynamic> json) {
    final categoryName = json['category']?.toString() ?? 'activity';
    final category = InboxNotificationCategory.values.firstWhere(
      (value) => value.name == categoryName,
      orElse: () => InboxNotificationCategory.activity,
    );
    return InboxNotification(
      id: json['id']?.toString() ?? '',
      category: category,
      type: json['type']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Novyn',
      body: json['body']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      username: json['username']?.toString() ?? '',
      chatId: json['chatId']?.toString() ?? '',
      isGroup: json['isGroup'] == true,
      isRead: json['isRead'] == true,
      actionHandled: json['actionHandled'] == true,
    );
  }
}

/// Device-local, account-scoped notification history. The FCM background
/// isolate writes through the same SharedPreferences key as the foreground UI.
class NotificationInboxService extends ChangeNotifier {
  NotificationInboxService._();

  static final NotificationInboxService instance = NotificationInboxService._();
  static const int maxItems = 250;

  String? _activeAccount;
  List<InboxNotification> _items = const [];
  Future<void> _writeQueue = Future<void>.value();

  List<InboxNotification> get items => List.unmodifiable(_items);
  int get unreadCount => _items.where((item) => !item.isRead).length;

  static String _storageKey(String account) =>
      'novyn_notification_inbox_v1_${account.trim().toLowerCase()}';

  Future<void> activate(String account) async {
    final normalized = account.trim().toLowerCase();
    if (normalized.isEmpty) return;
    _activeAccount = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final raw = prefs.getString(_storageKey(normalized)) ?? '[]';
    final loaded = _decode(raw);
    if (_activeAccount != normalized) return;
    _items = loaded;
    notifyListeners();
  }

  static List<InboxNotification> _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((value) => InboxNotification.fromJson(
                Map<String, dynamic>.from(value),
              ))
          .where((item) => item.id.isNotEmpty)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (_) {
      return const [];
    }
  }

  Future<void> _mutateAccount(
    String account,
    List<InboxNotification> Function(List<InboxNotification>) mutate,
  ) {
    final normalized = account.trim().toLowerCase();
    if (normalized.isEmpty) return Future<void>.value();
    final completer = Completer<void>();
    _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        final current = _decode(prefs.getString(_storageKey(normalized)) ?? '[]');
        final next = mutate(List<InboxNotification>.from(current))
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final bounded = next.take(maxItems).toList();
        await prefs.setString(
          _storageKey(normalized),
          jsonEncode(bounded.map((item) => item.toJson()).toList()),
        );
        if (_activeAccount == normalized) {
          _items = bounded;
          notifyListeners();
        }
        completer.complete();
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Future<void> record({
    required String account,
    required String id,
    required InboxNotificationCategory category,
    required String type,
    required String title,
    required String body,
    DateTime? createdAt,
    String username = '',
    String chatId = '',
    bool isGroup = false,
  }) async {
    final normalizedAccount = account.trim().toLowerCase();
    final normalizedId = id.trim();
    if (normalizedAccount.isEmpty || normalizedId.isEmpty) return;
    final item = InboxNotification(
      id: normalizedId,
      category: category,
      type: type,
      title: title.trim().isEmpty ? 'Novyn' : title.trim(),
      body: body.trim(),
      createdAt: createdAt ?? DateTime.now(),
      username: username.trim(),
      chatId: chatId.trim(),
      isGroup: isGroup,
    );
    await _mutateAccount(normalizedAccount, (current) {
      final index = current.indexWhere((value) => value.id == normalizedId);
      if (index >= 0) {
        // Preserve the original read state when socket and FCM transports
        // deliver the same event.
        final old = current.removeAt(index);
        current.insert(0, item.copyWith(
          isRead: old.isRead,
          actionHandled: old.actionHandled,
        ));
      } else {
        current.insert(0, item);
      }
      return current;
    });
  }

  /// Records the supported notification payloads. Safe to call from the
  /// FCM background isolate; message previews are redacted using the same
  /// local privacy preferences as the system notification renderer.
  static Future<void> recordPush(Map<String, dynamic> data) async {
    final type = data['type']?.toString().trim() ?? '';
    if (type.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final storedAccount =
        (prefs.getString('novyn_notification_account') ?? '').trim().toLowerCase();
    final recipient = (data['recipient']?.toString() ?? '').trim().toLowerCase();
    final account = storedAccount.isNotEmpty ? storedAccount : recipient;
    if (account.isEmpty || (recipient.isNotEmpty && recipient != account)) return;

    final sender = (data['from']?.toString() ??
            data['chat']?.toString() ??
            data['caller']?.toString() ??
            '')
        .trim();
    final now = DateTime.now();
    DateTime createdAt = now;
    final rawDate = data['createdAt']?.toString() ??
        data['timestamp']?.toString() ??
        data['sentAt']?.toString();
    if (rawDate != null) {
      final parsed = DateTime.tryParse(rawDate);
      final numeric = int.tryParse(rawDate);
      if (parsed != null) {
        createdAt = parsed.toLocal();
      } else if (numeric != null && numeric > 0) {
        createdAt = DateTime.fromMillisecondsSinceEpoch(
          numeric < 100000000000 ? numeric * 1000 : numeric,
        );
      }
    }

    final eventId = data['eventId']?.toString().trim() ?? '';
    final messageId = data['messageId']?.toString().trim() ?? '';
    final callId = data['callId']?.toString().trim() ?? '';
    final isGroup = data['kind']?.toString().toLowerCase() == 'group';
    final inbox = instance;
    switch (type) {
      case 'message':
        final chatId = (data['chat']?.toString() ?? sender).trim();
        if (chatId.isEmpty) return;
        final previewsAllowed = (prefs.getBool('message_preview') ?? true) &&
            prefs.getBool('app_lock_enabled') != true &&
            prefs.getBool('hide_notification_content') != true &&
            data['previewEnabled']?.toString() != '0';
        final generic = isGroup ? 'New group message' : 'You have a new message';
        final preview = data['body']?.toString().trim() ?? '';
        final body = previewsAllowed &&
                preview.isNotEmpty &&
                preview != 'New message' &&
                preview != 'You have a new message'
            ? preview
            : generic;
        final id = messageId.isNotEmpty
            ? 'message:$messageId'
            : eventId.isNotEmpty
                ? 'message:$eventId'
                : 'message:${chatId.toLowerCase()}:${createdAt.millisecondsSinceEpoch}';
        await inbox.record(
          account: account,
          id: id,
          category: InboxNotificationCategory.message,
          type: type,
          title: data['fromDisplayName']?.toString().trim().isNotEmpty == true
              ? data['fromDisplayName'].toString().trim()
              : chatId,
          body: body,
          createdAt: createdAt,
          username: chatId,
          chatId: chatId,
          isGroup: isGroup,
        );
        return;
      case 'call':
        final callStatus = data['callStatus']?.toString().toLowerCase() ?? 'missed';
        if (callStatus != 'missed') return;
        final caller = (data['chat']?.toString() ?? sender).trim();
        if (caller.isEmpty || caller.toLowerCase() == account) return;
        final isVideo = data['isVideo']?.toString() == '1' ||
            data['isVideo']?.toString().toLowerCase() == 'true';
        await inbox.record(
          account: account,
          id: callId.isNotEmpty
              ? 'call:$callId'
              : eventId.isNotEmpty
                  ? 'call:$eventId'
                  : 'call:${caller.toLowerCase()}:${createdAt.millisecondsSinceEpoch}',
          category: InboxNotificationCategory.call,
          type: isVideo ? 'missed_video_call' : 'missed_voice_call',
          title: isVideo ? 'Missed video call' : 'Missed call',
          body: caller,
          createdAt: createdAt,
          username: caller,
        );
        return;
      case 'friend_request':
      case 'friend_request_accepted':
      case 'friend_request_declined':
        final isRequest = type == 'friend_request';
        final actor = sender.isEmpty ? 'A Novyn user' : sender;
        final title = data['title']?.toString().trim().isNotEmpty == true
            ? data['title'].toString().trim()
            : actor;
        final body = data['body']?.toString().trim().isNotEmpty == true
            ? data['body'].toString().trim()
            : switch (type) {
                'friend_request' => 'sent you a friend request',
                'friend_request_accepted' => 'accepted your friend request',
                _ => 'declined your friend request',
              };
        await inbox.record(
          account: account,
          id: eventId.isNotEmpty
              ? 'social:$eventId'
              : 'social:$type:${actor.toLowerCase()}:${createdAt.millisecondsSinceEpoch}',
          category: InboxNotificationCategory.request,
          type: type,
          title: title,
          body: body,
          createdAt: createdAt,
          username: actor,
        );
        if (!isRequest) return;
        return;
      case 'group_invite':
      case 'group_member_added':
      case 'game_invitation':
      case 'game_result':
        final title = data['title']?.toString().trim().isNotEmpty == true
            ? data['title'].toString().trim()
            : type == 'group_invite'
                ? 'Group invitation'
                : type == 'game_invitation'
                    ? 'Game invitation'
                    : type == 'game_result'
                        ? 'Game result'
                        : 'Group update';
        final body = data['body']?.toString().trim().isNotEmpty == true
            ? data['body'].toString().trim()
            : type == 'group_invite'
                ? 'You were invited to a group'
                : type == 'game_invitation'
                    ? 'You have a new game invitation'
                    : type == 'game_result'
                        ? 'A game has finished'
                        : 'You were added to a group';
        final chatId = data['chat']?.toString().trim() ?? '';
        await inbox.record(
          account: account,
          id: eventId.isNotEmpty
              ? 'activity:$eventId'
              : 'activity:$type:${chatId.toLowerCase()}:${createdAt.millisecondsSinceEpoch}',
          category: InboxNotificationCategory.activity,
          type: type,
          title: title,
          body: body,
          createdAt: createdAt,
          username: sender,
          chatId: chatId,
          isGroup: true,
        );
        return;
      case 'security_alert':
      case 'new_device_login':
        await inbox.record(
          account: account,
          id: eventId.isNotEmpty
              ? 'security:$eventId'
              : 'security:$type:${createdAt.millisecondsSinceEpoch}',
          category: InboxNotificationCategory.security,
          type: type,
          title: data['title']?.toString() ?? 'Security alert',
          body: data['body']?.toString() ?? 'Review your account security.',
          createdAt: createdAt,
        );
        return;
      default:
        return;
    }
  }

  Future<void> markRead(String id) => _updateItem(
        id,
        (item) => item.copyWith(isRead: true),
      );

  Future<void> markAllRead() => _mutateCurrent(
        (items) => items.map((item) => item.copyWith(isRead: true)).toList(),
      );

  Future<void> clear(String id) => _mutateCurrent(
        (items) => items.where((item) => item.id != id).toList(),
      );

  Future<void> clearAll() => _mutateCurrent((_) => <InboxNotification>[]);

  Future<void> markActionHandled(
    String id, {
    required String body,
  }) =>
      _updateItem(
        id,
        (item) => item.copyWith(
          body: body,
          isRead: true,
          actionHandled: true,
        ),
      );

  Future<void> _updateItem(
    String id,
    InboxNotification Function(InboxNotification) update,
  ) =>
      _mutateCurrent(
        (items) => items
            .map((item) => item.id == id ? update(item) : item)
            .toList(),
      );

  Future<void> _mutateCurrent(
    List<InboxNotification> Function(List<InboxNotification>) mutate,
  ) {
    final account = _activeAccount;
    if (account == null || account.isEmpty) return Future<void>.value();
    return _mutateAccount(account, mutate);
  }
}
