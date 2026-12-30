import 'dart:async';
import 'package:novyn/services/fast_db_service.dart';
import 'package:novyn/services/local_db_service.dart';
import '../models/chat_models.dart';
import '../models/chat_preview.dart';
import '../models/user_model.dart';
import '../screens/chats/chats_screen.dart';
import '../utils/message_pagination.dart';

/// Hybrid database service that uses:
/// - Drift (SQLite) for fast indexed queries (messages, chats)
/// - Hive for simple key-value storage (users, metadata)
/// 
/// This gives us the best of both worlds:
/// - 3-5x faster queries with Drift indexes
/// - Simple API with Hive for non-query data
class HybridDbService {
  static FastDatabase? _fastDb;
  static bool _isInitialized = false;
  static Future<void>? _initFuture;
  static Future<void> _driftWriteQueue = Future<void>.value();

  /// Initialize both databases
  static Future<void> init() {
    if (_isInitialized) return Future<void>.value();
    return _initFuture ??= _initialize();
  }

  static Future<void> _initialize() async {
    try {
      // Hive and Drift are independent stores; start both without serial waits.
      final stores = await Future.wait<dynamic>([
        LocalDbService.init(),
        FastDbService.database,
      ]);
      _fastDb = stores[1] as FastDatabase;
      _isInitialized = true;
      print('✅ HybridDbService initialized (Drift + Hive)');
    } catch (e) {
      _initFuture = null;
      print('❌ HybridDbService init error: $e');
      rethrow;
    }
  }

  /// Read the complete Hive cache first so opening a chat does not wait for
  /// the secondary indexed store. Drift is warmed in parallel and merged later.
  static Future<List<Message>> getCachedMessages(
    String chatId, {int limit = 50}
  ) async {
    final localReady = LocalDbService.init();
    unawaited(_warmFastStore());
    await localReady;
    return LocalDbService.getMessages(chatId, limit: limit);
  }

  static Future<void> _warmFastStore() async {
    try {
      _fastDb ??= await FastDbService.database;
    } catch (e) {
      print('Drift warm-up failed: $e');
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MESSAGES (using Drift for fast indexed queries)
  // ══════════════════════════════════════════════════════════════════════════

  /// Get messages for a chat - FAST with Drift indexes
  static Future<List<Message>> getMessages(String chatId, {int limit = 50}) async {
    await _ensureInit();
    try {
      // FastDbService already returns models.Message (converted in fast_db_service.dart)
      // Drift provides indexed ordering; Hive retains the complete Message model
      // (including attachments, polls, games and other optional payloads).
      final reads = await Future.wait<List<Message>>([
        _fastDb!.getMessages(chatId, limit: limit),
        LocalDbService.getMessages(chatId, limit: limit),
      ]);
      final indexed = reads[0];
      final complete = reads[1];
      final merged = <String, Message>{
        for (final message in indexed) message.id: message,
        for (final message in complete) message.id: message,
      };
      return latestMessagesPage(merged.values, limit: limit);
    } catch (e) {
      print('Error getting messages: $e');
      return [];
    }
  }

  /// Get older messages (pagination) - FAST with Drift indexes
  static Future<List<Message>> getOlderMessages(
    String chatId,
    DateTime before, {
    String? beforeId,
    int limit = 30,
  }) async {
    await _ensureInit();
    try {
      // Both stores use the same composite cursor and ascending output order.
      final reads = await Future.wait<List<Message>>([
        _fastDb!.getOlderMessages(
          chatId,
          before,
          beforeId: beforeId,
          limit: limit,
        ),
        LocalDbService.getOlderMessages(
          chatId,
          before,
          beforeId: beforeId,
          limit: limit,
        ),
      ]);
      final indexed = reads[0];
      final complete = reads[1];
      final merged = <String, Message>{
        for (final message in indexed) message.id: message,
        for (final message in complete) message.id: message,
      };
      return latestMessagesPage(merged.values, limit: limit);
    } catch (e) {
      print('Error getting older messages: $e');
      return [];
    }
  }

  /// Save a single message - FAST with Drift
  static Future<void> saveMessage(Message message) async {
    await _ensureLocalInit();
    // Hive stores the complete message payload and is the durable first write.
    await LocalDbService.saveMessage(message);
    _queueDriftWrite((db) => db.saveMessage(message));
  }

  /// Save multiple messages (bulk insert) - FAST with Drift
  static Future<void> saveMessages(List<Message> messages) async {
    await _ensureLocalInit();
    final snapshot = List<Message>.unmodifiable(messages);
    await LocalDbService.saveMessages(snapshot);
    _queueDriftWrite((db) => db.saveMessages(snapshot));
  }

  /// Update a message
  static Future<void> updateMessage(String messageId, Message updated) async {
    await _ensureLocalInit();
    await LocalDbService.updateMessage(messageId, updated);
    _queueDriftWrite((db) => db.updateMessage(messageId, updated));
  }

  /// Delete a message
  static Future<void> deleteMessage(String messageId) async {
    await _ensureLocalInit();
    await LocalDbService.deleteMessage(messageId);
    _queueDriftWrite((db) => db.deleteMessage(messageId));
  }

  static Future<Message?> getMessageById(String messageId) async {
    await _ensureLocalInit();
    return LocalDbService.getMessageById(messageId);
  }

  static Future<Map<String, Map<String, dynamic>>> getMessageStatuses(
    String chatId,
  ) async {
    await _ensureLocalInit();
    return LocalDbService.getMessageStatuses(chatId);
  }

  static Future<void> saveMessageStatuses(
    String chatId,
    Map<String, Map<String, dynamic>> statuses,
  ) async {
    await _ensureLocalInit();
    await LocalDbService.saveMessageStatuses(chatId, statuses);
  }

  /// Get message count for a chat
  static Future<int> getMessageCount(String chatId) async {
    await _ensureInit();
    try {
      final driftCount = await _fastDb!.getMessageCount(chatId);
      final hiveCount = await LocalDbService.getMessageCount(chatId);
      return driftCount > hiveCount ? driftCount : hiveCount;
    } catch (e) {
      print('Error getting message count: $e');
      return 0;
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CHATS (using Drift for fast indexed queries)
  // ══════════════════════════════════════════════════════════════════════════

  /// Get all chats - FAST with Drift indexes
  static Future<List<Map<String, dynamic>>> getChats() async {
    await _ensureInit();
    try {
      final driftChats = await _fastDb!.getChats();
      final hiveChats = await LocalDbService.getChats();
      // Hive contains the complete restored chat row, while Drift may still
      // hold a pre-restore copy. Choose by activity time instead of always
      // letting Drift overwrite Hive. On equal timestamps Hive wins because
      // it also carries the message ID, sender and receipt metadata.
      final merged = <String, Map<String, dynamic>>{
        for (final chat in hiveChats)
          if (chat['chatId']?.toString().trim().isNotEmpty == true)
            chat['chatId'].toString(): Map<String, dynamic>.from(chat),
      };

      for (final chat in driftChats) {
        final chatId = chat.chatId;
        final cached = merged[chatId];
        final cachedTime = DateTime.tryParse(
              cached?['lastTime']?.toString() ?? '',
            ) ??
            DateTime(2000);
        if (cached != null && !chat.lastTime.isAfter(cachedTime)) {
          continue;
        }

        // A newer Drift row wins its preview fields, but never carry Hive's
        // message ID/receipt metadata across a different latest-message time.
        merged[chatId] = {
          'chatId': chat.chatId,
          'peerUid': chat.peerUid,
          'lastMessage': chat.lastMessage,
          'lastTime': chat.lastTime.toIso8601String(),
          'unreadCount': chat.unreadCount,
          'isPinned': chat.isPinned,
          'isArchived': chat.isArchived,
          if (cached?.containsKey('isGroup') == true)
            'isGroup': cached!['isGroup'],
        };
      }

      final result = merged.values.toList()
        ..sort((a, b) {
          final aTime = DateTime.tryParse(a['lastTime']?.toString() ?? '') ?? DateTime(2000);
          final bTime = DateTime.tryParse(b['lastTime']?.toString() ?? '') ?? DateTime(2000);
          return bTime.compareTo(aTime);
        });
      return result;
    } catch (e) {
      print('Error getting chats: $e');
      return [];
    }
  }

  /// Save chat preview - FAST with Drift
  static Future<void> saveChat(ChatPreview chat) async {
    await _ensureInit();
    try {
      await Future.wait([
        _fastDb!.saveChat(
          chat.chatId,
          chat.peerUid,
          chat.lastMessage,
          chat.lastTime,
          chat.unreadCount,
          isPinned: chat.isPinned,
          isArchived: chat.isArchived,
        ),
        LocalDbService.saveChat(chat),
      ]);
    } catch (e) {
      print('Error saving chat: $e');
    }
  }

  /// Save multiple chats (bulk insert) - FAST with Drift
  static Future<void> saveChats(List<ChatPreview> chats) async {
    await _ensureInit();
    try {
      await Future.wait([
        Future.wait(chats.map((chat) => _fastDb!.saveChat(
          chat.chatId,
          chat.peerUid,
          chat.lastMessage,
          chat.lastTime,
          chat.unreadCount,
          isPinned: chat.isPinned,
          isArchived: chat.isArchived,
        ))),
        LocalDbService.saveChats(chats),
      ]);
    } catch (e) {
      print('Error saving chats: $e');
    }
  }

  /// Update chat preview
  static Future<void> updateChat(String chatId, {
    String? lastMessage,
    DateTime? lastTime,
    int? unreadCount,
    bool? isPinned,
    bool? isArchived,
  }) async {
    await _ensureInit();
    try {
      await Future.wait([
        _fastDb!.updateChat(
          chatId,
          lastMessage: lastMessage,
          lastTime: lastTime,
          unreadCount: unreadCount,
          isPinned: isPinned,
          isArchived: isArchived,
        ),
        LocalDbService.updateChat(
          chatId,
          lastMessage: lastMessage,
          lastTime: lastTime,
          unreadCount: unreadCount,
          isPinned: isPinned,
          isArchived: isArchived,
        ),
      ]);
    } catch (e) {
      print('Error updating chat: $e');
    }
  }

  /// Delete a chat
  static Future<void> deleteChat(String chatId) async {
    await _ensureInit();
    try {
      await Future.wait([
        _fastDb!.deleteChat(chatId),
        LocalDbService.deleteChat(chatId),
      ]);
    } catch (e) {
      print('Error deleting chat: $e');
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // USERS (using Hive for simple key-value storage)
  // ══════════════════════════════════════════════════════════════════════════

  /// Save user profile (Hive)
  static Future<void> saveUser(UserModel user) async {
    await _ensureInit();
    await LocalDbService.saveUser(user);
  }

  /// Save multiple users (Hive)
  static Future<void> saveUsers(List<UserModel> users) async {
    await _ensureInit();
    await LocalDbService.saveUsers(users);
  }

  /// Get user by UID (Hive)
  static Future<UserModel?> getUser(String uid) async {
    await _ensureInit();
    return await LocalDbService.getUser(uid);
  }

  /// Get multiple users by UIDs (Hive)
  static Future<Map<String, UserModel>> getUsers(List<String> uids) async {
    await _ensureInit();
    return await LocalDbService.getUsers(uids);
  }

  /// Update user online status (Hive)
  static Future<void> updateUserStatus(String uid, bool isOnline) async {
    await _ensureInit();
    await LocalDbService.updateUserStatus(uid, isOnline);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // METADATA (using Hive for simple key-value storage)
  // ══════════════════════════════════════════════════════════════════════════

  /// Synchronous first-frame wallpaper lookup from the active account cache.
  static String? getCachedChatWallpaperSync(
    String chatId, {
    bool isGroup = false,
  }) =>
      LocalDbService.getCachedChatWallpaperSync(
        chatId,
        isGroup: isGroup,
      );

  /// Persist a confirmed conversation wallpaper in the active account's Hive cache.
  static Future<void> saveChatWallpaper(
    String chatId,
    String wallpaper, {
    bool isGroup = false,
  }) async {
    await _ensureLocalInit();
    await LocalDbService.saveChatWallpaper(
      chatId,
      wallpaper,
      isGroup: isGroup,
    );
  }

  static Future<Map<String, dynamic>> getHistoryBackfillState(
    String chatId, {
    required bool isGroup,
  }) async {
    await _ensureLocalInit();
    return LocalDbService.getHistoryBackfillState(chatId, isGroup: isGroup);
  }

  static Future<void> saveHistoryBackfillState(
    String chatId,
    Map<String, dynamic> state, {
    required bool isGroup,
  }) async {
    await _ensureLocalInit();
    await LocalDbService.saveHistoryBackfillState(
      chatId,
      state,
      isGroup: isGroup,
    );
  }

  /// Set last sync time for a chat (Hive)
  static Future<void> setLastSync(String chatId, DateTime time) async {
    await _ensureInit();
    await LocalDbService.setLastSync(chatId, time);
  }

  /// Get last sync time for a chat (Hive)
  static Future<DateTime?> getLastSync(String chatId) async {
    await _ensureInit();
    return await LocalDbService.getLastSync(chatId);
  }

  /// Set app-wide last sync time (Hive)
  static Future<void> setGlobalLastSync(DateTime time) async {
    await _ensureInit();
    await LocalDbService.setGlobalLastSync(time);
  }

  /// Get app-wide last sync time (Hive)
  static Future<DateTime?> getGlobalLastSync() async {
    await _ensureInit();
    return await LocalDbService.getGlobalLastSync();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // UTILITIES
  // ══════════════════════════════════════════════════════════════════════════

  /// Switch to isolated local databases for the active Novyn account.
  /// Existing shared data is migrated only when its stored owner matches.
  static Future<void> activateAccount(
    String accountId, {
    String publicUsername = '',
    List<String> previousUsernames = const <String>[],
  }) async {
    final normalized = accountId.trim().toLowerCase();
    if (normalized.isEmpty) return;

    // Finish queued mirrors before switching account-scoped database files.
    await _driftWriteQueue;
    await LocalDbService.init();
    final legacyOwner = await LocalDbService.getAccountScope();
    await LocalDbService.activateAccount(
      normalized,
      previousUsernames: previousUsernames,
    );
    await LocalDbService.setAccountUsername(
      publicUsername.trim().isNotEmpty ? publicUsername : normalized,
    );
    await FastDbService.activateAccount(
      normalized,
      migrateLegacy: legacyOwner != null &&
          <String>{
            normalized,
            ...previousUsernames.map((value) => value.trim().toLowerCase()),
          }.contains(legacyOwner.trim().toLowerCase()),
      previousUsernames: previousUsernames,
    );

    _fastDb = await FastDbService.database;
    _isInitialized = true;
    ChatsScreen.resetAccountCache();
  }

  /// Update the display handle attached to the currently active stable
  /// account namespace. This does not move or recreate any local chat data.
  static Future<void> updateAccountUsername(String username) async {
    final handle = username.trim().toLowerCase();
    if (handle.isEmpty) return;
    await _driftWriteQueue;
    await LocalDbService.setAccountUsername(handle);
  }

  /// Preserve both local stores when a user changes their public username.
  static Future<void> renameAccount(String oldUsername, String newUsername) async {
    final oldOwner = oldUsername.trim().toLowerCase();
    final newOwner = newUsername.trim().toLowerCase();
    if (oldOwner.isEmpty || newOwner.isEmpty || oldOwner == newOwner) return;
    await _driftWriteQueue;
    await LocalDbService.renameAccountScope(oldOwner, newOwner);
    await FastDbService.renameAccount(oldOwner, newOwner);
    _fastDb = await FastDbService.database;
    _isInitialized = true;
    ChatsScreen.resetAccountCache();
  }

  static Future<void> clearAccountScope() async {
    await _ensureInit();
    await LocalDbService.clearAll();
  }

  /// Clear all data (logout)
  static Future<void> clearAll() async {
    await _driftWriteQueue;
    await _ensureInit();
    try {
      await _fastDb!.clearAll();
      await LocalDbService.clearAll();
      ChatsScreen.resetAccountCache();
      print('✅ Hybrid database cleared');
    } catch (e) {
      print('Error clearing database: $e');
    }
  }

  /// Get database stats
  static Future<Map<String, int>> getStats() async {
    await _ensureInit();
    try {
      final driftStats = await _fastDb!.getStats();
      final hiveStats = await LocalDbService.getStats();
      
      return {
        'messages': driftStats['messages'] ?? 0,
        'chats': driftStats['chats'] ?? 0,
        'users': hiveStats['users'] ?? 0,
      };
    } catch (e) {
      print('Error getting stats: $e');
      return {'messages': 0, 'chats': 0, 'users': 0};
    }
  }

  /// Ensure initialization
  static Future<void> _ensureLocalInit() async {
    await LocalDbService.init();
  }

  static void _queueDriftWrite(
    Future<void> Function(FastDatabase db) write,
  ) {
    _driftWriteQueue = _driftWriteQueue.then((_) async {
      await _ensureInit();
      final db = _fastDb;
      if (db != null) await write(db);
    }).catchError((Object error) {
      print('Background Drift mirror failed: $error');
    });
  }

  static Future<void> _ensureInit() async {
    if (!_isInitialized) await init();
  }

  /// Close all databases after pending secondary writes have drained.
  static Future<void> close() async {
    await _driftWriteQueue;
    await FastDbService.close();
    await LocalDbService.close();
    _isInitialized = false;
    _initFuture = null;
    _fastDb = null;
  }
}
