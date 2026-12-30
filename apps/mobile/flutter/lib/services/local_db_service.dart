import 'dart:convert';
import 'package:hive_flutter/hive_flutter.dart';
import '../models/chat_models.dart';
import '../models/user_model.dart';
import '../models/chat_preview.dart';
import '../screens/chats/chats_screen.dart';
import '../utils/message_pagination.dart';

/// Local database service using Hive for instant loads and offline support
class LocalDbService {
  static Box<Message>? _messagesBox;
  static Box? _chatsBox;
  static Box<UserModel>? _usersBox;
  static Box? _metaBox; // For metadata like last sync time

  static bool _isInitialized = false;
  static Future<void>? _initFuture;
  static String _accountSuffix = '';

  // Keep the ID map for direct lookups and lazily build an ordered index
  // only for chats that are opened. Repeated opens then read the latest page
  // without sorting the conversation again.
  static final Map<String, Map<String, Message>> _messagesByChatId = {};
  static final Map<String, List<Message>> _orderedMessagesByChatId = {};

  static List<Message> _orderedMessagesForChat(String chatId) {
    return _orderedMessagesByChatId.putIfAbsent(chatId, () {
      final ordered =
          (_messagesByChatId[chatId]?.values ?? const <Message>[]).toList();
      ordered.sort(compareMessagesChronologically);
      return ordered;
    });
  }

  static String _boxName(String base) =>
      _accountSuffix.isEmpty ? base : '${base}_$_accountSuffix';

  static String _scopedBoxName(String base, String owner) {
    final suffix = base64Url.encode(utf8.encode(owner)).replaceAll('=', '');
    return '${base}_$suffix';
  }

  // HiveObject instances are attached to the box they were read from. A
  // username migration must create detached model copies before writing them
  // into the destination account's boxes.
  static Message _copyMessage(
    Message message, {
    String? oldUsername,
    String? newUsername,
  }) {
    final oldOwner = oldUsername?.trim().toLowerCase();
    final newOwner = newUsername?.trim() ?? '';
    String migrateOwner(String value) =>
        oldOwner != null &&
                newOwner.isNotEmpty &&
                value.trim().toLowerCase() == oldOwner
            ? newOwner
            : value;

    return Message(
        id: message.id,
        text: message.text,
        time: message.time,
        isFromMe: message.isFromMe,
        chatId: message.chatId,
        senderId: migrateOwner(message.senderId),
        createdAt: message.createdAt,
        reactions: Map<String, String>.from(message.reactions),
        replyToId: message.replyToId,
        replyToText: message.replyToText,
        replyToSender: message.replyToSender == null
            ? null
            : migrateOwner(message.replyToSender!),
        edited: message.edited,
        isEncrypted: message.isEncrypted,
        ciphertext: message.ciphertext,
        iv: message.iv,
        attachment: message.attachment == null
            ? null
            : Map<String, dynamic>.from(
                _cloneHiveValue(message.attachment) as Map),
        poll: message.poll == null
            ? null
            : Map<String, dynamic>.from(
                _cloneHiveValue(message.poll) as Map),
        pinnedAt: message.pinnedAt,
        pinnedBy: message.pinnedBy == null
            ? null
            : migrateOwner(message.pinnedBy!),
        riddle: message.riddle == null
            ? null
            : Map<String, dynamic>.from(
                _cloneHiveValue(message.riddle) as Map),
        game: message.game == null
            ? null
            : Map<String, dynamic>.from(
                _cloneHiveValue(message.game) as Map),
        senderPublicKey: message.senderPublicKey,
        expiresAt: message.expiresAt,
      );
  }

  static UserModel _copyUser(UserModel user) => UserModel(
        uid: user.uid,
        name: user.name,
        username: user.username,
        email: user.email,
        bio: user.bio,
        age: user.age,
        gender: user.gender,
        createdAt: user.createdAt,
        isOnline: user.isOnline,
        lastSeen: user.lastSeen,
        status: user.status,
        photoUrl: user.photoUrl,
        lastSeenVisibility: user.lastSeenVisibility,
        profilePhotoVisibility: user.profilePhotoVisibility,
        readReceipts: user.readReceipts,
        canMessage: user.canMessage,
        messageUnavailableReason: user.messageUnavailableReason,
      );

  static Chat _copyChat(Chat chat) => Chat(
        id: chat.id,
        name: chat.name,
        lastMessage: chat.lastMessage,
        time: chat.time,
        unreadCount: chat.unreadCount,
        avatarUrl: chat.avatarUrl,
        isOnline: chat.isOnline,
        isGroup: chat.isGroup,
        memberIds: List<String>.from(chat.memberIds),
      );

  static dynamic _cloneHiveValue(dynamic value) {
    if (value is Message) return _copyMessage(value);
    if (value is UserModel) return _copyUser(value);
    if (value is Chat) return _copyChat(value);
    if (value is Map) {
      return value.map(
        (key, entryValue) => MapEntry(key, _cloneHiveValue(entryValue)),
      );
    }
    if (value is List) {
      return value.map(_cloneHiveValue).toList(growable: true);
    }
    if (value is Set) {
      return value.map(_cloneHiveValue).toSet();
    }
    return value;
  }

  /// Initialize all Hive boxes once, including a one-time per-chat message index.
  static Future<void> init() {
    if (_isInitialized) return Future<void>.value();
    return _initFuture ??= _initialize();
  }

  static Future<void> _initialize() async {
    try {
      // Check if boxes are already open, if so just use them
      if (Hive.isBoxOpen(_boxName('messages'))) {
        _messagesBox = Hive.box<Message>(_boxName('messages'));
      } else {
        _messagesBox = await Hive.openBox<Message>(_boxName('messages'));
      }

      if (Hive.isBoxOpen(_boxName('chats'))) {
        _chatsBox = Hive.box(_boxName('chats'));
      } else {
        _chatsBox = await Hive.openBox(_boxName('chats'));
      }

      if (Hive.isBoxOpen(_boxName('users'))) {
        _usersBox = Hive.box<UserModel>(_boxName('users'));
      } else {
        _usersBox = await Hive.openBox<UserModel>(_boxName('users'));
      }

      if (Hive.isBoxOpen(_boxName('metadata'))) {
        _metaBox = Hive.box(_boxName('metadata'));
      } else {
        _metaBox = await Hive.openBox(_boxName('metadata'));
      }

      _rebuildMessageIndex();
      _isInitialized = true;
      print('✅ LocalDbService initialized');
    } catch (e) {
      _initFuture = null;
      print('❌ LocalDbService init error: $e');
      // Don't set _isInitialized to true on error
    }
  }

  static void _rebuildMessageIndex() {
    _messagesByChatId.clear();
    _orderedMessagesByChatId.clear();
    final box = _messagesBox;
    if (box == null) return;
    for (final message in box.values) {
      _messagesByChatId.putIfAbsent(
        message.chatId,
        () => <String, Message>{},
      )[message.id] = message;
    }
  }

  static void _indexMessage(Message message) {
    final messagesById = _messagesByChatId.putIfAbsent(
      message.chatId,
      () => <String, Message>{},
    );
    final previous = messagesById[message.id];
    if (previous != null) {
      _orderedMessagesByChatId[previous.chatId]
          ?.removeWhere((item) => item.id == message.id);
    }
    messagesById[message.id] = message;

    // Maintain the ordered cache only after it has been requested. This
    // avoids sorting every conversation during database initialization.
    final ordered = _orderedMessagesByChatId[message.chatId];
    if (ordered != null) {
      ordered.insert(messageInsertionIndex(ordered, message), message);
    }
  }

  static void _removeIndexedMessage(Message? message) {
    if (message == null) return;
    final messages = _messagesByChatId[message.chatId];
    messages?.remove(message.id);
    if (messages != null && messages.isEmpty) {
      _messagesByChatId.remove(message.chatId);
    }
    _orderedMessagesByChatId[message.chatId]
        ?.removeWhere((item) => item.id == message.id);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MESSAGES
  // ══════════════════════════════════════════════════════════════════════════

  /// Save a single message to local DB
  static Future<void> saveMessage(Message message) async {
    await _ensureInit();
    try {
      final box = _messagesBox;
      if (box == null) return;
      final previous = box.get(message.id);
      await box.put(message.id, message);
      if (previous != null && previous.chatId != message.chatId) {
        _removeIndexedMessage(previous);
      }
      _indexMessage(message);
    } catch (e) {
      print('Error saving message: $e');
    }
  }

  /// Save multiple messages (bulk insert)
  static Future<void> saveMessages(List<Message> messages) async {
    await _ensureInit();
    try {
      final box = _messagesBox;
      if (box == null) return;
      final map = {for (var message in messages) message.id: message};
      for (final message in map.values) {
        final previous = box.get(message.id);
        if (previous != null && previous.chatId != message.chatId) {
          _removeIndexedMessage(previous);
        }
      }
      await box.putAll(map);
      for (final message in map.values) {
        _indexMessage(message);
      }
    } catch (e) {
      print('Error saving messages: $e');
    }
  }

  /// Get the latest page from the cached chronological index.
  static Future<List<Message>> getMessages(String chatId, {int limit = 50}) async {
    await _ensureInit();
    try {
      return latestMessagesPageFromOrdered(
        _orderedMessagesForChat(chatId),
        limit: limit,
      );
    } catch (e) {
      print('Error getting messages: $e');
      return [];
    }
  }

  /// Get the nearest older page using a composite timestamp + message-ID cursor.
  static Future<List<Message>> getOlderMessages(
    String chatId,
    DateTime before, {
    String? beforeId,
    int limit = 30,
  }) async {
    await _ensureInit();
    try {
      return olderMessagesPageFromOrdered(
        _orderedMessagesForChat(chatId),
        before,
        beforeId: beforeId,
        limit: limit,
      );
    } catch (e) {
      print('Error getting older messages: $e');
      return [];
    }
  }

  /// Update a message (for edits, reactions, etc.)
  static Future<void> updateMessage(String messageId, Message updated) async {
    await _ensureInit();
    try {
      final box = _messagesBox;
      if (box == null) return;
      final previous = box.get(messageId);
      await box.put(messageId, updated);
      if (previous != null && previous.chatId != updated.chatId) {
        _removeIndexedMessage(previous);
      }
      _indexMessage(updated);
    } catch (e) {
      print('Error updating message: $e');
    }
  }

  /// Delete a message
  static Future<void> deleteMessage(String messageId) async {
    await _ensureInit();
    try {
      final box = _messagesBox;
      if (box == null) return;
      final previous = box.get(messageId);
      await box.delete(messageId);
      _removeIndexedMessage(previous);
    } catch (e) {
      print('Error deleting message: $e');
    }
  }

  /// Get message count for a chat
  static Future<int> getMessageCount(String chatId) async {
    await _ensureInit();
    try {
      return _messagesByChatId[chatId]?.length ?? 0;
    } catch (e) {
      print('Error getting message count: $e');
      return 0;
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CHATS
  // ══════════════════════════════════════════════════════════════════════════

  /// Save chat preview
  static Future<void> saveChat(ChatPreview chat) async {
    await _ensureInit();
    try {
      await _chatsBox?.put(chat.chatId, {
        'chatId': chat.chatId,
        'peerUid': chat.peerUid,
        'lastMessage': chat.lastMessage,
        'lastMessageId': chat.lastMessageId,
        'lastMessageFrom': chat.lastMessageFrom,
        'lastMessageDeliveredAt': chat.lastMessageDeliveredAt?.toIso8601String(),
        'lastMessageSeenAt': chat.lastMessageSeenAt?.toIso8601String(),
        'lastTime': chat.lastTime.toIso8601String(),
        'unreadCount': chat.unreadCount,
        'isPinned': chat.isPinned,
        'isArchived': chat.isArchived,
        'isGroup': chat.isGroup,
      });
    } catch (e) {
      print('Error saving chat: $e');
    }
  }

  /// Save multiple chats (bulk insert)
  static Future<void> saveChats(List<ChatPreview> chats) async {
    await _ensureInit();
    try {
      final map = {
        for (var c in chats) c.chatId: {
          'chatId': c.chatId,
          'peerUid': c.peerUid,
          'lastMessage': c.lastMessage,
          'lastMessageId': c.lastMessageId,
          'lastMessageFrom': c.lastMessageFrom,
          'lastMessageDeliveredAt': c.lastMessageDeliveredAt?.toIso8601String(),
          'lastMessageSeenAt': c.lastMessageSeenAt?.toIso8601String(),
          'lastTime': c.lastTime.toIso8601String(),
          'unreadCount': c.unreadCount,
          'isPinned': c.isPinned,
          'isArchived': c.isArchived,
          'isGroup': c.isGroup,
        }
      };
      await _chatsBox?.putAll(map);
    } catch (e) {
      print('Error saving chats: $e');
    }
  }

  /// Get all chats (returns raw data, needs user profiles)
  static Future<List<Map<String, dynamic>>> getChats() async {
    await _ensureInit();
    try {
      final chats = _chatsBox?.values
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList() ?? [];
      
      // Sort by lastTime (newest first)
      chats.sort((a, b) {
        final aTime = DateTime.tryParse(a['lastTime'] ?? '') ?? DateTime(2000);
        final bTime = DateTime.tryParse(b['lastTime'] ?? '') ?? DateTime(2000);
        return bTime.compareTo(aTime);
      });
      
      return chats;
    } catch (e) {
      print('Error getting chats: $e');
      return [];
    }
  }

  /// Update chat preview (last message, unread count)
  static Future<void> updateChat(String chatId, {
    String? lastMessage,
    DateTime? lastTime,
    int? unreadCount,
    bool? isPinned,
    bool? isArchived,
  }) async {
    await _ensureInit();
    try {
      final existing = _chatsBox?.get(chatId);
      if (existing != null) {
        final updated = Map<String, dynamic>.from(existing as Map);
        if (lastMessage != null) updated['lastMessage'] = lastMessage;
        if (lastTime != null) updated['lastTime'] = lastTime.toIso8601String();
        if (unreadCount != null) updated['unreadCount'] = unreadCount;
        if (isPinned != null) updated['isPinned'] = isPinned;
        if (isArchived != null) updated['isArchived'] = isArchived;
        await _chatsBox?.put(chatId, updated);
      }
    } catch (e) {
      print('Error updating chat: $e');
    }
  }

  /// Delete a chat
  static Future<void> deleteChat(String chatId) async {
    await _ensureInit();
    try {
      await _chatsBox?.delete(chatId);
      // Also delete all messages in this chat
      final messages = await getMessages(chatId);
      for (final msg in messages) {
        await deleteMessage(msg.id);
      }
    } catch (e) {
      print('Error deleting chat: $e');
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // USERS
  // ══════════════════════════════════════════════════════════════════════════

  /// Save user profile
  static Future<void> saveUser(UserModel user) async {
    await _ensureInit();
    try {
      await _usersBox?.put(user.uid, user);
    } catch (e) {
      print('Error saving user: $e');
    }
  }

  /// Save multiple users (bulk insert)
  static Future<void> saveUsers(List<UserModel> users) async {
    await _ensureInit();
    try {
      final map = {for (var u in users) u.uid: u};
      await _usersBox?.putAll(map);
    } catch (e) {
      print('Error saving users: $e');
    }
  }

  /// Get user by UID
  static Future<UserModel?> getUser(String uid) async {
    await _ensureInit();
    try {
      return _usersBox?.get(uid);
    } catch (e) {
      print('Error getting user: $e');
      return null;
    }
  }

  /// Get multiple users by UIDs
  static Future<Map<String, UserModel>> getUsers(List<String> uids) async {
    await _ensureInit();
    try {
      final result = <String, UserModel>{};
      for (final uid in uids) {
        final user = _usersBox?.get(uid);
        if (user != null) result[uid] = user;
      }
      return result;
    } catch (e) {
      print('Error getting users: $e');
      return {};
    }
  }

  /// Update user online status
  static Future<void> updateUserStatus(String uid, bool isOnline) async {
    await _ensureInit();
    try {
      final user = _usersBox?.get(uid);
      if (user != null) {
        final updated = user.copyWith(isOnline: isOnline);
        await _usersBox?.put(uid, updated);
      }
    } catch (e) {
      print('Error updating user status: $e');
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // METADATA
  // ══════════════════════════════════════════════════════════════════════════

  /// Switch Hive storage to an isolated namespace for one Novyn account.
  /// The legacy shared boxes are copied only when their recorded owner matches.
  static Future<void> activateAccount(
    String username, {
    List<String> previousUsernames = const <String>[],
  }) async {
    final normalized = username.trim().toLowerCase();
    if (normalized.isEmpty) return;
    await init();
    final currentOwner = _metaBox?.get('account_scope')?.toString();
    final suffix = base64Url.encode(utf8.encode(normalized)).replaceAll('=', '');
    if (_accountSuffix == suffix) {
      await _metaBox?.put('account_scope', normalized);
      await recoverRenamedAccountScopes(normalized, previousUsernames);
      return;
    }

    final oldMessages = (_messagesBox?.values ?? <Message>[])
        .map((message) => _copyMessage(message))
        .toList();
    final oldChats = Map<dynamic, dynamic>.from(
      _cloneHiveValue(_chatsBox?.toMap() ?? <dynamic, dynamic>{}) as Map,
    );
    final oldUsers = <dynamic, UserModel>{
      for (final entry in (_usersBox?.toMap() ?? <dynamic, dynamic>{}).entries)
        if (entry.value is UserModel)
          entry.key: _copyUser(entry.value as UserModel),
    };
    final oldMeta = Map<dynamic, dynamic>.from(
      _cloneHiveValue(_metaBox?.toMap() ?? <dynamic, dynamic>{}) as Map,
    );

    await close();
    _accountSuffix = suffix;
    await init();
    if (!_isInitialized) {
      throw StateError('Could not open the local database for this account.');
    }

    // Preserve the existing cache only for the account that owned it.
    // Never guess the owner of an unscoped legacy cache.
    if (currentOwner != null &&
        currentOwner.trim().toLowerCase() == normalized) {
      if ((_messagesBox?.isEmpty ?? true) && oldMessages.isNotEmpty) {
        await _messagesBox?.putAll({
          for (final message in oldMessages) message.id: message,
        });
      }
      if ((_chatsBox?.isEmpty ?? true) && oldChats.isNotEmpty) {
        await _chatsBox?.putAll(oldChats);
      }
      if ((_usersBox?.isEmpty ?? true) && oldUsers.isNotEmpty) {
        await _usersBox?.putAll(oldUsers);
      }
      if ((_metaBox?.isEmpty ?? true) && oldMeta.isNotEmpty) {
        await _metaBox?.putAll(oldMeta);
      }
    }
    _rebuildMessageIndex();
    await _metaBox?.put('account_scope', normalized);
    await recoverRenamedAccountScopes(normalized, previousUsernames);
  }

  /// Move the active account cache to a renamed Novyn username without
  /// discarding messages, chats, contacts, or pending outbox metadata.
  static Future<void> renameAccountScope(String oldUsername, String newUsername) async {
    final oldOwner = oldUsername.trim().toLowerCase();
    final newOwner = newUsername.trim().toLowerCase();
    if (oldOwner.isEmpty || newOwner.isEmpty || oldOwner == newOwner) return;
    await _ensureInit();
    final currentOwner = _metaBox?.get('account_scope')?.toString().trim().toLowerCase();
    if (currentOwner != oldOwner) {
      throw StateError('The active local cache does not belong to the old username.');
    }

    // Snapshot detached values while the old boxes are still open. The
    // original account boxes are deliberately retained as a recovery copy.
    final oldMessages =
        (_messagesBox?.values ?? <Message>[]).map(_copyMessage).toList();
    final oldChats = Map<dynamic, dynamic>.from(
      _cloneHiveValue(_chatsBox?.toMap() ?? <dynamic, dynamic>{}) as Map,
    );
    final oldUsers = <dynamic, UserModel>{
      for (final entry in (_usersBox?.toMap() ?? <dynamic, dynamic>{}).entries)
        if (entry.value is UserModel)
          entry.key: _copyUser(entry.value as UserModel),
    };
    final oldMeta = Map<dynamic, dynamic>.from(
      _cloneHiveValue(_metaBox?.toMap() ?? <dynamic, dynamic>{}) as Map,
    );

    final previousSuffix = _accountSuffix;
    try {
      await close();
      _accountSuffix =
          base64Url.encode(utf8.encode(newOwner)).replaceAll('=', '');
      await init();
      if (!_isInitialized) {
        throw StateError('Could not open the new local account database.');
      }

      final missingMessages = <dynamic, Message>{};
      for (final message in oldMessages) {
        if (!(_messagesBox?.containsKey(message.id) ?? false)) {
          missingMessages[message.id] = _copyMessage(message);
        }
      }
      if (missingMessages.isNotEmpty) {
        await _messagesBox?.putAll(missingMessages);
      }

      final missingChats = <dynamic, dynamic>{};
      for (final entry in oldChats.entries) {
        if (!(_chatsBox?.containsKey(entry.key) ?? false)) {
          missingChats[entry.key] = _cloneHiveValue(entry.value);
        }
      }
      if (missingChats.isNotEmpty) await _chatsBox?.putAll(missingChats);

      final missingUsers = <dynamic, UserModel>{};
      for (final entry in oldUsers.entries) {
        if (!(_usersBox?.containsKey(entry.key) ?? false)) {
          missingUsers[entry.key] = _copyUser(entry.value);
        }
      }
      if (missingUsers.isNotEmpty) await _usersBox?.putAll(missingUsers);

      final missingMeta = <dynamic, dynamic>{};
      for (final entry in oldMeta.entries) {
        if (entry.key == 'account_scope') continue;
        if (!(_metaBox?.containsKey(entry.key) ?? false)) {
          missingMeta[entry.key] = _cloneHiveValue(entry.value);
        }
      }
      if (missingMeta.isNotEmpty) await _metaBox?.putAll(missingMeta);

      final pending = _metaBox?.get(_pendingMessagesKey);
      if (pending is List) {
        final migrated = pending.map((entry) {
          if (entry is! Map) return entry;
          final value = Map<String, dynamic>.from(entry);
          if (value['accountId']?.toString().trim().toLowerCase() == oldOwner) {
            value['accountId'] = newOwner;
          }
          return value;
        }).toList(growable: false);
        await _metaBox?.put(_pendingMessagesKey, migrated);
      }
      await _metaBox?.put('account_scope', newOwner);
      await _metaBox?.put('username_migration_completed_from_$oldOwner', true);
      _rebuildMessageIndex();
    } catch (error) {
      // Do not strand the running app on an empty destination namespace. Any
      // partially copied destination is safe to retry because the source boxes
      // have not been changed or deleted.
      try {
        await close();
        _accountSuffix = previousSuffix;
        await init();
      } catch (restoreError) {
        print('Could not reopen the original local database: $restoreError');
      }
      rethrow;
    }
  }

  /// Rehydrate old local caches after an interrupted username migration.
  /// The backend supplies only aliases that belong to the authenticated user.
  static Future<void> recoverRenamedAccountScopes(
    String username,
    List<String> previousUsernames,
  ) async {
    final newOwner = username.trim().toLowerCase();
    if (newOwner.isEmpty || previousUsernames.isEmpty) return;
    await _ensureInit();

    final oldOwners = previousUsernames
        .map((value) => value.trim().toLowerCase())
        .where((value) =>
            value.isNotEmpty &&
            value != newOwner &&
            RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(value))
        .toSet();

    for (final oldOwner in oldOwners) {
      final recoveredKey = 'username_migration_recovered_from_$oldOwner';
      if (_metaBox?.get(recoveredKey) == true) continue;

      try {
        final oldMetaName = _scopedBoxName('metadata', oldOwner);
        final scopedMeta = Hive.isBoxOpen(oldMetaName)
            ? Hive.box(oldMetaName)
            : await Hive.openBox(oldMetaName);
        var sourceMeta = scopedMeta;
        var oldMessagesName = _scopedBoxName('messages', oldOwner);
        var oldChatsName = _scopedBoxName('chats', oldOwner);
        var oldUsersName = _scopedBoxName('users', oldOwner);
        var sourceOwner =
            sourceMeta.get('account_scope')?.toString().trim().toLowerCase();

        // Older installations may still have the pre-isolation shared boxes.
        // Use them only when their persisted owner exactly matches the
        // authenticated alias returned by the server.
        if (sourceOwner != oldOwner) {
          final legacyMeta = Hive.isBoxOpen('metadata')
              ? Hive.box('metadata')
              : await Hive.openBox('metadata');
          sourceOwner =
              legacyMeta.get('account_scope')?.toString().trim().toLowerCase();
          if (sourceOwner != oldOwner) continue;
          sourceMeta = legacyMeta;
          oldMessagesName = 'messages';
          oldChatsName = 'chats';
          oldUsersName = 'users';
        }

        final sourceMessages = Hive.isBoxOpen(oldMessagesName)
            ? Hive.box<Message>(oldMessagesName)
            : await Hive.openBox<Message>(oldMessagesName);
        final sourceChats = Hive.isBoxOpen(oldChatsName)
            ? Hive.box(oldChatsName)
            : await Hive.openBox(oldChatsName);
        final sourceUsers = Hive.isBoxOpen(oldUsersName)
            ? Hive.box<UserModel>(oldUsersName)
            : await Hive.openBox<UserModel>(oldUsersName);

        final messages = sourceMessages.values
            .map((message) => _copyMessage(
                  message,
                  oldUsername: oldOwner,
                  newUsername: newOwner,
                ))
            .toList();
        final chats = Map<dynamic, dynamic>.from(
          _cloneHiveValue(sourceChats.toMap()) as Map,
        );
        final users = <dynamic, UserModel>{
          for (final entry in sourceUsers.toMap().entries)
            entry.key: _copyUser(entry.value),
        };
        final metadata = Map<dynamic, dynamic>.from(
          _cloneHiveValue(sourceMeta.toMap()) as Map,
        );

        final missingMessages = <dynamic, Message>{};
        for (final message in messages) {
          if (!(_messagesBox?.containsKey(message.id) ?? false)) {
            missingMessages[message.id] = _copyMessage(message);
          }
        }
        if (missingMessages.isNotEmpty) {
          await _messagesBox?.putAll(missingMessages);
        }

        final missingChats = <dynamic, dynamic>{};
        for (final entry in chats.entries) {
          if (!(_chatsBox?.containsKey(entry.key) ?? false)) {
            missingChats[entry.key] = _cloneHiveValue(entry.value);
          }
        }
        if (missingChats.isNotEmpty) await _chatsBox?.putAll(missingChats);

        final missingUsers = <dynamic, UserModel>{};
        for (final entry in users.entries) {
          if (!(_usersBox?.containsKey(entry.key) ?? false)) {
            missingUsers[entry.key] = _copyUser(entry.value);
          }
        }
        if (missingUsers.isNotEmpty) await _usersBox?.putAll(missingUsers);

        final missingMeta = <dynamic, dynamic>{};
        for (final entry in metadata.entries) {
          if (entry.key == 'account_scope') continue;
          if (!(_metaBox?.containsKey(entry.key) ?? false)) {
            missingMeta[entry.key] = _cloneHiveValue(entry.value);
          }
        }
        if (missingMeta.isNotEmpty) await _metaBox?.putAll(missingMeta);

        final pending = _metaBox?.get(_pendingMessagesKey);
        if (pending is List) {
          final migrated = pending.map((entry) {
            if (entry is! Map) return entry;
            final value = Map<String, dynamic>.from(entry);
            if (value['accountId']?.toString().trim().toLowerCase() ==
                oldOwner) {
              value['accountId'] = newOwner;
            }
            return value;
          }).toList(growable: false);
          await _metaBox?.put(_pendingMessagesKey, migrated);
        }

        await _metaBox?.put('account_scope', newOwner);
        await _metaBox?.put(recoveredKey, true);
        _rebuildMessageIndex();
        print(
          'Recovered ${messages.length} local message(s) from the previous username namespace.',
        );
      } catch (error) {
        // Keep the source intact and allow the next authenticated session to
        // retry. Recovery is intentionally non-destructive.
        print('Local cache recovery from $oldOwner failed: $error');
      }
    }
  }

  /// Account owner for the active isolated local cache.
  static Future<String?> getAccountScope() async {
    await _ensureInit();
    return _metaBox?.get('account_scope')?.toString();
  }

  static Future<void> setAccountScope(String username) async {
    await _ensureInit();
    final owner = username.trim().toLowerCase();
    await _metaBox?.put('account_scope', owner);
    await _metaBox?.put('account_username', owner);
  }

  /// Public handle is metadata only. The actual local database namespace is
  /// the immutable account ID, so changing a username never changes ownership.
  static Future<void> setAccountUsername(String username) async {
    await _ensureInit();
    final handle = username.trim().toLowerCase();
    if (handle.isNotEmpty) {
      await _metaBox?.put('account_username', handle);
    }
  }

  static const String _pendingMessagesKey = 'pending_messages_v1';
  static const String _callLogsKey = 'call_logs_v1';
  static const String _callLogsClearedAtKey = 'call_logs_cleared_at_v1';

  /// Read the active account's last call-history snapshot without network access.
  static Future<List<Map<String, dynamic>>> getCallLogs(String username) async {
    await _ensureInit();
    final account = username.trim().toLowerCase();
    if (account.isEmpty ||
        _metaBox?.get('account_scope')?.toString().trim().toLowerCase() != account) {
      return <Map<String, dynamic>>[];
    }
    try {
      final raw = _metaBox?.get(_callLogsKey);
      if (raw is! List) return <Map<String, dynamic>>[];
      return raw
          .whereType<Map>()
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList(growable: false);
    } catch (error) {
      print('Error reading cached call logs: $error');
      return <Map<String, dynamic>>[];
    }
  }

  /// Replace the account's cached snapshot after a successful server response.
  /// A local clear-history watermark prevents older server entries reappearing.
  static Future<void> saveCallLogs(
    String username,
    List<Map<String, dynamic>> logs,
  ) async {
    await _ensureInit();
    final account = username.trim().toLowerCase();
    if (account.isEmpty ||
        _metaBox?.get('account_scope')?.toString().trim().toLowerCase() != account) {
      throw StateError('The active local database belongs to another account.');
    }
    final clearedAt = DateTime.tryParse(
      _metaBox?.get(_callLogsClearedAtKey)?.toString() ?? '',
    );
    final byId = <String, Map<String, dynamic>>{};
    for (final source in logs) {
      final log = Map<String, dynamic>.from(source);
      if (clearedAt != null) {
        final createdAt = DateTime.tryParse(log['createdAt']?.toString() ?? '');
        if (createdAt == null || !createdAt.isAfter(clearedAt)) continue;
      }
      final callId = log['callId']?.toString().trim() ?? '';
      final fallbackId = [
        log['callerId'], log['receiverId'], log['createdAt'],
        log['type'], log['status'],
      ].join('|');
      byId[callId.isNotEmpty ? callId : fallbackId] = log;
    }
    final snapshot = byId.values.toList()
      ..sort((a, b) {
        final aTime = DateTime.tryParse(a['createdAt']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = DateTime.tryParse(b['createdAt']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime);
      });
    await _metaBox?.put(_callLogsKey, snapshot.take(500).toList());
  }

  /// Clear call history on this device; newer calls can still sync afterwards.
  static Future<void> clearCallLogs(String username) async {
    await _ensureInit();
    final account = username.trim().toLowerCase();
    if (account.isEmpty ||
        _metaBox?.get('account_scope')?.toString().trim().toLowerCase() != account) {
      throw StateError('The active local database belongs to another account.');
    }
    await _metaBox?.put(_callLogsClearedAtKey, DateTime.now().toUtc().toIso8601String());
    await _metaBox?.put(_callLogsKey, <Map<String, dynamic>>[]);
  }

  /// Read the durable outbox from the active account's Hive metadata box.
  static Future<List<Map<String, dynamic>>> getPendingMessages(String username) async {
    await _ensureInit();
    final account = username.trim().toLowerCase();
    if (_metaBox?.get('account_scope')?.toString().trim().toLowerCase() != account) {
      return <Map<String, dynamic>>[];
    }
    try {
      final raw = _metaBox?.get(_pendingMessagesKey);
      if (raw is! List) return <Map<String, dynamic>>[];
      return raw
          .whereType<Map>()
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList(growable: false);
    } catch (error) {
      print('Error reading pending messages: $error');
      return <Map<String, dynamic>>[];
    }
  }

  /// Atomically replace the active account's durable outbox snapshot.
  static Future<void> savePendingMessages(
    String username,
    List<Map<String, dynamic>> messages,
  ) async {
    await _ensureInit();
    final account = username.trim().toLowerCase();
    if (_metaBox?.get('account_scope')?.toString().trim().toLowerCase() != account) {
      throw StateError('The active local database belongs to another account.');
    }
    if (messages.length > 1000) {
      throw StateError('The pending message queue is full.');
    }
    final snapshot = messages
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList(growable: false);
    await _metaBox?.put(_pendingMessagesKey, snapshot);
  }

  static String _messageStatusKey(String chatId) =>
      'message_status_${chatId.trim().toLowerCase()}';

  static Future<Map<String, Map<String, dynamic>>> getMessageStatuses(
    String chatId,
  ) async {
    await _ensureInit();
    final raw = _metaBox?.get(_messageStatusKey(chatId));
    if (raw is! Map) return <String, Map<String, dynamic>>{};
    return <String, Map<String, dynamic>>{
      for (final entry in raw.entries)
        if (entry.value is Map)
          entry.key.toString(): Map<String, dynamic>.from(entry.value as Map),
    };
  }

  static Future<void> saveMessageStatuses(
    String chatId,
    Map<String, Map<String, dynamic>> statuses,
  ) async {
    await _ensureInit();
    final current = await getMessageStatuses(chatId);
    current.addAll(statuses);
    if (current.length > 2000) {
      final oldestIds = current.entries.toList()
        ..sort((a, b) => (DateTime.tryParse(
                  a.value['updatedAt']?.toString() ?? '',
                ) ??
                DateTime(2000))
            .compareTo(DateTime.tryParse(
                  b.value['updatedAt']?.toString() ?? '',
                ) ??
                DateTime(2000)));
      for (final entry in oldestIds.take(current.length - 2000)) {
        current.remove(entry.key);
      }
    }
    await _metaBox?.put(_messageStatusKey(chatId), current);
  }

  static Future<Message?> getMessageById(String messageId) async {
    await _ensureInit();
    return _messagesBox?.get(messageId);
  }

  static String _chatWallpaperCacheKey(
    String chatId, {
    required bool isGroup,
  }) {
    final normalized = chatId.trim().toLowerCase();
    final encoded = base64Url.encode(utf8.encode(normalized)).replaceAll('=', '');
    return 'chat_wallpaper_v1_${isGroup ? 'group' : 'friend'}_$encoded';
  }

  /// Synchronous cache-first read used before the chat's first frame is built.
  /// The active account owns a separate Hive metadata box, so wallpapers never
  /// leak between signed-in accounts on this device.
  static String? getCachedChatWallpaperSync(
    String chatId, {
    bool isGroup = false,
  }) {
    if (!_isInitialized || chatId.trim().isEmpty) return null;
    final value = _metaBox?.get(
      _chatWallpaperCacheKey(chatId, isGroup: isGroup),
    );
    return value is String ? value : null;
  }

  /// Persist the last confirmed wallpaper for instant restoration on next open.
  static Future<void> saveChatWallpaper(
    String chatId,
    String wallpaper, {
    bool isGroup = false,
  }) async {
    await _ensureInit();
    if (chatId.trim().isEmpty) return;
    await _metaBox?.put(
      _chatWallpaperCacheKey(chatId, isGroup: isGroup),
      wallpaper,
    );
  }

  static String _historyBackfillKey(String chatId, {required bool isGroup}) {
    final normalized = chatId.trim().toLowerCase();
    final encoded = base64Url.encode(utf8.encode(normalized)).replaceAll('=', '');
    return 'history_backfill_v1_${isGroup ? 'group' : 'friend'}_$encoded';
  }

  /// Resume interrupted history backfills and avoid downloading completed
  /// history again. Metadata lives in the signed-in account's private Hive box.
  static Future<Map<String, dynamic>> getHistoryBackfillState(
    String chatId, {
    required bool isGroup,
  }) async {
    await _ensureInit();
    final value = _metaBox?.get(_historyBackfillKey(chatId, isGroup: isGroup));
    if (value is Map) return Map<String, dynamic>.from(value);
    return const <String, dynamic>{};
  }

  static Future<void> saveHistoryBackfillState(
    String chatId,
    Map<String, dynamic> state, {
    required bool isGroup,
  }) async {
    await _ensureInit();
    if (chatId.trim().isEmpty) return;
    await _metaBox?.put(
      _historyBackfillKey(chatId, isGroup: isGroup),
      Map<String, dynamic>.from(state),
    );
  }

  /// Set last sync time for a chat
  static Future<void> setLastSync(String chatId, DateTime time) async {
    await _ensureInit();
    try {
      await _metaBox?.put('sync_$chatId', time.toIso8601String());
    } catch (e) {
      print('Error setting last sync: $e');
    }
  }

  /// Get last sync time for a chat
  static Future<DateTime?> getLastSync(String chatId) async {
    await _ensureInit();
    try {
      final str = _metaBox?.get('sync_$chatId');
      return str != null ? DateTime.tryParse(str) : null;
    } catch (e) {
      print('Error getting last sync: $e');
      return null;
    }
  }

  /// Set app-wide last sync time
  static Future<void> setGlobalLastSync(DateTime time) async {
    await _ensureInit();
    try {
      await _metaBox?.put('global_sync', time.toIso8601String());
    } catch (e) {
      print('Error setting global sync: $e');
    }
  }

  /// Get app-wide last sync time
  static Future<DateTime?> getGlobalLastSync() async {
    await _ensureInit();
    try {
      final str = _metaBox?.get('global_sync');
      return str != null ? DateTime.tryParse(str) : null;
    } catch (e) {
      print('Error getting global sync: $e');
      return null;
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // UTILITIES
  // ══════════════════════════════════════════════════════════════════════════

  /// Clear all data (logout)
  static Future<void> clearAll() async {
    await _ensureInit();
    try {
      await _messagesBox?.clear();
      _messagesByChatId.clear();
      _orderedMessagesByChatId.clear();
      await _chatsBox?.clear();
      await _usersBox?.clear();
      await _metaBox?.clear();
      print('✅ Local database cleared');
    } catch (e) {
      print('Error clearing database: $e');
    }
  }

  /// Export only the active account's local chat cache for a user-controlled backup.
  static Future<Map<String, dynamic>> exportChatBackupData() async {
    await _ensureInit();
    final owner = await getAccountScope();
    if (owner == null || owner.isEmpty) {
      throw StateError('No active account is associated with this local chat data.');
    }
    final publicUsername =
        _metaBox?.get('account_username')?.toString().trim().toLowerCase();
    return {
      'username': publicUsername?.isNotEmpty == true ? publicUsername : owner,
      'accountId': owner,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'messages': (_messagesBox?.values ?? <Message>[]).map((m) => {
        'id': m.id, 'text': m.text, 'time': m.time, 'isFromMe': m.isFromMe,
        'chatId': m.chatId, 'senderId': m.senderId,
        'createdAt': m.createdAt.toIso8601String(), 'reactions': m.reactions,
        'replyToId': m.replyToId, 'replyToText': m.replyToText,
        'replyToSender': m.replyToSender, 'edited': m.edited,
        'isEncrypted': m.isEncrypted, 'ciphertext': m.ciphertext, 'iv': m.iv,
        'attachment': m.attachment, 'poll': m.poll, 'pinnedAt': m.pinnedAt,
        'pinnedBy': m.pinnedBy, 'riddle': m.riddle, 'game': m.game,
      }).toList(),
      'chats': (_chatsBox?.toMap() ?? {}).entries.map((e) => {
        'key': e.key.toString(), 'value': Map<String, dynamic>.from(e.value as Map),
      }).toList(),
      'users': (_usersBox?.toMap() ?? {}).entries.map((e) {
        final u = e.value as UserModel;
        return {
          'uid': u.uid, 'name': u.name, 'username': u.username, 'email': u.email,
          'bio': u.bio, 'age': u.age, 'gender': u.gender,
          'createdAt': u.createdAt.toIso8601String(), 'isOnline': u.isOnline,
          'lastSeen': u.lastSeen?.toIso8601String(), 'status': u.status,
          'photoUrl': u.photoUrl, 'lastSeenVisibility': u.lastSeenVisibility,
          'profilePhotoVisibility': u.profilePhotoVisibility, 'readReceipts': u.readReceipts,
        };
      }).toList(),
      'callLogs': await getCallLogs(owner),
    };
  }

  /// Merge a validated backup into the active account without deleting newer local data.
  static Future<Map<String, int>> restoreChatBackupData(Map<String, dynamic> data, String activeAccountId) async {
    await _ensureInit();
    final backupOwner = data['username']?.toString().trim().toLowerCase();
    final backupAccountId = data['accountId']?.toString().trim().toLowerCase();
    final activeOwner = activeAccountId.trim().toLowerCase();
    if (backupOwner == null ||
        backupOwner.isEmpty ||
        (backupAccountId != null &&
            backupAccountId.isNotEmpty &&
            backupAccountId != activeOwner) ||
        await getAccountScope() != activeOwner) {
      throw const FormatException('This backup belongs to a different Novyn account.');
    }
    final rawMessages = data['messages'];
    final rawChats = data['chats'];
    final rawUsers = data['users'];
    final rawCallLogs = data['callLogs'];
    if (rawMessages is! List || rawChats is! List || rawUsers is! List ||
        rawMessages.length > 200000 || rawChats.length > 20000 || rawUsers.length > 20000 ||
        (rawCallLogs != null && (rawCallLogs is! List || rawCallLogs.length > 500))) {
      throw const FormatException('The backup file is invalid or too large.');
    }
    final messages = <String, Message>{};
    for (final raw in rawMessages) {
      if (raw is! Map) throw const FormatException('Invalid message record.');
      final m = Map<String, dynamic>.from(raw);
      final id = m['id']?.toString() ?? '';
      final chatId = m['chatId']?.toString() ?? '';
      if (id.isEmpty || chatId.isEmpty) throw const FormatException('Invalid message record.');
      messages[id] = Message(
        id: id, text: m['text']?.toString() ?? '', time: m['time']?.toString() ?? '',
        isFromMe: m['isFromMe'] == true, chatId: chatId, senderId: m['senderId']?.toString() ?? '',
        createdAt: DateTime.tryParse(m['createdAt']?.toString() ?? '') ?? DateTime.now(),
        reactions: Message.parseReactions(m['reactions']),
        replyToId: m['replyToId']?.toString(), replyToText: m['replyToText']?.toString(),
        replyToSender: m['replyToSender']?.toString(), edited: m['edited'] == true,
        isEncrypted: m['isEncrypted'] == true, ciphertext: m['ciphertext']?.toString(),
        iv: m['iv']?.toString(),
        attachment: m['attachment'] is Map ? Map<String, dynamic>.from(m['attachment']) : null,
        poll: m['poll'] is Map ? Map<String, dynamic>.from(m['poll']) : null,
        pinnedAt: m['pinnedAt']?.toString(), pinnedBy: m['pinnedBy']?.toString(),
        riddle: m['riddle'] is Map ? Map<String, dynamic>.from(m['riddle']) : null,
        game: m['game'] is Map ? Map<String, dynamic>.from(m['game']) : null,
      );
    }
    final chats = <dynamic, dynamic>{};
    for (final raw in rawChats) {
      if (raw is! Map || raw['key'] == null || raw['value'] is! Map) {
        throw const FormatException('Invalid chat record.');
      }
      chats[raw['key']] = Map<String, dynamic>.from(raw['value'] as Map);
    }
    final users = <String, UserModel>{};
    for (final raw in rawUsers) {
      if (raw is! Map) throw const FormatException('Invalid contact record.');
      final u = Map<String, dynamic>.from(raw);
      final uid = u['uid']?.toString() ?? '';
      if (uid.isEmpty) throw const FormatException('Invalid contact record.');
      users[uid] = UserModel(
        uid: uid, name: u['name']?.toString() ?? '', username: u['username']?.toString() ?? '',
        email: u['email']?.toString() ?? '', bio: u['bio']?.toString() ?? '',
        age: u['age'] is num ? (u['age'] as num).toInt() : null,
        gender: u['gender']?.toString() ?? '',
        createdAt: DateTime.tryParse(u['createdAt']?.toString() ?? '') ?? DateTime.now(),
        isOnline: u['isOnline'] == true,
        lastSeen: DateTime.tryParse(u['lastSeen']?.toString() ?? ''),
        status: u['status']?.toString() ?? 'Online', photoUrl: u['photoUrl']?.toString() ?? '',
        lastSeenVisibility: u['lastSeenVisibility']?.toString() ?? 'everyone',
        profilePhotoVisibility: u['profilePhotoVisibility']?.toString() ?? 'everyone',
        readReceipts: u['readReceipts'] != false,
      );
    }
    await _messagesBox?.putAll(messages);
    _rebuildMessageIndex();
    await _chatsBox?.putAll(chats);

    // A backup can contain message history even when its chat-preview cache is
    // missing or from an older schema. Rebuild one durable preview per chat
    // from the newest message in the merged account store so restored threads
    // are immediately discoverable from Chats (not only from New Chat).
    final latestMessagesByChatId = <String, Message>{};
    void considerLatestMessage(Message message) {
      final chatId = message.chatId.trim();
      if (chatId.isEmpty) return;
      final previous = latestMessagesByChatId[chatId];
      // Use the last record on an exact timestamp tie. Backup messages are
      // considered again after the merged store below, so the restored copy
      // wins ties against a stale local record with the same timestamp.
      if (previous == null ||
          !message.createdAt.isBefore(previous.createdAt)) {
        latestMessagesByChatId[chatId] = message;
      }
    }

    for (final message in _messagesBox?.values ?? const <Message>[]) {
      considerLatestMessage(message);
    }
    for (final message in messages.values) {
      considerLatestMessage(message);
    }

    final restoredPreviewRows = <String, Map<String, dynamic>>{};
    for (final entry in latestMessagesByChatId.entries) {
      final chatId = entry.key;
      final message = entry.value;
      final rawExisting = _chatsBox?.get(chatId);
      final existing = rawExisting is Map
          ? Map<String, dynamic>.from(rawExisting)
          : <String, dynamic>{};
      final previousTime =
          DateTime.tryParse(existing['lastTime']?.toString() ?? '');

      var previewText = message.text.trim();
      if (previewText.isEmpty) {
        if (message.attachment != null) {
          previewText = 'Attachment';
        } else if (message.poll != null) {
          previewText = 'Poll';
        } else if (message.game != null) {
          previewText = 'Game';
        } else if (message.riddle != null) {
          previewText = 'Riddle';
        } else if (message.isEncrypted) {
          previewText = 'Encrypted message';
        }
      }

      final previewMatchesLatestMessage =
          existing['lastMessageId']?.toString() == message.id &&
          existing['lastMessage']?.toString() == previewText;
      final useLatestMessage = previousTime == null ||
          message.createdAt.isAfter(previousTime) ||
          (message.createdAt.isAtSameMomentAs(previousTime) &&
              !previewMatchesLatestMessage);

      final existingPeer = existing['peerUid']?.toString().trim() ?? '';
      restoredPreviewRows[chatId] = {
        ...existing,
        'chatId': existing['chatId']?.toString().trim().isNotEmpty == true
            ? existing['chatId'].toString()
            : chatId,
        'peerUid': existingPeer.isNotEmpty ? existingPeer : chatId,
        'lastMessage': useLatestMessage
            ? previewText
            : existing['lastMessage']?.toString() ?? previewText,
        'lastMessageId': useLatestMessage
            ? message.id
            : existing['lastMessageId']?.toString() ?? '',
        'lastMessageFrom': useLatestMessage
            ? message.senderId
            : existing['lastMessageFrom']?.toString() ?? '',
        'lastTime': useLatestMessage
            ? message.createdAt.toIso8601String()
            : existing['lastTime']?.toString() ??
                message.createdAt.toIso8601String(),
        'unreadCount': (existing['unreadCount'] as num?)?.toInt() ?? 0,
        'isPinned': existing['isPinned'] == true,
        'isArchived': existing['isArchived'] == true,
        'isGroup': existing['isGroup'] == true,
      };
    }
    if (restoredPreviewRows.isNotEmpty) {
      await _chatsBox?.putAll(restoredPreviewRows);
    }

    await _usersBox?.putAll(users);
    final callLogs = rawCallLogs is List
        ? rawCallLogs.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList()
        : <Map<String, dynamic>>[];
    if (callLogs.isNotEmpty) {
      final existing = await getCallLogs(activeOwner);
      final merged = <String, Map<String, dynamic>>{};
      for (final log in [...callLogs, ...existing]) {
        final id = log['callId']?.toString().trim();
        final fallback = [log['callerId'], log['receiverId'], log['createdAt'], log['type'], log['status']].join('|');
        merged[(id == null || id.isEmpty) ? fallback : id] = log;
      }
      await saveCallLogs(activeOwner, merged.values.toList());
    }
    return {'messages': messages.length, 'chats': chats.length, 'contacts': users.length, 'callLogs': callLogs.length};
  }

  /// Get database stats
  static Future<Map<String, int>> getStats() async {
    await _ensureInit();
    return {
      'messages': _messagesBox?.length ?? 0,
      'chats': _chatsBox?.length ?? 0,
      'users': _usersBox?.length ?? 0,
    };
  }

  /// Ensure initialization
  static Future<void> _ensureInit() async {
    if (!_isInitialized) {
      await init();
    }
  }

  /// Close all boxes (call on app dispose)
  static Future<void> close() async {
    await _messagesBox?.close();
    await _chatsBox?.close();
    await _usersBox?.close();
    await _metaBox?.close();
    _messagesBox = null;
    _chatsBox = null;
    _usersBox = null;
    _metaBox = null;
    _messagesByChatId.clear();
    _orderedMessagesByChatId.clear();
    _isInitialized = false;
    _initFuture = null;
  }
}
