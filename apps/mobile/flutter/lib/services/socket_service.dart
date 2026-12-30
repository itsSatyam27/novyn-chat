import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import 'dart:async';
import 'dart:typed_data';
import 'dart:collection';
import '../models/chat_models.dart';
import '../models/chat_preview.dart';
import '../models/user_model.dart';
import 'hybrid_db_service.dart';
import 'local_db_service.dart';
import 'api_service.dart';
import 'media_storage_service.dart';
import 'backend_contacts.dart';
import 'message_encryption_service.dart';
import '../utils/message_pagination.dart';
import '../utils/presence_state.dart';
import 'security_service.dart';
import 'sync_service.dart';
import 'settings_service.dart';

/// Socket service for the shared novyn-chat backend (server.js).
///
/// Event vocabulary (novyn-chat):
///   EMIT  resume_session           — authenticate socket after connect
///   EMIT  set_active_chat          — { to, kind }
///   EMIT  get_history              — { to, kind }
///   EMIT  private_message          — { to, toType, text, attachment?, replyTo?, clientTempId, ciphertext?, iv?, isEncrypted? }
///   EMIT  typing                   — { to, isTyping, toType }
///   EMIT  voice_activity           — { to, isSpeaking, toType }
///   EMIT  edit_message             — { messageId, text, to }
///   EMIT  unsend_message           — { messageId, to }
///   EMIT  add_reaction             — { messageId, emoji, to, toType }
///   EMIT  remove_reaction          — { messageId, to, toType }
///   EMIT  add_friend               — username string
///   EMIT  accept_friend            — username string
///   EMIT  reject_friend            — username string
///   EMIT  call_invite              — { to, isVideo }
///   EMIT  call_accept              — { to }
///   EMIT  call_start                — { to, isVideo, callId }
///   EMIT  call_accept               — { to, callId }
///   EMIT  call_end                  — { to, callId, reason? }
///   EMIT  webrtc_signal            — { to, signal }
///
///   ON    init                     — { friends, requests }
///   ON    friend_list / friend_list_updated
///   ON    requests_updated
///   ON    history                  — { with, messages[], wallpaper? }
///   ON    private_message          — incoming message
///   ON    message_status           — { id, deliveredAt?, seenAt? }
///   ON    message_unsent           — { messageId }
///   ON    message_edited           — { messageId, text }
///   ON    reaction_updated         — { messageId, reactions }
///   ON    typing                   — { from, isTyping }
///   ON    voice_activity           — { from, isSpeaking, toType, to? }
///   ON    user_status              — { username, online, presence, lastSeenAt }
///   ON    call_incoming            — { from, fromDisplayName, isVideo }
///   ON    call_accepted
///   ON    call_rejected
///   ON    call_ended
///   ON    webrtc_signal            — { from, signal }
///   ON    profile_updated
///   ON    friend_request_received  — { from }
///   ON    friend_request_accepted  — { by }
///   ON    friend_removed           — { username }
///   ON    error_message            — { message }

bool _isGenericAttachmentPreviewText(String text) => const <String>{
  '[file]',
  '[image]',
  '[attachment]',
}.contains(text.trim().toLowerCase());

/// Prefer a real uploaded filename in the Chats list instead of the generic
/// body placeholder used to keep attachment messages compatible with older clients.
String _chatListPreviewText(
  String? text,
  Map<String, dynamic>? attachment,
) {
  final body = (text ?? '').trim();
  final kind = attachment?['kind']?.toString().trim().toLowerCase() ?? '';
  final fileName = [
    attachment?['name'],
    attachment?['fileName'],
    attachment?['filename'],
    attachment?['originalName'],
  ].map((value) => value?.toString().trim() ?? '')
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final isFileAttachment = kind == 'file' ||
      kind == 'document' ||
      (kind.isEmpty && body.toLowerCase() == '[file]');

  if (isFileAttachment &&
      fileName.isNotEmpty &&
      (body.isEmpty || _isGenericAttachmentPreviewText(body))) {
    return fileName;
  }
  return body.isEmpty ? 'New message' : body;
}

typedef IncomingMessageCallback = void Function(
  String sender,
  String body,
  bool isGroup,
  bool mentionOrReply,
  String messageId,
);

class _LivePresenceSnapshot {
  const _LivePresenceSnapshot({
    required this.revision,
    required this.isOnline,
    required this.presence,
    required this.lastSeenAt,
    required this.hasLastSeenAt,
    required this.avatarId,
    required this.hasAvatarId,
  });

  final int revision;
  final bool isOnline;
  final String? presence;
  final DateTime? lastSeenAt;
  final bool hasLastSeenAt;
  final String avatarId;
  final bool hasAvatarId;
}

class SocketService extends ChangeNotifier {
  SocketService({bool initialStealthModeEnabled = false})
      : _stealthModePreference = initialStealthModeEnabled;

  bool _stealthModePreference;
  bool _activeChatCaptureProtected = false;
  bool _stealthPreferenceSynced = false;
  // Uses the same ECDH P-256 + AES-GCM-256 wire format as the web client.
  final encryption = MessageEncryptionService();
  Future<void>? _identityRegistration;
  Future<void>? _outboxActivation;
  String? _registeredIdentityAccount;
  Future<bool> Function()? restoreSessionForRecovery;
  bool _isAuthenticated = false;
  bool _hasLoadedConversations = false;
  Completer<void>? _authenticationReady;
  Completer<bool>? _olderHistoryCompleter;
  String? _olderHistoryTarget;
  Completer<List<Message>>? _chatHistoryCompleter;
  String? _chatHistoryTarget;
  Completer<Map<String, dynamic>>? _historyBackfillCompleter;
  String? _historyBackfillTarget;
  String? _historyBackfillBefore;
  String? _historyBackfillRunningTarget;
  String? _lastHistoryNextBefore;
  VoidCallback? onAuthenticated;
  final Map<String, String> _peerKeys = {};
  final Map<String, Future<String>> _inFlightMessageDecryptions = {};
  final BackendContacts contacts = BackendContacts();
  io.Socket? _socket;
  bool _isConnected = false;
  Stream<void> get authenticatedEvents => _authenticatedEventController.stream;
  bool _isConnecting = false;
  bool _manualDisconnect = false;
  bool _refreshingSocketSession = false;
  String? _socketSessionCookie;
  Timer? _socketAuthRetryTimer;
  int _socketAuthRetryAttempt = 0;
  bool _appForeground = true;
  String? _myUsername; // public Novyn handle used by the socket protocol
  String? _myAccountId; // immutable local account / outbox owner
  String? get myAccountId => _myAccountId;
  bool _usernameMigrationInProgress = false;
  final AudioPlayer _audioPlayer = AudioPlayer();
  final Map<String, String> _messageStatuses = {};
  int _messageStatusRevision = 0;
  final Map<String, DateTime> _messageDeliveredAt = {};
  final Map<String, DateTime> _messageSeenAt = {};
  final Set<String> _recentOwnMessageEchoIds = <String>{};
  int get messageStatusRevision => _messageStatusRevision;
  String messageStatusFor(String messageId) =>
      _messageStatuses[messageId] ?? 'sent';
  DateTime? messageDeliveredAtFor(String messageId) =>
      _messageDeliveredAt[messageId];
  DateTime? messageSeenAtFor(String messageId) => _messageSeenAt[messageId];

  String? messageFailureReasonFor(String messageId) {
    for (final pending in SyncService().pendingMessages) {
      if (pending.tempId == messageId && pending.isFailed) {
        return pending.lastError;
      }
    }
    return null;
  }

  Future<void> _restorePersistedMessageStatuses(String chatId) async {
    final saved = await HybridDbService.getMessageStatuses(chatId);
    if (_currentChatWith?.toLowerCase() != chatId.toLowerCase()) return;
    var changed = false;
    const rank = {'sent': 1, 'delivered': 2, 'seen': 3};
    for (final entry in saved.entries) {
      final savedStatus = entry.value['status']?.toString();
      if (!rank.containsKey(savedStatus)) continue;
      final current = _messageStatuses[entry.key];
      if (current == 'failed' || current == 'sending') continue;
      if ((rank[savedStatus] ?? 0) > (rank[current] ?? 0)) {
        _messageStatuses[entry.key] = savedStatus!;
        final delivered = DateTime.tryParse(
          entry.value['deliveredAt']?.toString() ?? '',
        );
        final seen = DateTime.tryParse(
          entry.value['seenAt']?.toString() ?? '',
        );
        if (delivered != null) _messageDeliveredAt[entry.key] = delivered;
        if (seen != null) _messageSeenAt[entry.key] = seen;
        changed = true;
      }
    }
    if (changed) {
      _messageStatusRevision++;
      notifyListeners();
    }
  }

  Future<void> _persistMessageStatus(String messageId) async {
    final message = await HybridDbService.getMessageById(messageId);
    if (message == null || !message.isFromMe || message.chatId.isEmpty) return;
    await HybridDbService.saveMessageStatuses(message.chatId, {
      messageId: {
        'status': _messageStatuses[messageId] ?? 'sent',
        'deliveredAt': _messageDeliveredAt[messageId]?.toIso8601String(),
        'seenAt': _messageSeenAt[messageId]?.toIso8601String(),
        'updatedAt': DateTime.now().toIso8601String(),
      },
    });
  }

  void _captureMessageStatusTimes(String id, Map data) {
    final delivered = DateTime.tryParse(data['deliveredAt']?.toString() ?? '');
    final seen = DateTime.tryParse(data['seenAt']?.toString() ?? '');
    if (delivered != null) _messageDeliveredAt[id] = delivered.toLocal();
    if (seen != null) _messageSeenAt[id] = seen.toLocal();
  }

  Future<Message> _decryptMessageOnce(
    Message message,
    String account,
    String? peerPublicKey,
  ) async {
    if (!encryption.needsDecryption(message)) return message;

    final key = [
      account.trim().toLowerCase(),
      message.chatId.trim().toLowerCase(),
      message.id,
      message.iv ?? '',
      message.ciphertext ?? '',
      peerPublicKey ?? '',
    ].join('\u0000');
    // Share only the plaintext result. Each caller keeps its own Message
    // object and therefore preserves its own latest reactions/attachments
    // and other metadata from the corresponding history/live event.
    final pending = _inFlightMessageDecryptions.putIfAbsent(
      key,
      () => encryption
          .decrypt(message, account, peerPublicKey)
          .then((decrypted) => decrypted.text),
    );

    try {
      final clearText = await pending;
      return clearText == message.text
          ? message
          : message.copyWith(text: clearText);
    } finally {
      if (identical(_inFlightMessageDecryptions[key], pending)) {
        _inFlightMessageDecryptions.remove(key);
      }
    }
  }

  // Reconnection state
  String? _serverUrl;
  Timer? _reconnectTimer;
  int _transportReconnectAttempt = 0;
  Timer? _pendingOutboxRetryTimer;

  // Messages for the currently open chat (immutable list — replaced on update)
  List<Message> _messages = [];
  List<Message>? _messagesViewSource;
  UnmodifiableListView<Message>? _messagesView;
  String? _currentChatWith; // username for DMs or group ID for group chats
  String? _historyReceivedFor;

  /// True only after the server has answered the current conversation history
  /// request. A timeout or pending local-first replay is not an empty chat.
  bool get activeChatHistoryReceived {
    final current = _currentChatWith?.trim().toLowerCase();
    return current != null && current.isNotEmpty && _historyReceivedFor == current;
  }
  bool _currentChatIsGroup = false;
  String _chatWallpaper = '';
  bool _chatWallpaperReady = false;
  String get chatWallpaper => _chatWallpaper;
  bool get chatWallpaperReady => _chatWallpaperReady;

  // Typing
  bool _peerIsTyping = false;
  bool _peerIsRecordingVoice = false;
  final Map<String, Set<String>> _voiceUsersInChats = {};
  String? _voiceActivityTargetKey;
  String? _voiceActivityTargetUsername;
  bool _voiceActivityTargetIsGroup = false;
  Timer? _typingStopTimer;
  String? _typingTargetKey;
  String? _typingTargetUsername;
  bool _typingTargetIsGroup = false;

  // Typing across other chats: peerUsername → true
  final Map<String, bool> _typingInChats = {};
  final Map<String, Map<String, String>> _typingUsersInChats = {};
  Map<String, bool> get typingInChats => Map.unmodifiable(_typingInChats);

  String typingUsersSignature(String conversationKey) {
    final users = _typingUsersInChats[conversationKey.toLowerCase()];
    if (users == null || users.isEmpty) return '';
    final names = users.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names.join('\u0000');
  }

  // Presence events can arrive while an async friend-list snapshot is being
  // decrypted. Keep the newest events so that an older snapshot cannot roll
  // the Chats home screen back to stale Online / Away / Busy state.
  int _presenceEventRevision = 0;
  final Map<String, _LivePresenceSnapshot> _latestLivePresenceByUsername = {};

  // Conversations list (mirrors novyn-chat's friend_list)
  List<ChatPreview> _conversations = [];
  List<ChatPreview> get conversations => List.unmodifiable(_conversations);
  List<Map<String, dynamic>> _incomingMessageRequests = [];
  List<Map<String, dynamic>> _sentMessageRequests = [];
  List<Map<String, dynamic>> get incomingMessageRequests =>
      List.unmodifiable(_incomingMessageRequests);
  List<Map<String, dynamic>> get sentMessageRequests =>
      List.unmodifiable(_sentMessageRequests);
  Map<String, dynamic>? _latestGroupInfo;
  Map<String, dynamic>? get latestGroupInfo => _latestGroupInfo == null
      ? null
      : Map<String, dynamic>.from(_latestGroupInfo!);
  List<String> _blockedUsers = [];
  final Set<String> _hiddenChatUsernames = <String>{};
  List<String> get blockedUsers => List.unmodifiable(_blockedUsers);
  Set<String> get hiddenChatUsernames => Set.unmodifiable(_hiddenChatUsernames);

  // Call event callbacks
  Function(Map)? onRandomMatchFound;
  Function(Map)? onRandomMatchTimeout;
  Function(Map)? onRandomGameUpdated;
  Function(Map)? onGameInviteAccepted;
  Function(Map)? onGameInviteTimeout;
  Function(Map)? onGameInvitationReceived;
  final StreamController<Map<String, dynamic>> _gameInvitationStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _gameUpdateStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _gameInvitationTimeoutStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<String> _gameInvitationResolvedStreamController =
      StreamController<String>.broadcast();
  final StreamController<Map<String, dynamic>> _chessQuickSignalStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _discoverGlobalStreamController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get chessQuickSignalStream =>
      _chessQuickSignalStreamController.stream;
  Stream<Map<String, dynamic>> get discoverGlobalEvents =>
      _discoverGlobalStreamController.stream;

  void _publishDiscoverGlobalEvent(String event, dynamic data) {
    if (_discoverGlobalStreamController.isClosed || data is! Map) return;
    _discoverGlobalStreamController.add({
      "event": event,
      ...Map<String, dynamic>.from(data),
    });
  }
  Stream<Map<String, dynamic>> get gameInvitationStream =>
      _gameInvitationStreamController.stream;
  Stream<Map<String, dynamic>> get gameUpdateStream =>
      _gameUpdateStreamController.stream;
  Stream<Map<String, dynamic>> get gameInvitationTimeoutStream =>
      _gameInvitationTimeoutStreamController.stream;
  Stream<String> get gameInvitationResolvedStream =>
      _gameInvitationResolvedStreamController.stream;

  void notifyGameInvitationResolved(String messageId) {
    final id = messageId.trim();
    if (id.isEmpty || _gameInvitationResolvedStreamController.isClosed) return;
    _gameInvitationResolvedStreamController.add(id);
  }
  Function(Map)? onGameMoveUpdated;
  Function(Map)? onRajaMantriMatchFound;
  Function(Map)? onRajaMantriMatchProgress;
  Function(Map)? onRajaMantriMatchTimeout;
  Function(Map)? onRajaMantriGameUpdated;
  Function(Map)? onRajaMantriRoomStarted;
  Function(Map)? onRajaMantriGameAbandoned;
  final Map<String, Map<String, dynamic>> _rajaMantriGames = <String, Map<String, dynamic>>{};
  final Map<String, String> _rajaMantriInviteSessions = <String, String>{};
  final Set<String> _rajaMantriExpiredInvites = <String>{};
  final Map<String, Map<String, dynamic>> _randomGames = <String, Map<String, dynamic>>{};
  final Map<String, List<Map<String, dynamic>>> _randomGameChats =
      <String, List<Map<String, dynamic>>>{};
  final List<Map<String, dynamic>> _pendingGroupCallSignals = [];
  final StreamController<void> _authenticatedEventController =
      StreamController<void>.broadcast();
  // Game moves can arrive before the corresponding chat history page.
  final Map<String, Map<String, dynamic>> _pendingGameUpdates =
      <String, Map<String, dynamic>>{};
  Function(Map)? onCallInviteCallback;
  Function(Map)? onCallAcceptedCallback;
  Function()? onCallRejectedCallback;
  Function(Map)? onCallEndedCallback;
  Function(Map)? onCallPeerReconnectingCallback;
  Function(Map)? onCallPeerReconnectedCallback;
  Function(Map)? onCallMediaUpgradeRequestCallback;
  Function(Map)? onCallMediaUpgradeResponseCallback;
  Function(Map)? onCallScreenShareChangedCallback;
  Function(Map)? onWebRTCSignalCallback;
  Function(Map<String, dynamic>)? onChessVoiceInviteCallback;
  Function(Map<String, dynamic>)? onChessVoicePeerJoinedCallback;
  Function(Map<String, dynamic>)? onChessVoiceSignalCallback;
  Function(Map<String, dynamic>)? onChessVoicePeerLeftCallback;
  Function(Map)? onGroupCallPromotedCallback;
  Function(Map)? onGroupCallInvitationCallback;
  Function(Map)? onGroupCallJoinedCallback;
  Function(Map)? onGroupCallParticipantJoinedCallback;
  Function(Map)? onGroupCallParticipantLeftCallback;
  Function(Map)? onGroupCallParticipantReconnectingCallback;
  Function(Map)? onGroupCallParticipantReconnectedCallback;
  Function(Map)? onGroupCallResumedCallback;
  Function(Map)? onGroupCallEndedCallback;
  Function(Map)? onGroupCallSignalCallback;
  Function(Map)? onGroupCallMediaStateCallback;
  Function(Map)? onGroupCallScreenShareStateCallback;
  Function(Map)? onGroupCallScreenShareDeniedCallback;
  Function(Map)? onGroupCallInvitationDeclinedCallback;
  Function(Map)? onGroupCallInvitationExpiredCallback;

  // Status and foreground message callbacks
  Function(String username, bool isOnline)? onUserStatusChanged;
  IncomingMessageCallback? onIncomingMessage;
  VoidCallback? onConnected;

  // Cache the read-only view while the immutable backing list is unchanged.
  // List.unmodifiable(_messages) copied the entire history on every read,
  // which became expensive as conversations grew.
  List<Message> get messages {
    if (!identical(_messagesViewSource, _messages)) {
      _messagesViewSource = _messages;
      _messagesView = UnmodifiableListView<Message>(_messages);
    }
    return _messagesView!;
  }

  bool get isConnected => _isConnected;
  bool get isConnecting => _isConnecting;
  bool get isAuthenticated => _isAuthenticated;
  /// Whether the current chat partner has Stealth Mode enabled.
  bool get activeChatCaptureProtected => _activeChatCaptureProtected;

  bool _setActiveChatCaptureProtected(bool protected) {
    if (_activeChatCaptureProtected == protected) return false;
    _activeChatCaptureProtected = protected;
    unawaited(SecurityService.setSafeMode(protected));
    return true;
  }
  String? get myUsername => _myUsername;
  bool get hasLoadedConversations => _hasLoadedConversations;
  bool get peerIsTyping => _peerIsTyping;
  bool get peerIsRecordingVoice => _peerIsRecordingVoice;
  String? get currentChatWith => _currentChatWith;

  Map<String, dynamic>? randomGameFor(String sessionId) {
    final game = _randomGames[sessionId];
    return game == null ? null : Map<String, dynamic>.from(game);
  }

  List<Map<String, dynamic>> randomGameChatFor(String sessionId) =>
      List<Map<String, dynamic>>.unmodifiable(
        _randomGameChats[sessionId] ?? const <Map<String, dynamic>>[],
      );

  // ── Connect ───────────────────────────────────────────────────────────────
  /// Rebuild the socket handshake after the REST session cookie rotates.
  /// The server binds each socket to the session ID used at connect time.
  Future<void> reconnectWithCurrentSession() async {
    final username = _myUsername;
    final serverUrl = _serverUrl;
    final currentCookie = ApiService.sessionCookie;
    if (username == null ||
        username.isEmpty ||
        serverUrl == null ||
        serverUrl.isEmpty) {
      return;
    }
    // Auth refresh and connectivity recovery can both request a reconnect.
    // Avoid replacing a socket that is already handshaking/authenticated with
    // the same session cookie.
    if ((_isConnecting || (_isConnected && _isAuthenticated)) &&
        _socketSessionCookie == currentCookie) {
      return;
    }
    // Refresh only the transport. Keep the in-memory chat, contacts and
    // active-conversation state intact while the session cookie is rotated.
    _socketAuthRetryTimer?.cancel();
    _socketAuthRetryTimer = null;
    _socketAuthRetryAttempt = 0;
    _reconnectTimer?.cancel();
    _isConnected = false;
    _isConnecting = false;
    _isAuthenticated = false;
    _authenticationReady = null;
    _registeredIdentityAccount = null;
    notifyListeners();
    _doConnect();
  }

  Duration _nextSocketAuthRetryDelay() {
    const delays = <Duration>[
      Duration(seconds: 3),
      Duration(seconds: 8),
      Duration(seconds: 20),
      Duration(seconds: 45),
    ];
    final index = _socketAuthRetryAttempt < delays.length
        ? _socketAuthRetryAttempt
        : delays.length - 1;
    if (_socketAuthRetryAttempt < delays.length - 1) {
      _socketAuthRetryAttempt++;
    }
    return delays[index];
  }

  void _scheduleSocketAuthRecovery({Duration delay = Duration.zero}) {
    if (_manualDisconnect || _isAuthenticated || _refreshingSocketSession)
      return;
    if (_socketAuthRetryTimer?.isActive == true) return;
    _socketAuthRetryTimer = Timer(delay, () {
      _socketAuthRetryTimer = null;
      unawaited(_refreshAfterSocketAuthFailure());
    });
  }

  Future<void> _refreshAfterSocketAuthFailure() async {
    if (_refreshingSocketSession || _manualDisconnect || _isAuthenticated)
      return;
    _refreshingSocketSession = true;
    var retryAfterTransientFailure = false;
    try {
      final restore = restoreSessionForRecovery;
      if (restore != null) {
        final restored = await restore()
            .timeout(const Duration(seconds: 32), onTimeout: () => false);
        if (_manualDisconnect || _isAuthenticated) return;
        if (restored && ApiService.hasAccessSessionCookie) {
          await reconnectWithCurrentSession();
          return;
        }
        // AuthService owns definitive expiry decisions. A failed restore can
        // also mean offline/timeout, so keep the local account and retry.
        retryAfterTransientFailure = true;
      } else {
        final status = await ApiService.refreshSessionStatus()
            .timeout(const Duration(seconds: 12), onTimeout: () => null);
        if (_manualDisconnect || _isAuthenticated) return;
        if (status == 200) {
          await reconnectWithCurrentSession();
          return;
        }

        // A rejected refresh token is a definitive sign-in requirement. Network,
        // rate-limit and server failures are not: keep the local account and
        // retry with bounded backoff rather than leaving a connected dead socket.
        retryAfterTransientFailure = status == null ||
            status == 401 ||
            status == 403 ||
            status == 429 ||
            (status != null && status >= 500);
      }
    } catch (error) {
      debugPrint(
          '[NovynSocket] Session refresh after auth failure failed: $error');
      retryAfterTransientFailure = true;
    } finally {
      _refreshingSocketSession = false;
    }

    if (retryAfterTransientFailure && !_manualDisconnect && !_isAuthenticated) {
      _scheduleSocketAuthRecovery(delay: _nextSocketAuthRetryDelay());
    }
  }

  void connect(
    String serverUrl,
    String username, {
    String accountId = '',
  }) {
    _manualDisconnect = false;
    final nextAccountId = accountId.trim().isNotEmpty
        ? accountId.trim().toLowerCase()
        : username.trim().toLowerCase();
    if (_socket != null &&
        ((_myAccountId != null && _myAccountId != nextAccountId) ||
            (_myAccountId == null &&
                _myUsername != null &&
                _myUsername!.toLowerCase() != username.toLowerCase()))) {
      disconnect();
    }
    _serverUrl = serverUrl;
    _myUsername = username;
    _myAccountId = nextAccountId;
    _outboxActivation = _activatePendingMessageOutbox(nextAccountId);
    unawaited(_outboxActivation!.catchError((error) {
      debugPrint('[NovynOutbox] Could not restore pending messages: $error');
    }));
    if ((_socket != null && _socket!.connected && _isConnected) ||
        _isConnecting) return;
    _doConnect();
  }

  Future<void> _activatePendingMessageOutbox(String accountId) async {
    final normalizedAccountId = accountId.trim().toLowerCase();
    await SyncService().activateAccount(normalizedAccountId);
    if (_myAccountId?.toLowerCase() != normalizedAccountId) return;
    for (final pending in SyncService().pendingMessages) {
      _messageStatuses[pending.tempId] =
          pending.isFailed ? 'failed' : 'sending';
    }
    _restorePendingMessagesForOpenChat();
    notifyListeners();
  }

  /// Rebuild optimistic bubbles from the durable queue after process restart.
  void _restorePendingMessagesForOpenChat() {
    final peer = _currentChatWith;
    if (peer == null) return;

    final existingIds = _messages.map((message) => message.id).toSet();
    final restored = SyncService()
        .pendingMessages
        .where((pending) =>
            pending.isGroup == _currentChatIsGroup &&
            pending.chatId.toLowerCase() == peer.toLowerCase() &&
            !existingIds.contains(pending.tempId))
        .map((pending) {
      _messageStatuses[pending.tempId] =
          pending.isFailed ? 'failed' : 'sending';
      return pending.toLocalMessage();
    }).toList(growable: false);
    if (restored.isEmpty) return;

    _messages = [..._messages, ...restored]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    unawaited(HybridDbService.saveMessages(restored));
    notifyListeners();
  }

  Future<void> _flushPendingMessageOutbox() async {
    final account = _myUsername;
    final accountId = _myAccountId ?? account;
    if (account == null || accountId == null ||
        !_isConnected || !_isAuthenticated) return;
    try {
      await (_outboxActivation ?? SyncService().activateAccount(accountId));
      if (_myUsername != account ||
          _myAccountId != accountId ||
          !_isConnected ||
          !_isAuthenticated) return;
      await SyncService().flushPendingMessages(
        _sendPendingMessage,
        onRejected: (pending, reason) {
          _messageStatuses[pending.tempId] = 'failed';
          _messageStatusRevision++;
          debugPrint(
              '[NovynOutbox] Message ${pending.tempId} rejected: $reason');
          notifyListeners();
        },
      );
    } catch (error) {
      debugPrint('[NovynOutbox] Flush deferred: $error');
    }
  }

  void _startPendingOutboxRetry() {
    _pendingOutboxRetryTimer?.cancel();
    _pendingOutboxRetryTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) {
        if (!_isConnected ||
            !_isAuthenticated ||
            !SyncService().pendingMessages.any((message) => !message.isFailed)) {
          return;
        }
        unawaited(_flushPendingMessageOutbox());
      },
    );
  }

  void _stopPendingOutboxRetry() {
    _pendingOutboxRetryTimer?.cancel();
    _pendingOutboxRetryTimer = null;
  }

  Future<bool> _trySendLocalFirstMessage(
    PendingMessage pending,
    String account,
    io.Socket connection,
  ) async {
    // This first protocol revision covers ordinary direct text only. Media,
    // group messages, replies and interactive payloads stay on the compatible
    // legacy route until their own local-first delivery contracts are ready.
    if (pending.isGroup ||
        pending.attachment != null ||
        pending.replyToId != null ||
        pending.text.trim().isEmpty) {
      return false;
    }

    final capabilityReply = Completer<Map<String, dynamic>>();
    connection.emitWithAck(
      'get_message_capabilities',
      {'to': pending.receiverId},
      ack: (dynamic result) {
        if (capabilityReply.isCompleted) return;
        capabilityReply.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{});
      },
    );
    final capability = await capabilityReply.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => <String, dynamic>{},
    );
    if (capability['ok'] != true ||
        capability['localFirstMessagingV1'] != true) {
      return false;
    }
    if (_socket != connection || _myUsername != account) {
      throw StateError('Your account or connection changed before delivery.');
    }

    await _registerEncryptionIdentity();
    if (_registeredIdentityAccount != account.toLowerCase()) {
      throw const PendingMessageDeferredException(
        'Secure identity registration is not ready yet.',
      );
    }

    final keyReply = Completer<Map<String, dynamic>>();
    connection.emitWithAck(
      'get_public_key',
      {'username': pending.receiverId},
      ack: (dynamic result) {
        if (keyReply.isCompleted) return;
        keyReply.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{});
      },
    );
    final keyResult = await keyReply.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => <String, dynamic>{},
    );
    final peerPublicKey = keyResult['publicKey']?.toString() ?? '';
    if (peerPublicKey.isEmpty) {
      throw const PendingMessageDeferredException(
        'Your contact’s secure messaging key is not available yet.',
      );
    }
    _peerKeys[pending.receiverId.toLowerCase()] = peerPublicKey;

    final encrypted = await encryption.encrypt(
      pending.text,
      account,
      pending.receiverId,
      peerPublicKey,
    );
    if (encrypted == null ||
        encrypted['ciphertext']?.toString().isEmpty == true ||
        encrypted['iv']?.toString().isEmpty == true ||
        encrypted['senderPublicKey']?.toString().isEmpty == true) {
      throw const PendingMessageDeferredException(
        'This message could not be encrypted. It remains safely on this device.',
      );
    }

    final acknowledgement = Completer<Map<String, dynamic>>();
    connection.emitWithAck(
      'local_first_message',
      {
        'to': pending.receiverId,
        'clientTempId': pending.tempId,
        'ciphertext': encrypted['ciphertext'],
        'iv': encrypted['iv'],
        'senderPublicKey': encrypted['senderPublicKey'],
      },
      ack: (dynamic result) {
        if (acknowledgement.isCompleted) return;
        acknowledgement.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{});
      },
    );
    final result = await acknowledgement.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw TimeoutException(
        'Temporary delivery was not confirmed. The encrypted message remains queued locally.',
      ),
    );
    if (result['ok'] != true) {
      if (result['code'] == 'legacy') return false;
      throw StateError(
        result['message']?.toString() ??
            'The encrypted message could not be queued. It remains on this device.',
      );
    }

    final messageId = result['id']?.toString() ?? '';
    if (messageId.isEmpty) {
      throw StateError('The temporary queue did not return a message ID.');
    }
    if (_socket != connection || _myUsername != account) {
      throw StateError('Your account or connection changed after queue acknowledgement.');
    }

    final acknowledged = Message(
      id: messageId,
      chatId: pending.chatId,
      text: pending.text,
      senderId: account,
      isFromMe: true,
      createdAt: pending.createdAt,
      isEncrypted: true,
      ciphertext: encrypted['ciphertext']?.toString(),
      iv: encrypted['iv']?.toString(),
      senderPublicKey: encrypted['senderPublicKey']?.toString(),
      reactions: const {},
    );

    if (_currentChatWith?.toLowerCase() == pending.chatId.toLowerCase()) {
      final optimisticIndex = _messages.indexWhere(
        (message) => message.id == pending.tempId,
      );
      if (optimisticIndex >= 0) {
        final updated = List<Message>.from(_messages);
        updated[optimisticIndex] = acknowledged;
        _messages = updated;
      } else if (!_messages.any((message) => message.id == messageId)) {
        _messages = [..._messages, acknowledged]
          ..sort(compareMessagesChronologically);
      }
    }
    await HybridDbService.deleteMessage(pending.tempId);
    await HybridDbService.saveMessage(acknowledged);
    _messageStatuses.remove(pending.tempId);
    _messageStatuses[messageId] = 'sent';
    _messageStatusRevision++;
    unawaited(_persistMessageStatus(messageId));
    await _updateConversationPreview(
      pending.chatId,
      pending.text,
      account,
      pending.createdAt,
      messageId: messageId,
      attachment: pending.attachment,
      isGroup: pending.isGroup,
      isCurrentChat:
          _currentChatWith?.toLowerCase() == pending.chatId.toLowerCase(),
    );
    notifyListeners();
    return true;
  }

  Future<void> _sendPendingMessage(PendingMessage pending) async {
    final account = _myUsername;
    if (account == null || pending.accountId != account.trim().toLowerCase()) {
      throw const PendingMessageRejectedException(
        'The signed-in account changed before this message could be sent.',
      );
    }

    await _waitForSocketAuthentication();
    _requireConnection();
    final connection = _socket;
    if (connection == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Novyn is reconnecting. The message remains queued.');
    }

    if (await _trySendLocalFirstMessage(pending, account, connection)) {
      return;
    }

    final payload = <String, dynamic>{
      'to': pending.receiverId,
      'toType': pending.isGroup ? 'group' : 'friend',
      'text': pending.text,
      'attachment': pending.attachment,
      'replyTo': pending.replyToId == null
          ? null
          : {
              'id': pending.replyToId,
              'text': pending.replyToText ?? '',
              'from': pending.replyToSender ?? '',
            },
      'clientTempId': pending.tempId,
    };

    if (!pending.isGroup && pending.attachment != null) {
      if (pending.attachment?['encrypted'] != true) {
        throw const PendingMessageRejectedException(
          'This attachment is not encrypted. Please select it again and retry.',
        );
      }

      // Text messages are relayed as plaintext so the Novyn service can
      // synchronize them across clients and render user-enabled previews.
      // Keep media encrypted independently. Revalidate its peer key before
      // delivery so an upload cannot be sent with stale recipient key data.
      await _registerEncryptionIdentity();
      if (_registeredIdentityAccount != account.toLowerCase()) {
        throw StateError('Secure media identity registration is pending.');
      }
      final keyReply = Completer<Map<String, dynamic>>();
      connection.emitWithAck(
        'get_public_key',
        {'username': pending.receiverId},
        ack: (dynamic result) {
          if (!keyReply.isCompleted) {
            keyReply.complete(result is Map
                ? Map<String, dynamic>.from(result)
                : <String, dynamic>{});
          }
        },
      );
      final keyResult = await keyReply.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => <String, dynamic>{},
      );
      final peerPublicKey = keyResult['publicKey']?.toString() ?? '';
      if (peerPublicKey.isNotEmpty) {
        _peerKeys[pending.receiverId.toLowerCase()] = peerPublicKey;
      } else {
        _peerKeys.remove(pending.receiverId.toLowerCase());
      }
      if (peerPublicKey.isEmpty) {
        throw const PendingMessageDeferredException(
          'The contact media key is not available yet.',
        );
      }
      if (pending.attachment?['peerPublicKey'] != peerPublicKey) {
        throw const PendingMessageRejectedException(
          'The contact encryption key changed during upload. Please select the attachment again.',
        );
      }
    }

    final acknowledgement = Completer<Map<String, dynamic>>();
    connection.emitWithAck('private_message', payload, ack: (dynamic result) {
      if (acknowledgement.isCompleted) return;
      acknowledgement.complete(
        result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{
                'ok': false,
                'message': 'Unexpected server response.'
              },
      );
    });

    final result = await acknowledgement.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw TimeoutException(
        'Delivery was not confirmed. Message remains queued for a safe retry.',
      ),
    );
    if (result['ok'] != true) {
      final rejection =
          result['message']?.toString() ?? 'The server rejected this message.';
      final normalizedRejection = rejection.toLowerCase();
      // Rate limits and expired sessions are temporary server conditions.
      // Keep these records queued rather than losing user text.
      if (normalizedRejection.contains('rate limit') ||
          normalizedRejection.contains('sign in again') ||
          normalizedRejection.contains('try again') ||
          normalizedRejection.contains('temporarily unavailable')) {
        throw StateError(rejection);
      }
      throw PendingMessageRejectedException(rejection);
    }

    final messageId = result['id']?.toString() ?? '';
    if (messageId.isEmpty) {
      throw StateError(
        'The server acknowledged the send without a message ID. Retrying safely.',
      );
    }
    if (_myUsername != account || _socket != connection) {
      throw StateError(
          'The account or connection changed after send acknowledgement.');
    }

    final acknowledged = Message(
      id: messageId,
      chatId: pending.chatId,
      text: pending.text,
      senderId: account,
      isFromMe: true,
      createdAt: pending.createdAt,
      replyToId: pending.replyToId,
      replyToText: pending.replyToText,
      replyToSender: pending.replyToSender,
      attachment: pending.attachment,
      isEncrypted: false,
      ciphertext: payload['ciphertext']?.toString(),
      iv: payload['iv']?.toString(),
      senderPublicKey: payload['senderPublicKey']?.toString(),
    );
    final echoAlreadyReceived = _recentOwnMessageEchoIds.remove(messageId);
    if (!echoAlreadyReceived) {
      final optimisticIndex = _messages.indexWhere(
        (message) => message.id == pending.tempId,
      );
      if (optimisticIndex >= 0) {
        final updated = List<Message>.from(_messages);
        updated[optimisticIndex] = acknowledged;
        _messages = updated;
      }
      await HybridDbService.deleteMessage(pending.tempId);
      await HybridDbService.saveMessage(acknowledged);
      unawaited(_persistMessageStatus(messageId));
    }
    _messageStatuses.remove(pending.tempId);
    _messageStatuses.putIfAbsent(messageId, () => 'sent');
    _messageStatusRevision++;
    // The legacy server path may acknowledge a message without a self-echo.
    // Update the home preview from the confirmed ack instead of waiting for
    // another friend_list snapshot to refresh its text and timestamp.
    await _updateConversationPreview(
      pending.chatId,
      pending.text,
      account,
      pending.createdAt,
      messageId: messageId,
      attachment: pending.attachment,
      isGroup: pending.isGroup,
      isCurrentChat:
          _currentChatWith?.toLowerCase() == pending.chatId.toLowerCase(),
    );
    notifyListeners();
  }

  void _doConnect() {
    if (_manualDisconnect || _serverUrl == null || _myUsername == null) return;
    if (_isConnecting && _socket != null) return;

    // Dispose the previous transport before creating another one. Socket.IO
    // can invoke disconnect callbacks during disposal, so suppress reconnect
    // scheduling until the old listeners have been removed.
    final previousSocket = _socket;
    _socket = null;
    if (previousSocket != null) {
      final wasManualDisconnect = _manualDisconnect;
      _manualDisconnect = true;
      previousSocket.dispose();
      _manualDisconnect = wasManualDisconnect;
    }
    _isConnected = false;
    _isAuthenticated = false;
    _hasLoadedConversations = false;
    _authenticationReady = null;
    _registeredIdentityAccount = null;
    _reconnectTimer?.cancel();

    // novyn-chat authenticates via cookie on the HTTP handshake,
    // not via a query param. We pass the cookie in extraHeaders.
    final headers = <String, dynamic>{};
    if (ApiService.sessionCookie != null) {
      headers['Cookie'] = ApiService.sessionCookie!;
    }

    _socket = io.io(_serverUrl!, <String, dynamic>{
      'transports': ['websocket'],
      // A fresh Manager ensures rotated session cookies are used on resume.
      'forceNew': true,
      'autoConnect': false,
      'extraHeaders': headers,
      'reconnection': false, // manual reconnection
    });
    _socketSessionCookie = ApiService.sessionCookie;

    _socket!.onConnect((_) {
      _isConnecting = false;
      _isConnected = true;
      // A live WebSocket transport is not an authenticated Novyn session.
      // Mark this device online only after resume_session is accepted.
      SyncService().setOnlineStatus(false);
      _isAuthenticated = false;
      _stealthPreferenceSynced = false;
      _authenticationReady = Completer<void>();
      _registeredIdentityAccount = null;
      _reconnectTimer?.cancel();

      // novyn-chat requires resume_session after connect to authenticate
      // the socket and receive the initial friend_list + requests.
      _socket!.emit('resume_session', {
        'capabilities': {'localFirstMessageV1': true},
      });
      _socket!.emit('app_visibility', {'foreground': _appForeground});
      // Some backend restarts leave the transport open without returning
      // init/register_success or auth_failed. Bound that handshake and run
      // the same refresh/reconnect recovery used for explicit auth failures.
      _scheduleSocketAuthRecovery(delay: const Duration(seconds: 12));

      MediaStorageService.watchConnectivity();
      onConnected?.call();
      notifyListeners();
    });

    _socket!.onDisconnect((_) {
      _pendingGroupCallSignals.clear();
      _socketAuthRetryTimer?.cancel();
      _socketAuthRetryTimer = null;
      _stopPendingOutboxRetry();
      _isConnecting = false;
      _isConnected = false;
      _hasLoadedConversations = false;
      _voiceUsersInChats.clear();
      _peerIsRecordingVoice = false;
      SyncService().setOnlineStatus(false);
      _isAuthenticated = false;
      // A completed future from an old socket must never authenticate a new one.
      _authenticationReady = null;
      _registeredIdentityAccount = null;
      notifyListeners();
      if (!_manualDisconnect) _scheduleReconnect();
    });

    _socket!.onConnectError((_) {
      _socketAuthRetryTimer?.cancel();
      _socketAuthRetryTimer = null;
      _stopPendingOutboxRetry();
      _isConnecting = false;
      _isConnected = false;
      _voiceUsersInChats.clear();
      _peerIsRecordingVoice = false;
      SyncService().setOnlineStatus(false);
      _isAuthenticated = false;
      _authenticationReady = null;
      _registeredIdentityAccount = null;
      notifyListeners();
      if (!_manualDisconnect) _scheduleReconnect();
    });

    _registerEventHandlers();
    _socket!.on('auth_failed', (data) {
      _stopPendingOutboxRetry();
      _isAuthenticated = false;
      SyncService().setOnlineStatus(false);
      notifyListeners();
      // Socket.IO may stay transport-connected after resume_session fails.
      // Recover the HTTP session, then replace that unauthenticated transport.
      // Never clear the local account for a socket-only authentication failure.
      // The server explicitly rejected this socket session, so replace the
      // startup handshake watchdog with immediate REST refresh/re-auth.
      _socketAuthRetryTimer?.cancel();
      _socketAuthRetryTimer = null;
      _scheduleSocketAuthRecovery();
    });
    _isConnecting = true;
    notifyListeners();
    _socket!.connect();
  }

  void setAppForeground(bool foreground) {
    final changed = _appForeground != foreground;
    _appForeground = foreground;

    if (!foreground) {
      if (changed && _isConnected) {
        _socket?.emit('app_visibility', {'foreground': false});
      }
      return;
    }

    if (_manualDisconnect) return;

    // Android can suspend the app while the socket transport is being dropped.
    // Re-check the transport itself on every resume instead of trusting a
    // possibly stale local connection flag.
    if (_socket == null || (!_socket!.connected && !_isConnecting)) {
      _reconnectTimer?.cancel();
      _doConnect();
      return;
    }

    // A transport can be connected while resume_session is still rejected.
    // Do not treat that as healthy or emit account actions on it.
    if (_isConnected && !_isAuthenticated) {
      _scheduleSocketAuthRecovery();
      return;
    }

    if (changed && _isConnected && _isAuthenticated) {
      _socket?.emit('app_visibility', {'foreground': true});
    }
    if (_isConnected && _isAuthenticated) {
      _requestActiveChatRefresh();
      unawaited(_flushPendingMessageOutbox());
    }
  }

  void _requestActiveChatRefresh() {
    final peer = _currentChatWith;
    final connection = _socket;
    if (peer == null ||
        peer.isEmpty ||
        connection == null ||
        !_isConnected ||
        !_isAuthenticated) return;
    final kind = _currentChatIsGroup ? 'group' : 'friend';
    connection.emit('set_active_chat', {'to': peer, 'kind': kind});
    if (!_currentChatIsGroup) {
      connection.emit('get_chat_protection', {'to': peer});
    }
    connection.emit('get_history', {'to': peer, 'kind': kind, 'limit': 100});
    connection.emit('get_chat_wallpaper', {'to': peer, 'toType': kind});
  }

  Duration _nextTransportReconnectDelay() {
    const delays = <Duration>[
      Duration(seconds: 3),
      Duration(seconds: 5),
      Duration(seconds: 8),
      Duration(seconds: 13),
      Duration(seconds: 21),
      Duration(seconds: 30),
    ];
    final index = _transportReconnectAttempt < delays.length
        ? _transportReconnectAttempt
        : delays.length - 1;
    if (_transportReconnectAttempt < delays.length - 1) {
      _transportReconnectAttempt++;
    }
    return delays[index];
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_nextTransportReconnectDelay(), () {
      if (!_manualDisconnect && (_socket == null || !_socket!.connected)) {
        _doConnect();
      }
    });
  }

  // ── Register all incoming event handlers ─────────────────────────────────
  void _registerEventHandlers() {
    for (final event in [
      'register_success',
      'init',
      'friend_list',
      'friend_list_updated',
      'requests_updated',
      'discover_online',
      'friend_request_sent',
      'friend_request_cancelled',
    ]) {
      _socket!.on(event, (data) => contacts.applyEvent(event, data));
    }
    _socket!.on('discover_global_history', (data) =>
        _publishDiscoverGlobalEvent('history', data));
    _socket!.on('discover_global_message', (data) =>
        _publishDiscoverGlobalEvent('message', data));
    _socket!.on('discover_global_message_updated', (data) =>
        _publishDiscoverGlobalEvent('message_updated', data));
    _socket!.on('discover_global_message_deleted', (data) =>
        _publishDiscoverGlobalEvent('message_deleted', data));
    _socket!.on('discover_global_presence', (data) =>
        _publishDiscoverGlobalEvent('presence', data));
    _socket!.on('register_success', (data) {
      // Mark the accepted session first so a hiddenChats snapshot can be
      // applied by ChatsScreen immediately, before preview decryption awaits.
      _markSocketAuthenticated();
      if (data is Map) {
        _handleFriendList(data);
        _applyMessageRequestSnapshot(data['messageRequests']);
      }
      // Keep media identity registration in the background; text delivery
      // and notification previews do not wait for an E2EE key exchange.
      unawaited(_registerEncryptionIdentity().catchError((Object _) {}));
      unawaited(_flushPendingMessageOutbox());
    });
    // ── Initial data + friend list ────────────────────────────────────────
    _socket!.on('init', (data) {
      _markSocketAuthenticated();
      if (data is Map && data['friends'] != null) {
        _handleFriendList(data);
        _applyMessageRequestSnapshot(data['messageRequests']);
      }
      // Keep media identity registration in the background; text delivery
      // and notification previews do not wait for an E2EE key exchange.
      unawaited(_registerEncryptionIdentity().catchError((Object _) {}));
      unawaited(_flushPendingMessageOutbox());
    });

    _socket!.on('friend_list', (data) => _handleFriendList(data));
    _socket!.on('friend_list_updated', (data) => _handleFriendList(data));
    _socket!.on('message_requests_updated', _applyMessageRequestSnapshot);
    // The sender gets this event when their request is accepted. Refresh an
    // authoritative Chats snapshot so the non-friend conversation appears too.
    _socket!.on('message_request_accepted', (_) {
      unawaited(_refreshChatListSnapshot());
    });
    _socket!.on('hidden_chats_updated', (data) {
      if (data is! Map || data['hiddenChats'] is! List) return;
      _hiddenChatUsernames
        ..clear()
        ..addAll((data['hiddenChats'] as List)
            .map((value) => value.toString().trim().toLowerCase())
            .where((value) => value.isNotEmpty));
      notifyListeners();
    });
    _socket!.on('group_info', (data) {
      if (data is! Map || data['group'] is! Map) return;
      _latestGroupInfo = Map<String, dynamic>.from(data['group'] as Map);
      notifyListeners();
    });

    _socket!.on('safety_state_updated', (data) {
      if (data is! Map) return;
      final blocked = data['blocked'];
      if (blocked is List) {
        _blockedUsers = blocked
            .map((value) => value.toString().trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList();
        notifyListeners();
      }
    });
    _socket!.on('chat_protection_updated', (data) {
      if (data is! Map || _currentChatWith == null) return;
      final username = data['username']?.toString() ?? '';
      if (username.toLowerCase() != _currentChatWith!.toLowerCase()) return;
      final protected = data['protected'] == true;
      if (_setActiveChatCaptureProtected(protected)) notifyListeners();
    });
    _socket!.on('block_updated', (data) {
      if (data is! Map) return;
      final username = data['username']?.toString().trim() ?? '';
      if (username.isEmpty) return;
      final key = username.toLowerCase();
      _blockedUsers.removeWhere((value) => value.toLowerCase() == key);
      if (data['blocked'] == true) _blockedUsers.add(username);
      notifyListeners();
    });

    _socket!.on('peer_public_key_updated', (data) {
      if (data is Map) {
        final username = data['username']?.toString() ?? '';
        _peerKeys[username.toLowerCase()] = data['publicKey']?.toString() ?? '';
        if (_currentChatWith?.toLowerCase() == username.toLowerCase()) {
          unawaited(decryptCurrentMessages());
        }
        unawaited(_flushPendingMessageOutbox());
      }
    });

    // ── Chat history ──────────────────────────────────────────────────────
    _socket!.on('history', (data) async {
      if (data is! Map) return;
      final withUser = data['with']?.toString() ??
          data['withUser']?.toString() ??
          data['to']?.toString() ??
          '';
      final historyList = data['messages'];
      if (historyList is! List) return;

      if (_currentChatWith != null &&
          _currentChatWith!.toLowerCase() == withUser.toLowerCase()) {
        final parsed = historyList.map<Message>((m) {
          final sender = m['from']?.toString() ??
              m['sender']?.toString() ??
              m['fromKey']?.toString() ??
              '';
          return Message(
            id: m['id']?.toString() ??
                m['messageId']?.toString() ??
                DateTime.now().millisecondsSinceEpoch.toString(),
            chatId: withUser,
            text: m['text']?.toString() ?? '',
            isEncrypted: m['isEncrypted'] == true,
            ciphertext: m['ciphertext']?.toString(),
            iv: m['iv']?.toString(),
            senderPublicKey: m['senderPublicKey']?.toString(),
            senderId: sender,
            isFromMe: sender.toLowerCase() == _myUsername?.toLowerCase(),
            createdAt: DateTime.tryParse(m['timestamp']?.toString() ?? '') ??
                DateTime.now(),
            expiresAt: DateTime.tryParse(m['expiresAt']?.toString() ?? ''),
            reactions: Message.parseReactions(m['reactions']),
            replyToId: m['replyTo']?['id']?.toString(),
            replyToText: m['replyTo']?['text']?.toString(),
            replyToSender: m['replyTo']?['from']?.toString(),
            edited: m['edited'] == true,
            attachment: m['attachment'] is Map
                ? Map<String, dynamic>.from(m['attachment'])
                : null,
            poll:
                m['poll'] is Map ? Map<String, dynamic>.from(m['poll']) : null,
            pinnedAt: m['pinnedAt']?.toString(),
            pinnedBy: m['pinnedBy']?.toString(),
            riddle: m['riddle'] is Map
                ? Map<String, dynamic>.from(m['riddle'])
                : null,
            game:
                m['game'] is Map ? Map<String, dynamic>.from(m['game']) : null,
          );
        }).toList();

        final account = _myUsername;
        if (account == null) return;
        final statusSnapshot = <String, Map<String, dynamic>>{};
        for (final raw in historyList) {
          if (raw is! Map) continue;
          final id =
              raw['id']?.toString() ?? raw['messageId']?.toString() ?? '';
          if (id.isEmpty) continue;
          _captureMessageStatusTimes(id, raw);
          final explicit = raw['status']?.toString().toLowerCase();
          final serverStatus = raw['seenAt'] != null || explicit == 'seen'
              ? 'seen'
              : raw['deliveredAt'] != null || explicit == 'delivered'
                  ? 'delivered'
                  : 'sent';
          const statusRank = {'sent': 1, 'delivered': 2, 'seen': 3};
          final currentStatus = _messageStatuses[id];
          final status = currentStatus == 'failed' ||
                  currentStatus == 'sending' ||
                  (statusRank[currentStatus] ?? 0) >
                      (statusRank[serverStatus] ?? 0)
              ? currentStatus!
              : serverStatus;
          _messageStatuses[id] = status;
          statusSnapshot[id] = {
            'status': status,
            'deliveredAt': raw['deliveredAt']?.toString(),
            'seenAt': raw['seenAt']?.toString(),
            'updatedAt': DateTime.now().toIso8601String(),
          };
        }
        if (statusSnapshot.isNotEmpty) {
          unawaited(HybridDbService.saveMessageStatuses(
            withUser,
            statusSnapshot,
          ));
        }
        _messageStatusRevision++;
        final decrypted = await Future.wait(parsed.map((message) {
          final peerKey = message.isFromMe
              ? _peerKeys[withUser.toLowerCase()]
              : (message.senderPublicKey?.isNotEmpty == true
                  ? message.senderPublicKey
                  : _peerKeys[withUser.toLowerCase()]);
          return _decryptMessageOnce(message, account, peerKey);
        }));
        if (_myUsername != account ||
            _currentChatWith?.toLowerCase() != withUser.toLowerCase()) {
          return;
        }

        if (data['backgroundBackfill'] == true) {
          final backfill = _historyBackfillCompleter;
          final expectedBefore = _historyBackfillBefore;
          final responseBefore = data['before']?.toString();
          if (backfill != null &&
              !backfill.isCompleted &&
              _historyBackfillTarget == withUser.trim().toLowerCase() &&
              expectedBefore == responseBefore) {
            if (decrypted.isNotEmpty) {
              await HybridDbService.saveMessages(decrypted);
            }
            backfill.complete({
              'saved': decrypted.length,
              'hasMore': data['hasMore'] == true,
              'nextBefore': data['nextBefore']?.toString(),
            });
          }
          return;
        }

        _lastHistoryNextBefore = data['nextBefore']?.toString();
        final messageIdsBeforePage =
            _messages.map((message) => message.id).toSet();
        // Merge by message ID instead of replacing the local timeline with
        // only the server's latest page. The server also reconciles cached IDs
        // against its retained conversation so expired offline messages cannot
        // be merged back into the local timeline.
        final merged = <String, Message>{
          for (final message in _messages)
            if (message.id.isNotEmpty) message.id: message,
        };
        for (final message in decrypted) {
          if (message.id.isNotEmpty) merged[message.id] = message;
        }
        // Apply any move events that arrived before this history response.
        for (final entry in _pendingGameUpdates.entries.toList()) {
          final existing = merged[entry.key];
          if (existing == null) continue;
          merged[entry.key] = existing.copyWith(game: entry.value);
          _pendingGameUpdates.remove(entry.key);
        }
        final timeline = merged.values.toList()
          ..sort(compareMessagesChronologically);
        _messages = _resolveReplyPreviews(timeline);

        // Reconcile the Chats home preview from the newest confirmed message in
        // the merged timeline. A message may exist in history/local cache even
        // when its original live private_message event was missed.
        final latestPreviewCandidates = _messages
            .where((message) =>
                message.id.isNotEmpty &&
                !message.id.startsWith('tmp_') &&
                (message.expiresAt == null ||
                    message.expiresAt!.isAfter(DateTime.now())))
            .toList(growable: false);
        if (latestPreviewCandidates.isNotEmpty) {
          final latestPreview = latestPreviewCandidates.last;
          await _updateConversationPreview(
            withUser,
            latestPreview.text,
            latestPreview.senderId,
            latestPreview.createdAt,
            messageId: latestPreview.id,
            attachment: latestPreview.attachment,
            isGroup: data['kind']?.toString() == 'group' ||
                data['toType']?.toString() == 'group',
            deliveredAt: _messageDeliveredAt[latestPreview.id],
            seenAt: _messageSeenAt[latestPreview.id],
            isCurrentChat: true,
          );
        }

        HybridDbService.saveMessages(_messages);
        final olderRequest = _olderHistoryCompleter;
        if (olderRequest != null &&
            !olderRequest.isCompleted &&
            _olderHistoryTarget == withUser.trim().toLowerCase()) {
          final pageMadeProgress = parsed.any(
            (message) =>
                message.id.isNotEmpty &&
                !messageIdsBeforePage.contains(message.id),
          );
          olderRequest.complete(data['hasMore'] == true && pageMadeProgress);
        }
        _historyReceivedFor = withUser.trim().toLowerCase();
        notifyListeners();
        final pendingHistory = _chatHistoryCompleter;
        if (pendingHistory != null &&
            !pendingHistory.isCompleted &&
            _chatHistoryTarget == withUser.trim().toLowerCase()) {
          pendingHistory.complete(List<Message>.unmodifiable(_messages));
        }
      }
    });

    // ── Incoming / outgoing message ───────────────────────────────────────
    // novyn-chat uses 'private_message' for BOTH sending confirmation
    // and receiving from the other party.
    _socket!.on('private_message', (data) async {
      if (data is! Map) return;
      final sender =
          data['from']?.toString() ?? data['sender']?.toString() ?? '';
      final receiver =
          data['to']?.toString() ?? data['receiver']?.toString() ?? '';
      final clientTempId = data['clientTempId']?.toString();
      final msgId = data['id']?.toString() ??
          data['messageId']?.toString() ??
          clientTempId ??
          DateTime.now().millisecondsSinceEpoch.toString();

      final isOwn = sender.toLowerCase() == _myUsername?.toLowerCase();
      final isGroupMessage = data['toType']?.toString() == 'group';
      final chatPartner = isGroupMessage
          ? (data['groupId']?.toString() ??
              data['toKey']?.toString() ??
              receiver)
          : (isOwn ? receiver : sender);

      var msg = Message(
        id: msgId,
        chatId: chatPartner,
        text: data['text']?.toString() ?? '',
        isEncrypted: data['isEncrypted'] == true,
        ciphertext: data['ciphertext']?.toString(),
        iv: data['iv']?.toString(),
        senderPublicKey: data['senderPublicKey']?.toString(),
        senderId: sender,
        isFromMe: isOwn,
        createdAt: DateTime.tryParse(data['timestamp']?.toString() ?? '') ??
            DateTime.now(),
        expiresAt: DateTime.tryParse(data['expiresAt']?.toString() ?? ''),
        reactions: {},
        replyToId: data['replyTo']?['id']?.toString(),
        replyToText: data['replyTo']?['text']?.toString(),
        replyToSender: data['replyTo']?['from']?.toString(),
        attachment: data['attachment'] is Map
            ? Map<String, dynamic>.from(data['attachment'])
            : null,
        poll: data['poll'] is Map
            ? Map<String, dynamic>.from(data['poll'])
            : null,
        pinnedAt: data['pinnedAt']?.toString(),
        pinnedBy: data['pinnedBy']?.toString(),
        riddle: data['riddle'] is Map
            ? Map<String, dynamic>.from(data['riddle'])
            : null,
        game: data['game'] is Map
            ? Map<String, dynamic>.from(data['game'])
            : null,
      );

      final account = _myUsername;
      if (account == null) return;
      if (!isGroupMessage) {
        final peerKey = isOwn
            ? _peerKeys[chatPartner.toLowerCase()]
            : (msg.senderPublicKey?.isNotEmpty == true
                ? msg.senderPublicKey
                : _peerKeys[chatPartner.toLowerCase()]);
        msg = await _decryptMessageOnce(msg, account, peerKey);
      }
      if (isOwn) {
        _recentOwnMessageEchoIds.add(msgId);
        if (_recentOwnMessageEchoIds.length > 200) {
          _recentOwnMessageEchoIds.remove(_recentOwnMessageEchoIds.first);
        }
        _captureMessageStatusTimes(msgId, data);
        final explicit = data['status']?.toString().toLowerCase();
        final receivedStatus = data['seenAt'] != null || explicit == 'seen'
            ? 'seen'
            : data['deliveredAt'] != null || explicit == 'delivered'
                ? 'delivered'
                : 'sent';
        const statusRank = {'sent': 1, 'delivered': 2, 'seen': 3};
        final currentStatus = _messageStatuses[msgId];
        _messageStatuses[msgId] = currentStatus == 'failed' ||
                currentStatus == 'sending' ||
                (statusRank[currentStatus] ?? 0) >
                    (statusRank[receivedStatus] ?? 0)
            ? currentStatus!
            : receivedStatus;
        _messageStatusRevision++;
      }
      if (_myUsername != account) return;

      // Resolve only this message's reply preview. The full timeline was
      // already persisted above with saveMessage(); rescanning and rewriting
      // every historical message for each new message caused avoidable I/O.
      if (_currentChatWith?.toLowerCase() == chatPartner.toLowerCase()) {
        msg = _resolveReplyPreviewForMessage(msg);
      }

      // Reconcile the durable local outbox with the server echo. The same
      // clientTempId makes a late echo safe after an acknowledged retry.
      if (isOwn && clientTempId != null && clientTempId.isNotEmpty) {
        try {
          await SyncService().removePendingMessage(clientTempId);
        } catch (error) {
          // Keep local history rendering even if persisting the outbox removal
          // fails. The stable clientTempId makes a later retry idempotent.
          debugPrint('[NovynOutbox] Could not persist queue removal: $error');
        }
        await HybridDbService.deleteMessage(clientTempId);
      }
      // Save to local DB. A local-first delivery is never acknowledged if
      // the durable Hive write fails; ask the server to replay it instead.
      try {
        await HybridDbService.saveMessage(msg);
      } catch (error) {
        debugPrint('[NovynLocalFirst] Could not persist received message locally: $error');
        if (!isOwn && data['localFirst'] == true) {
          _socket?.emit('request_pending_local_messages');
        }
        return;
      }
      // A local-first acknowledgement is sent only after the message is durably
      // written to the recipient's account-scoped Hive database.
      if (!isOwn && data['localFirst'] == true) {
        final receivingSocket = _socket;
        if (receivingSocket != null && _isAuthenticated) {
          receivingSocket.emitWithAck(
            'ack_local_message',
            {'messageId': msgId},
            ack: (dynamic result) {
              if (result is! Map || result['ok'] != true) {
                debugPrint('[NovynLocalFirst] Delivery acknowledgement will be retried on reconnect.');
              }
            },
          );
        }
      }
      if (isOwn) unawaited(_persistMessageStatus(msgId));
      if (!isOwn && msg.attachment != null) {
        unawaited(MediaStorageService.handleIncomingAttachment(
            msg.attachment, msg.id));
      }

      // Update the open chat message list
      if (_currentChatWith != null &&
          _currentChatWith!.toLowerCase() == chatPartner.toLowerCase()) {
        // Replace optimistic temp message if present
        final idx = clientTempId != null
            ? _messages.indexWhere((m) => m.id == clientTempId)
            : -1;
        if (idx != -1) {
          final updated = List<Message>.from(_messages);
          updated[idx] = msg;
          _messages = updated;
        } else {
          // Avoid duplicates
          if (!_messages.any((m) => m.id == msgId)) {
            _messages = [..._messages, msg];
          }
        }
      } else if (!isOwn) {
        final ownUsername = (_myUsername ?? '').trim().toLowerCase();
        final mentionOrReply = data['replyTo'] != null ||
            (ownUsername.isNotEmpty &&
                msg.text.toLowerCase().contains('@' + ownUsername));
        onIncomingMessage?.call(
          chatPartner,
          msg.text,
          isGroupMessage,
          mentionOrReply,
          msgId,
        );
        // Sound and vibration remain independent user preferences.
        if (!(notificationsMuted?.call(chatPartner) ?? false)) {
          unawaited(_playIncomingMessageSound());
        }
        final vibrate = notificationsVibrate;
        if (vibrate != null) unawaited(vibrate(chatPartner));
      }

      // Update conversations list preview
      await _updateConversationPreview(
        chatPartner,
        msg.text,
        sender,
        msg.createdAt,
        messageId: msgId,
        attachment: msg.attachment,
        isGroup: isGroupMessage,
        deliveredAt: DateTime.tryParse(data['deliveredAt']?.toString() ?? ''),
        seenAt: DateTime.tryParse(data['seenAt']?.toString() ?? ''),
        isCurrentChat:
            _currentChatWith?.toLowerCase() == chatPartner.toLowerCase(),
      );

      notifyListeners();
    });

    _socket!.on('messages_expired', (data) async {
      if (data is! Map || data['ids'] is! List) return;
      final ids = (data['ids'] as List)
          .map((value) => value.toString())
          .where((value) => value.isNotEmpty)
          .toSet();
      if (ids.isEmpty) return;

      final next = _messages.where((message) => !ids.contains(message.id)).toList();
      final changed = next.length != _messages.length;
      if (changed) _messages = next;
      for (final id in ids) {
        await HybridDbService.deleteMessage(id);
      }
      if (changed) {
        if (_messages.isNotEmpty) {
          await HybridDbService.saveMessages(_messages);
        }
        notifyListeners();
      }
    });

    _socket!.on('chess_quick_signal', (data) {
      if (data is! Map || _chessQuickSignalStreamController.isClosed) return;
      _chessQuickSignalStreamController.add(Map<String, dynamic>.from(data));
    });
    _socket!.on('game_move_updated', (data) {
      if (data is! Map) return;
      final packet = Map<String, dynamic>.from(data);
      final messageId = packet['messageId']?.toString() ?? '';
      final rawGame = packet['game'];
      if (rawGame is! Map) return;
      if (!_gameUpdateStreamController.isClosed) {
        _gameUpdateStreamController.add(packet);
      }
      onGameMoveUpdated?.call(packet);
      if (messageId.isEmpty) return;
      final index = _messages.indexWhere((message) => message.id == messageId);
      if (index == -1) {
        _pendingGameUpdates[messageId] = Map<String, dynamic>.from(rawGame);
        return;
      }
      final updated = List<Message>.from(_messages);
      updated[index] =
          updated[index].copyWith(game: Map<String, dynamic>.from(rawGame));
      _messages = updated;
      HybridDbService.saveMessage(updated[index]);
      notifyListeners();
    });

    _socket!.on('riddle_updated', (data) {
      if (data is! Map) return;
      final messageId =
          data['id']?.toString() ?? data['messageId']?.toString() ?? '';
      final rawRiddle = data['riddle'];
      if (messageId.isEmpty || rawRiddle is! Map) return;
      final index = _messages.indexWhere((message) => message.id == messageId);
      if (index == -1) return;
      final updated = List<Message>.from(_messages);
      updated[index] =
          updated[index].copyWith(riddle: Map<String, dynamic>.from(rawRiddle));
      _messages = updated;
      HybridDbService.saveMessage(updated[index]);
      notifyListeners();
    });

    _socket!.on('message_pinned', (data) {
      if (data is! Map) return;
      final id = data['messageId']?.toString() ?? '';
      final index = _messages.indexWhere((message) => message.id == id);
      if (index == -1) return;
      final updated = List<Message>.from(_messages);
      updated[index] = updated[index].copyWith(
        pinnedAt:
            data['pinnedAt']?.toString() ?? DateTime.now().toIso8601String(),
        pinnedBy: data['pinnedBy']?.toString() ?? '',
      );
      _messages = updated;
      HybridDbService.saveMessage(updated[index]);
      notifyListeners();
    });

    _socket!.on('message_unpinned', (data) {
      if (data is! Map) return;
      final id = data['messageId']?.toString() ?? '';
      final index = _messages.indexWhere((message) => message.id == id);
      if (index == -1) return;
      final updated = List<Message>.from(_messages);
      updated[index] = updated[index].copyWith(pinnedAt: '', pinnedBy: '');
      _messages = updated;
      HybridDbService.saveMessage(updated[index]);
      notifyListeners();
    });

    _socket!.on('chat_wallpaper_updated', (data) {
      if (data is! Map) return;
      final from = data['from']?.toString().trim().toLowerCase() ?? '';
      final to = data['to']?.toString().trim().toLowerCase() ?? '';
      final account = _myUsername?.trim().toLowerCase() ?? '';
      final current = _currentChatWith?.trim().toLowerCase();
      final isGroup = data['toType']?.toString() == 'group';
      final wallpaper = data['wallpaper']?.toString() ?? '';

      // Cache every server-confirmed update for this account, even when the
      // conversation is not currently open. Group wallpaper keys are group
      // IDs; DM keys are always the other participant's username.
      String? cacheChatId;
      if (isGroup) {
        if (to.isNotEmpty) cacheChatId = to;
      } else if (account.isNotEmpty && from.isNotEmpty && to.isNotEmpty) {
        if (account == from) {
          cacheChatId = to;
        } else if (account == to) {
          cacheChatId = from;
        }
      } else if (current != null && (current == from || current == to)) {
        cacheChatId = current;
      }
      if (cacheChatId != null && cacheChatId.isNotEmpty) {
        unawaited(HybridDbService.saveChatWallpaper(
          cacheChatId,
          wallpaper,
          isGroup: isGroup,
        ).catchError((Object error) {
          debugPrint('[NovynChat] Could not cache chat wallpaper: $error');
        }));
      }

      final isCurrentConversation = current != null &&
          (isGroup
              ? _currentChatIsGroup && current == to
              : !_currentChatIsGroup && (current == from || current == to));
      if (isCurrentConversation) {
        _chatWallpaper = wallpaper;
        _chatWallpaperReady = true;
        notifyListeners();
      }
    });

    _socket!.on('poll_updated', (data) {
      if (data is! Map) return;
      final messageId = data['messageId']?.toString() ?? '';
      final rawPoll = data['poll'];
      if (messageId.isEmpty || rawPoll is! Map) return;
      final index = _messages.indexWhere((message) => message.id == messageId);
      if (index == -1) return;
      final updated = List<Message>.from(_messages);
      updated[index] = updated[index].copyWith(
        poll: Map<String, dynamic>.from(rawPoll),
      );
      _messages = updated;
      HybridDbService.saveMessage(updated[index]);
      notifyListeners();
    });

    // ── Message status (delivered / seen) ──────────────────────────────────
    _socket!.on('local_message_receipts', (data) {
      if (data is! List) return;
      final grouped = <String, Map<String, Map<String, dynamic>>>{};
      final nextConversations = List<ChatPreview>.from(_conversations);
      final accountKey = (_myUsername ?? '').trim().toLowerCase();
      var previewChanged = false;

      for (final raw in data) {
        if (raw is! Map) continue;
        final id = raw['id']?.toString() ?? '';
        final withUser = raw['with']?.toString() ?? '';
        if (id.isEmpty || withUser.isEmpty) continue;

        final incomingSeenAt =
            DateTime.tryParse(raw['seenAt']?.toString() ?? '');
        final incomingDeliveredAt =
            DateTime.tryParse(raw['deliveredAt']?.toString() ?? '');
        _captureMessageStatusTimes(id, raw);

        final seenAt = incomingSeenAt ?? _messageSeenAt[id];
        final deliveredAt =
            incomingDeliveredAt ?? _messageDeliveredAt[id] ?? seenAt;
        final currentStatus = _messageStatuses[id];
        final status = currentStatus == 'seen' || seenAt != null
            ? 'seen'
            : 'delivered';
        _messageStatuses[id] = status;

        grouped.putIfAbsent(
          withUser,
          () => <String, Map<String, dynamic>>{},
        )[id] = {
          'status': status,
          'deliveredAt': deliveredAt?.toIso8601String(),
          'seenAt': seenAt?.toIso8601String(),
          'updatedAt': DateTime.now().toIso8601String(),
        };

        // Only the latest outgoing message controls the receipt shown in its
        // home row. Ignore receipts for older messages and other conversations.
        final previewIndex = nextConversations.indexWhere((conversation) =>
            conversation.lastMessageId == id &&
            conversation.peerUid.trim().toLowerCase() ==
                withUser.trim().toLowerCase() &&
            conversation.lastMessageFrom.trim().toLowerCase() == accountKey);
        if (previewIndex >= 0) {
          final previous = nextConversations[previewIndex];
          final updated = previous.copyWith(
            lastMessageDeliveredAt:
                previous.lastMessageDeliveredAt ?? deliveredAt,
            lastMessageSeenAt: previous.lastMessageSeenAt ?? seenAt,
          );
          if (updated.lastMessageDeliveredAt !=
                  previous.lastMessageDeliveredAt ||
              updated.lastMessageSeenAt != previous.lastMessageSeenAt) {
            nextConversations[previewIndex] = updated;
            previewChanged = true;
            unawaited(HybridDbService.saveChat(updated));
          }
        }
      }

      for (final entry in grouped.entries) {
        unawaited(
          HybridDbService.saveMessageStatuses(entry.key, entry.value),
        );
      }
      if (previewChanged) {
        _conversations = nextConversations;
      }
      if (grouped.isNotEmpty) {
        _messageStatusRevision++;
        notifyListeners();
      }
    });

    _socket!.on('message_status', (data) {
      if (data is! Map) return;
      final msgId =
          data['id']?.toString() ?? data['messageId']?.toString() ?? '';
      if (msgId.isEmpty) return;
      _captureMessageStatusTimes(msgId, data);
      final explicit = data['status']?.toString().toLowerCase();
      final next =
          data['seenAt'] != null || explicit == 'seen' || explicit == 'read'
              ? 'seen'
              : data['deliveredAt'] != null || explicit == 'delivered'
                  ? 'delivered'
                  : null;
      if (next == null) return;
      final current = _messageStatuses[msgId] ?? 'sent';
      final statusAlreadyAtLeastAsStrong = current == 'seen' ||
          (current == 'delivered' && next == 'delivered');
      if (!statusAlreadyAtLeastAsStrong) {
        _messageStatuses[msgId] = next;
      }

      // Keep the Chats list preview in sync with the most recent outgoing
      // message. Otherwise the detail bubble changes state but the home-row
      // receipt stays stuck at its original value until another friend_list.
      // Even a duplicate status event may contain timestamps that were absent
      // from an older local cache, so reconcile the preview before returning.
      final deliveredAt = DateTime.tryParse(
        data['deliveredAt']?.toString() ?? '',
      );
      final seenAt = DateTime.tryParse(data['seenAt']?.toString() ?? '');
      var previewChanged = false;
      _conversations = _conversations.map((conversation) {
        if (conversation.lastMessageId != msgId) return conversation;
        final updated = conversation.copyWith(
          lastMessageDeliveredAt: conversation.lastMessageDeliveredAt ??
              deliveredAt ??
              ((next == 'delivered' || next == 'seen')
                  ? DateTime.now()
                  : null),
          lastMessageSeenAt: conversation.lastMessageSeenAt ??
              seenAt ??
              (next == 'seen' ? DateTime.now() : null),
        );
        final changed =
            updated.lastMessageDeliveredAt !=
                    conversation.lastMessageDeliveredAt ||
                updated.lastMessageSeenAt != conversation.lastMessageSeenAt;
        if (changed) {
          previewChanged = true;
          unawaited(HybridDbService.saveChat(updated));
        }
        return changed ? updated : conversation;
      }).toList(growable: false);

      if (statusAlreadyAtLeastAsStrong && !previewChanged) return;
      if (!statusAlreadyAtLeastAsStrong) {
        _messageStatusRevision++;
        unawaited(_persistMessageStatus(msgId));
      }
      notifyListeners();
    });

    // ── Edit / Unsend ─────────────────────────────────────────────────────
    _socket!.on('message_edited', (data) {
      if (data is! Map) return;
      final msgId = data['messageId']?.toString() ?? '';
      final newText = data['text']?.toString() ?? '';
      final idx = _messages.indexWhere((m) => m.id == msgId);
      if (idx != -1) {
        final updated = List<Message>.from(_messages);
        updated[idx] = updated[idx].copyWith(text: newText, edited: true);
        _messages = updated;
        HybridDbService.updateMessage(msgId, updated[idx]);
        notifyListeners();
      }
    });

    _socket!.on('message_unsent', (data) {
      if (data is! Map) return;
      final msgId = data['messageId']?.toString() ?? '';
      _messages = _messages.where((m) => m.id != msgId).toList();
      HybridDbService.deleteMessage(msgId);
      notifyListeners();
    });

    // ── Reactions ─────────────────────────────────────────────────────────
    _socket!.on('reaction_updated', (data) {
      if (data is! Map) return;
      final msgId = data['messageId']?.toString() ?? '';
      final reactions = data['reactions'];
      final idx = _messages.indexWhere((m) => m.id == msgId);
      if (idx != -1) {
        final updatedReactions = Message.parseReactions(reactions);
        final updated = List<Message>.from(_messages);
        updated[idx] = updated[idx].copyWith(reactions: updatedReactions);
        _messages = updated;
        HybridDbService.saveMessage(updated[idx]);
        notifyListeners();
      }
    });

    // ── Typing ────────────────────────────────────────────────────────────
    // novyn-chat: { from, isTyping }
    _socket!.on('typing', (data) {
      if (data is! Map) return;
      final from = data['from']?.toString() ?? '';
      final isTyping = data['isTyping'] == true;
      final isGroupTyping = data['toType']?.toString() == 'group';
      final conversationKey =
          isGroupTyping ? (data['to']?.toString() ?? '') : from;
      if (conversationKey.isEmpty) return;
      final normalizedKey = conversationKey.toLowerCase();
      final usernameKey = from.trim().toLowerCase();
      final typingUsers = _typingUsersInChats.putIfAbsent(
        normalizedKey,
        () => <String, String>{},
      );
      if (usernameKey.isNotEmpty) {
        if (isTyping) {
          typingUsers[usernameKey] = from.trim();
        } else {
          typingUsers.remove(usernameKey);
        }
      }
      if (typingUsers.isEmpty) _typingUsersInChats.remove(normalizedKey);

      if (_currentChatWith != null &&
          conversationKey.toLowerCase() == _currentChatWith!.toLowerCase()) {
        _peerIsTyping = isTyping;
      }
      _typingInChats[normalizedKey] =
          isGroupTyping ? typingUsers.isNotEmpty : isTyping;
      notifyListeners();
    });

    _socket!.on('voice_activity', (data) {
      if (data is! Map) return;
      final from = data['from']?.toString().trim() ?? '';
      final isSpeaking = data['isSpeaking'] == true;
      final isGroupActivity = data['toType']?.toString() == 'group';
      final conversationKey =
          isGroupActivity ? (data['to']?.toString() ?? '') : from;
      if (conversationKey.isEmpty || from.isEmpty) return;

      final normalizedKey = conversationKey.toLowerCase();
      final userKey = from.toLowerCase();
      final activeUsers = _voiceUsersInChats.putIfAbsent(
        normalizedKey,
        () => <String>{},
      );
      if (isSpeaking) {
        activeUsers.add(userKey);
      } else {
        activeUsers.remove(userKey);
      }
      if (activeUsers.isEmpty) _voiceUsersInChats.remove(normalizedKey);

      if (_currentChatWith?.toLowerCase() == normalizedKey) {
        _peerIsRecordingVoice = activeUsers.isNotEmpty;
      }
      notifyListeners();
    });

    // ── User presence ─────────────────────────────────────────────────────
    _socket!.on('user_status', (data) {
      if (data is! Map) return;
      final username = data['username']?.toString().trim() ?? '';
      if (username.isEmpty) return;

      final reportedPresence = data['presence']?.toString();
      final online = isPresenceOnline(data['online'] == true, reportedPresence);
      final presence = normalizePresenceLabel(
        reportedPresence,
        isOnline: online,
      );
      final hasLastSeenAt = data.containsKey('lastSeenAt');
      final lastSeenAt =
          DateTime.tryParse(data['lastSeenAt']?.toString() ?? '');
      final hasAvatarId = data.containsKey('avatarId');
      final avatarId = data['avatarId']?.toString() ?? '';
      final normalized = username.toLowerCase();
      _latestLivePresenceByUsername[normalized] = _LivePresenceSnapshot(
        revision: ++_presenceEventRevision,
        isOnline: online,
        presence: presence,
        lastSeenAt: lastSeenAt,
        hasLastSeenAt: hasLastSeenAt,
        avatarId: avatarId,
        hasAvatarId: hasAvatarId,
      );

      // Keep every Flutter surface in sync: contacts, cached chat previews,
      // and the active chat header all consume the same live presence event.
      contacts.updateStatus(
        username,
        online,
        presence: presence,
        lastSeenAt: lastSeenAt,
        clearLastSeen: hasLastSeenAt && lastSeenAt == null,
        photoUrl: hasAvatarId ? avatarId : null,
      );
      _conversations = _conversations.map((chat) {
        if (chat.isGroup ||
            !isPresenceEventForChatPeer(
              eventUsername: normalized,
              peerUid: chat.peerUid,
              peerUsername: chat.peer.username,
            )) {
          return chat;
        }
        final updatedPeer = chat.peer.copyWith(
          isOnline: online,
          status: presence ?? (online ? 'online' : 'offline'),
          lastSeen: lastSeenAt,
          clearLastSeen: hasLastSeenAt && lastSeenAt == null,
          photoUrl: hasAvatarId ? avatarId : chat.peer.photoUrl,
        );
        return chat.copyWith(peer: updatedPeer);
      }).toList();

      onUserStatusChanged?.call(username, online);
      notifyListeners();
    });

    // ── Friend events ─────────────────────────────────────────────────────
    _socket!.on('friend_request_received', (data) {
      // UI layer handles this — just refresh
      _socket!.emit('resume_session');
    });

    _socket!.on('friend_request_accepted', (_) {
      _socket!.emit('resume_session');
    });

    _socket!.on('message_request_declined', (data) async {
      if (data is! Map) return;
      final username = data['by']?.toString().trim() ?? '';
      if (username.isEmpty) return;
      final key = username.toLowerCase();
      await HybridDbService.deleteChat(key);
      if (_currentChatWith?.toLowerCase() == key) {
        _messages = [];
        _currentChatWith = null;
        _currentChatIsGroup = false;
      }
      _conversations = _conversations
          .where((conversation) => conversation.peerUid.toLowerCase() != key)
          .toList();
      notifyListeners();
    });

    _socket!.on('friend_removed', (data) {
      if (data is! Map) return;
      final username = data['username']?.toString() ?? '';
      _conversations = _conversations
          .where((c) => c.peerUid.toLowerCase() != username.toLowerCase())
          .toList();
      notifyListeners();
    });

    _socket!.on('friend_username_changed', (data) {
      if (data is! Map) return;
      final oldUsername = data['oldUsername']?.toString().trim() ?? '';
      final newUsername = data['newUsername']?.toString().trim() ?? '';
      if (oldUsername.isEmpty || newUsername.isEmpty) return;
      contacts.renameUser(oldUsername, newUsername);
      final oldKey = oldUsername.toLowerCase();
      final newKey = newUsername.toLowerCase();
      _conversations = _conversations.map((chat) {
        if (chat.isGroup || chat.peerUid.toLowerCase() != oldKey) return chat;
        final renamedPeer = chat.peer.copyWith(username: newUsername);
        return chat.copyWith(peer: renamedPeer, peerUid: newUsername);
      }).toList();
      if (_currentChatWith?.toLowerCase() == oldKey) {
        _currentChatWith = newUsername;
      }
      unawaited(HybridDbService.saveChats(_conversations));
      notifyListeners();
    });

    // ── Profile update ────────────────────────────────────────────────────
    _socket!.on('profile_updated', (data) {
      if (data is Map) onProfileData?.call(Map<String, dynamic>.from(data));
      // Notify AuthService to refresh — wired via callback below
      onProfileUpdated?.call();
    });

    _socket!.on('user_profile_updated', (data) {
      if (data is! Map) return;
      final profile = Map<String, dynamic>.from(data);
      final username = profile['username']?.toString().trim() ?? '';
      if (username.isEmpty) return;
      contacts.updateProfile(profile);
      _conversations = _conversations.map((chat) {
        if (chat.isGroup ||
            chat.peerUid.toLowerCase() != username.toLowerCase()) return chat;
        final updatedPeer = chat.peer.copyWith(
          name: profile['displayName']?.toString(),
          bio: profile['bio']?.toString(),
          photoUrl: profile['avatarId']?.toString(),
        );
        return chat.copyWith(peer: updatedPeer);
      }).toList();
      unawaited(HybridDbService.saveChats(_conversations));
      notifyListeners();
    });

    // ── Call signaling ────────────────────────────────────────────────────
    _socket!.on('call_incoming', (data) {
      onCallInviteCallback?.call(Map<String, dynamic>.from(data));
    });

    _socket!.on('call_accepted', (data) {
      onCallAcceptedCallback
          ?.call(data is Map ? Map<String, dynamic>.from(data) : {});
    });

    _socket!.on('call_rejected', (_) {
      onCallRejectedCallback?.call();
    });

    _socket!.on('call_ended', (data) {
      final packet = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
      onCallEndedCallback?.call(packet);
    });
    _socket!.on('call_peer_reconnecting', (data) {
      onCallPeerReconnectingCallback
          ?.call(data is Map ? Map<String, dynamic>.from(data) : {});
    });
    _socket!.on('call_peer_reconnected', (data) {
      onCallPeerReconnectedCallback
          ?.call(data is Map ? Map<String, dynamic>.from(data) : {});
    });

    _socket!.on('call_media_upgrade_request', (data) {
      onCallMediaUpgradeRequestCallback
          ?.call(data is Map ? Map<String, dynamic>.from(data) : {});
    });
    _socket!.on('call_media_upgrade_response', (data) {
      onCallMediaUpgradeResponseCallback
          ?.call(data is Map ? Map<String, dynamic>.from(data) : {});
    });
    _socket!.on('call_screen_share_changed', (data) {
      onCallScreenShareChangedCallback
          ?.call(data is Map ? Map<String, dynamic>.from(data) : {});
    });

    _socket!.on('group_call_promoted', (data) {
      if (data is Map) onGroupCallPromotedCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_invitation', (data) {
      if (data is Map) onGroupCallInvitationCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_joined', (data) {
      if (data is Map) onGroupCallJoinedCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_participant_joined', (data) {
      if (data is Map) onGroupCallParticipantJoinedCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_participant_left', (data) {
      if (data is Map) onGroupCallParticipantLeftCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_participant_reconnecting', (data) {
      if (data is Map) {
        onGroupCallParticipantReconnectingCallback?.call(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('group_call_participant_reconnected', (data) {
      if (data is Map) {
        onGroupCallParticipantReconnectedCallback?.call(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('group_call_resumed', (data) {
      if (data is Map) onGroupCallResumedCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_ended', (data) {
      if (data is Map) {
        final packet = Map<String, dynamic>.from(data);
        onGroupCallEndedCallback?.call(packet);
      }
    });
    _socket!.on('group_call_invitation_declined', (data) {
      if (data is Map) onGroupCallInvitationDeclinedCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_invitation_expired', (data) {
      if (data is Map) onGroupCallInvitationExpiredCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_media_state', (data) {
      if (data is Map) onGroupCallMediaStateCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_screen_share_state', (data) {
      if (data is Map) onGroupCallScreenShareStateCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_screen_share_denied', (data) {
      if (data is Map) onGroupCallScreenShareDeniedCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('group_call_signal', (data) {
      if (data is! Map) return;
      final packet = Map<String, dynamic>.from(data);
      final handler = onGroupCallSignalCallback;
      if (handler != null) {
        handler(packet);
      } else {
        _pendingGroupCallSignals.add(packet);
        if (_pendingGroupCallSignals.length > 120) {
          _pendingGroupCallSignals.removeRange(0, _pendingGroupCallSignals.length - 120);
        }
      }
    });

    // ── WebRTC signaling ──────────────────────────────────────────────────
    _socket!.on('webrtc_signal', (data) {
      if (data is Map) {
        final signal = data['signal'];
        if (signal is Map) {
          final type = signal['type']?.toString() ?? '';
          if (type == 'offer') {
            onWebRTCOffer?.call(Map<String, dynamic>.from(signal));
          } else if (type == 'answer') {
            onWebRTCAnswer?.call(Map<String, dynamic>.from(signal));
          } else if (type == 'candidate') {
            onWebRTCIceCandidate?.call(Map<String, dynamic>.from(signal));
          }
        }
        onWebRTCSignalCallback?.call(Map<String, dynamic>.from(data));
      }
    });

    _socket!.on('chess_voice_invite', (data) {
      if (data is Map) onChessVoiceInviteCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('chess_voice_peer_joined', (data) {
      if (data is Map) onChessVoicePeerJoinedCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('chess_voice_signal', (data) {
      if (data is Map) onChessVoiceSignalCallback?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('chess_voice_peer_left', (data) {
      if (data is Map) onChessVoicePeerLeftCallback?.call(Map<String, dynamic>.from(data));
    });

    _socket!.on('random_game_restored', (data) {
      if (data is! Map) return;
      final packet = Map<String, dynamic>.from(data);
      final sessionId = packet['sessionId']?.toString() ?? '';
      final game = packet['game'];
      if (sessionId.isEmpty || game is! Map) return;
      _randomGames[sessionId] = Map<String, dynamic>.from(game);
      if (!_gameUpdateStreamController.isClosed) {
        _gameUpdateStreamController.add(packet);
      }
      notifyListeners();
    });
    _socket!.on('random_match_found', (data) {
      if (data is! Map) return;
      final packet = Map<String, dynamic>.from(data);
      final sessionId = packet['sessionId']?.toString() ?? '';
      final game = packet['game'];
      if (sessionId.isNotEmpty && game is Map) {
        _randomGames[sessionId] = Map<String, dynamic>.from(game);
        if (!_gameUpdateStreamController.isClosed) {
          _gameUpdateStreamController.add(packet);
        }
        notifyListeners();
      }
      onRandomMatchFound?.call(packet);
    });
    _socket!.on('random_game_updated', (data) {
      if (data is! Map) return;
      final packet = Map<String, dynamic>.from(data);
      final sessionId = packet['sessionId']?.toString() ?? '';
      final game = packet['game'];
      if (sessionId.isEmpty || game is! Map) return;
      _randomGames[sessionId] = Map<String, dynamic>.from(game);
      if (!_gameUpdateStreamController.isClosed) {
        _gameUpdateStreamController.add(packet);
      }
      notifyListeners();
      onRandomGameUpdated?.call(packet);
    });
    _socket!.on('random_game_chat_message', (data) {
      if (data is! Map) return;
      final packet = Map<String, dynamic>.from(data);
      final sessionId = packet['sessionId']?.toString() ?? '';
      if (sessionId.isEmpty) return;
      final messages = _randomGameChats.putIfAbsent(
        sessionId,
        () => <Map<String, dynamic>>[],
      );
      final messageId = packet['id']?.toString() ?? '';
      if (messageId.isNotEmpty &&
          messages.any((message) => message['id']?.toString() == messageId)) {
        return;
      }
      messages.add(packet);
      if (messages.length > 50) messages.removeRange(0, messages.length - 50);
      notifyListeners();
    });
    _socket!.on('random_match_timeout', (data) {
      if (data is Map) onRandomMatchTimeout?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('game_invite_accepted', (data) {
      if (data is Map) onGameInviteAccepted?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('game_invitation_received', (data) {
      if (data is Map) {
        final packet = Map<String, dynamic>.from(data);
        if (!_gameInvitationStreamController.isClosed) {
          _gameInvitationStreamController.add(packet);
        }
        onGameInvitationReceived?.call(packet);
      }
    });
    _socket!.on('game_invite_timeout', (data) {
      if (data is Map) {
        final packet = Map<String, dynamic>.from(data);
        final gameType = packet['gameType']?.toString().toLowerCase();
        final messageId = packet['messageId']?.toString() ?? '';
        if (gameType == 'rajamantri' && messageId.isNotEmpty) {
          _rajaMantriExpiredInvites.add(messageId);
          _rajaMantriInviteSessions.remove(messageId);
          notifyListeners();
        }
        if (!_gameInvitationTimeoutStreamController.isClosed) {
          _gameInvitationTimeoutStreamController.add(packet);
        }
        onGameInviteTimeout?.call(packet);
      }
    });

    _socket!.on('rajamantri_match_progress', (data) {
      if (data is Map) onRajaMantriMatchProgress?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('rajamantri_match_found', (data) {
      if (data is Map) onRajaMantriMatchFound?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('rajamantri_match_timeout', (data) {
      if (data is Map) onRajaMantriMatchTimeout?.call(Map<String, dynamic>.from(data));
    });

    _socket!.on('rajamantri_game_abandoned', (data) {
      if (data is Map) {
        onRajaMantriGameAbandoned?.call(Map<String, dynamic>.from(data));
      }
    });

    _socket!.on('rajamantri_game_updated', (data) {
      if (data is! Map) return;
      final packet = Map<String, dynamic>.from(data);
      final sessionId = packet['sessionId']?.toString() ?? '';
      final game = packet['game'];
      if (sessionId.isEmpty || game is! Map) return;
      _rajaMantriGames[sessionId] = Map<String, dynamic>.from(game);
      notifyListeners();
      onRajaMantriGameUpdated?.call(packet);
    });

    _socket!.on('rajamantri_room_started', (data) {
      if (data is! Map) return;
      final packet = Map<String, dynamic>.from(data);
      final sessionId = packet['sessionId']?.toString() ?? '';
      if (sessionId.isEmpty) return;
      final messageId = packet['messageId']?.toString() ?? '';
      if (messageId.isNotEmpty) {
        _rajaMantriExpiredInvites.remove(messageId);
        _rajaMantriInviteSessions[messageId] = sessionId;
      }
      notifyListeners();
      onRajaMantriRoomStarted?.call(packet);
    });

    // ── Server error messages ─────────────────────────────────────────────
    _socket!.on('error_message', (data) {
      final message = data is Map ? data['message'] : data;
      debugPrint('[NovynSocket] Server error: $message');
    });
  }

  void _markSocketAuthenticated() {
    if (!_isConnected) return;
    _socketAuthRetryTimer?.cancel();
    _socketAuthRetryTimer = null;
    _socketAuthRetryAttempt = 0;
    _transportReconnectAttempt = 0;
    _isAuthenticated = true;
    _authenticatedEventController.add(null);
    SyncService().setOnlineStatus(true);
    _startPendingOutboxRetry();
    if (!_stealthPreferenceSynced) {
      _stealthPreferenceSynced = true;
      unawaited(_syncStealthModePreference());
    }
    // Discover requests made before authentication are intentionally not sent.
    // Fetch the online directory only after the server has accepted this session.
    requestDiscover();
    // A chat can be opened while the app is resuming and the socket is still
    // unauthenticated. Re-request its state only after session authentication.
    _requestActiveChatRefresh();
    if (_voiceActivityTargetUsername != null) {
      _emitVoiceActivity(true);
    }
    final ready = _authenticationReady;
    if (ready != null && !ready.isCompleted) ready.complete();
    onAuthenticated?.call();
  }

  Future<void> _waitForSocketAuthentication() async {
    if (_isConnected && _isAuthenticated) return;
    if (!ApiService.hasAccessSessionCookie) {
      throw StateError(
        'Your Novyn session is being restored. Please reconnect once verification finishes.',
      );
    }

    // Poll the live transport/auth state rather than awaiting a completer that
    // can become detached when a socket disconnects and is replaced.
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!_isConnected || !_isAuthenticated) {
      if (_manualDisconnect) {
        throw StateError(
            'Reconnect to Novyn before changing account settings.');
      }

      // Recover a dropped transport instead of waiting passively for a
      // reconnect that may never be scheduled (for example after process
      // resume). A connected-but-unauthenticated socket is handled by the
      // handshake watchdog above.
      if (!_isConnected && !_isConnecting && _serverUrl != null &&
          _myUsername != null) {
        _doConnect();
      } else if (_isConnected &&
          !_isAuthenticated &&
          _socketAuthRetryTimer == null) {
        _scheduleSocketAuthRecovery();
      }

      if (DateTime.now().isAfter(deadline)) {
        throw StateError(
          _isConnected
              ? 'Novyn is still verifying your session. Please wait and try again.'
              : 'Novyn could not reconnect. Check your connection and try again.',
        );
      }
      await Future<void>.delayed(
        Duration(milliseconds: _isConnected ? 120 : 250),
      );
    }
  }

  Future<void> _requireAuthenticatedConnection() async {
    await _waitForSocketAuthentication();
    if (_socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError(
          'Novyn is reconnecting securely. Please try again in a moment.');
    }
  }

  Future<void> _registerEncryptionIdentity() async {
    final account = _myUsername;
    final connection = _socket;
    if (account == null ||
        connection == null ||
        !_isConnected ||
        !_isAuthenticated) return;
    if (_registeredIdentityAccount == account.toLowerCase()) return;
    final active = _identityRegistration;
    if (active != null) return active;

    final task = () async {
      try {
        // After reinstall or Clear Storage, do not silently generate and
        // publish a replacement identity when this account already has a
        // recoverable key. That would strand new messages on the temporary
        // identity before the user has a chance to restore the original.
        if (!await encryption.hasLocalIdentity(account)) {
          final recoveryReply = Completer<Map<String, dynamic>>();
          connection.emitWithAck(
            'get_e2ee_identity_backup',
            const <String, dynamic>{},
            ack: (dynamic result) {
              if (!recoveryReply.isCompleted) {
                recoveryReply.complete(result is Map
                    ? Map<String, dynamic>.from(result)
                    : <String, dynamic>{'ok': false});
              }
            },
          );
          final recoveryState = await recoveryReply.future.timeout(
            const Duration(seconds: 8),
            onTimeout: () => <String, dynamic>{'ok': false},
          );
          if (recoveryState['ok'] != true) {
            throw StateError(
                'Could not verify this account’s E2EE recovery state. Reconnect and try again.');
          }
          if (recoveryState['backup'] is Map) {
            throw StateError(
                'This account has an E2EE recovery backup. Restore it from Settings → Chat Settings before sending messages.');
          }
        }
        final publicKey = await encryption.initializeIdentity(account);
        if (publicKey.isEmpty ||
            _myUsername != account ||
            _socket != connection ||
            !_isConnected) return;
        final completer = Completer<Map<String, dynamic>>();
        connection.emitWithAck('register_public_key', {'publicKey': publicKey},
            ack: (dynamic result) {
          if (!completer.isCompleted) {
            completer.complete(result is Map
                ? Map<String, dynamic>.from(result)
                : <String, dynamic>{'ok': false});
          }
        });
        final result = await completer.future.timeout(
          const Duration(seconds: 12),
          onTimeout: () => <String, dynamic>{'ok': false},
        );
        if (result['ok'] == true &&
            _myUsername == account &&
            _socket == connection) {
          _registeredIdentityAccount = account.toLowerCase();
          unawaited(decryptCurrentMessages());
        } else {
          debugPrint(
              '[NovynE2EE] Device identity registration was not confirmed.');
        }
      } catch (error) {
        debugPrint('[NovynE2EE] Identity setup failed: $error');
        if (error is StateError &&
            error.message.toString().contains('E2EE recovery backup')) {
          rethrow;
        }
      }
    }();

    _identityRegistration = task;
    try {
      await task;
    } finally {
      if (identical(_identityRegistration, task)) _identityRegistration = null;
    }
  }

  Future<void> saveE2eeIdentityBackup(String recoveryPassword) async {
    await _waitForSocketAuthentication();
    final account = _myUsername;
    final connection = _socket;
    if (account == null || connection == null) {
      throw StateError(
          'Sign in to Novyn before backing up your encryption key.');
    }
    await _registerEncryptionIdentity();
    if (_registeredIdentityAccount != account.toLowerCase()) {
      throw StateError(
          'Novyn could not verify the active encryption identity.');
    }
    final publicKey = await encryption.initializeIdentity(account);
    final backup = await encryption.exportIdentityRecoveryBackup(
      account,
      recoveryPassword,
    );
    final completer = Completer<Map<String, dynamic>>();
    connection.emitWithAck(
      'save_e2ee_identity_backup',
      {'publicKey': publicKey, 'backup': backup},
      ack: (dynamic result) {
        if (!completer.isCompleted) {
          completer.complete(result is Map
              ? Map<String, dynamic>.from(result)
              : <String, dynamic>{'ok': false});
        }
      },
    );
    final result = await completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{'ok': false},
    );
    if (result['ok'] != true) {
      throw StateError(
        result['message']?.toString() ??
            'The encrypted recovery backup could not be saved.',
      );
    }
  }

  Future<void> restoreE2eeIdentityBackup(String recoveryPassword) async {
    await _waitForSocketAuthentication();
    final account = _myUsername;
    final connection = _socket;
    if (account == null || connection == null) {
      throw StateError(
          'Sign in to Novyn before restoring your encryption key.');
    }
    final completer = Completer<Map<String, dynamic>>();
    connection.emitWithAck(
      'get_e2ee_identity_backup',
      const <String, dynamic>{},
      ack: (dynamic result) {
        if (!completer.isCompleted) {
          completer.complete(result is Map
              ? Map<String, dynamic>.from(result)
              : <String, dynamic>{'ok': false});
        }
      },
    );
    final result = await completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{'ok': false},
    );
    if (result['ok'] != true || result['backup'] is! Map) {
      throw StateError(
        result['message']?.toString() ??
            'No E2EE recovery backup exists for this account yet.',
      );
    }
    final backup = Map<String, dynamic>.from(result['backup'] as Map);
    final restoredPublicKey = await encryption.restoreIdentityRecoveryBackup(
      backup,
      account,
      recoveryPassword,
    );
    final serverPublicKey = result['publicKey']?.toString() ?? '';
    if (!MessageEncryptionService.samePublicKey(
        restoredPublicKey, serverPublicKey)) {
      throw StateError(
          'The account recovery backup does not match its registered identity.');
    }

    // Re-publish the recovered identity and discard peer keys cached against
    // the temporary identity created on this device before restore.
    _registeredIdentityAccount = null;
    _peerKeys.clear();
    await _registerEncryptionIdentity();
    if (_registeredIdentityAccount != account.toLowerCase()) {
      throw StateError(
          'The recovered encryption identity could not be registered.');
    }
    if (_currentChatWith != null) {
      connection.emit('get_history', {
        'to': _currentChatWith,
        'kind': _currentChatIsGroup ? 'group' : 'friend',
      });
      unawaited(decryptCurrentMessages());
    }
  }

  // ── Parse friend_list payload into ChatPreview list ───────────────────────
  void _applyMessageRequestSnapshot(dynamic data) {
    if (data is! Map) return;
    List<Map<String, dynamic>> copyEntries(dynamic raw) {
      if (raw is! List) return <Map<String, dynamic>>[];
      return raw.whereType<Map>()
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList(growable: false);
    }
    _incomingMessageRequests = copyEntries(data['incoming']);
    _sentMessageRequests = copyEntries(data['sent']);
    notifyListeners();
  }

  void _handleFriendList(dynamic data) {
    // Socket.IO callbacks do not await async handlers. Keep failures contained
    // so one malformed friend record cannot escape as an unhandled async error.
    unawaited(_applyFriendList(data));
  }

  void _mergeLivePresenceEventsIntoFriendList({
    required List<UserModel> peers,
    required List<ChatPreview> previews,
    required int newerThanRevision,
  }) {
    final updates = _latestLivePresenceByUsername.entries
        .where((entry) => entry.value.revision > newerThanRevision)
        .toList()
      ..sort((left, right) =>
          left.value.revision.compareTo(right.value.revision));

    for (final entry in updates) {
      final username = entry.key;
      final live = entry.value;

      UserModel applyPresence(UserModel user) {
        if (user.username.trim().toLowerCase() != username) return user;
        return user.copyWith(
          isOnline: live.isOnline,
          status: live.presence ??
              (live.isOnline ? 'online' : 'offline'),
          lastSeen: live.lastSeenAt,
          clearLastSeen: live.hasLastSeenAt && live.lastSeenAt == null,
          photoUrl: live.hasAvatarId ? live.avatarId : user.photoUrl,
        );
      }

      for (var index = 0; index < peers.length; index++) {
        peers[index] = applyPresence(peers[index]);
      }
      for (var index = 0; index < previews.length; index++) {
        final chat = previews[index];
        if (chat.isGroup ||
            chat.peer.username.trim().toLowerCase() != username) {
          continue;
        }
        previews[index] = chat.copyWith(peer: applyPresence(chat.peer));
      }
    }
  }

  Future<void> _applyFriendList(dynamic data) async {
    if (_usernameMigrationInProgress) return;
    if (data is Map && data['hiddenChats'] is List) {
      final nextHidden = (data['hiddenChats'] as List)
          .map((value) => value.toString().trim().toLowerCase())
          .where((value) => value.isNotEmpty)
          .toSet();
      final hiddenChanged =
          nextHidden.length != _hiddenChatUsernames.length ||
          !nextHidden.containsAll(_hiddenChatUsernames);
      if (hiddenChanged) {
        _hiddenChatUsernames
          ..clear()
          ..addAll(nextHidden);
        // Notify before awaiting encrypted preview decryption. The chat list
        // can remove server-hidden rows immediately, without waiting for every
        // latest-message preview to decrypt.
        notifyListeners();
      }
    }
    final rawList =
        data is List ? data : (data is Map ? data['friends'] : null);
    if (rawList is! List) return;
    final account = _myUsername;
    if (account == null || account.isEmpty) return;

    // Snapshot parsing may await message-preview decryption. Any newer
    // user_status event received after this point must win when this snapshot
    // is finally published.
    final presenceRevisionAtStart = _presenceEventRevision;

    try {
      final list = rawList
          .whereType<Map>()
          .map((item) {
            try {
              return Map<String, dynamic>.from(item);
            } catch (_) {
              return null;
            }
          })
          .whereType<Map<String, dynamic>>()
          .toList();

      final peers = <UserModel>[];
      final previews = <ChatPreview>[];
      for (final item in list) {
        final directUsername = item['username']?.toString().trim() ?? '';
        final groupId = item['groupId']?.toString().trim() ?? '';
        // groupId can be present as auxiliary metadata on some direct-chat
        // snapshots; only treat it as a group when the server explicitly marks
        // the conversation kind or there is no direct username.
        final isGroupConversation =
            item['kind']?.toString().toLowerCase() == 'group' ||
                (directUsername.isEmpty && groupId.isNotEmpty);
        final username = directUsername.isNotEmpty ? directUsername : groupId;
        if (username.isEmpty) continue;

        final suppliedDisplayName =
            (item['displayName'] ?? item['name'] ?? '').toString().trim();
        // Empty strings are not useful display labels; preserve the stored
        // profile value but consistently fall back to the account username.
        final displayName =
            suppliedDisplayName.isNotEmpty ? suppliedDisplayName : username;
        // The relay keeps the encrypted envelope in lastMessageData. The
        // legacy lastMessage field may not contain the ciphertext/IV.
        final lastMsg = item['lastMessageData'] ?? item['lastMessage'];
        final hasConversationActivity =
            (item['lastTimestamp']?.toString().trim().isNotEmpty ?? false) ||
                (lastMsg is Map && lastMsg.isNotEmpty) ||
                (lastMsg != null && lastMsg.toString().trim().isNotEmpty);
        // The server friend list also contains accepted contacts. Keep those
        // in Contacts/Discover, but do not create a Chats row until a first
        // message has actually started the conversation.
        if (!hasConversationActivity) continue;

        if (item['publicKey'] != null) {
          _peerKeys[username.toLowerCase()] = item['publicKey'].toString();
        }

        final reportedPresence = item['presence']?.toString();
        final isOnline = isPresenceOnline(
          item['online'] == true,
          reportedPresence,
        );
        final peerModel = UserModel(
          uid: username,
          name: displayName,
          username: username,
          email: '',
          bio: item['bio']?.toString() ?? '',
          createdAt: DateTime.tryParse(item['createdAt']?.toString() ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0),
          isOnline: isOnline,
          status: normalizePresenceLabel(
            reportedPresence,
            isOnline: isOnline,
          ),
          lastSeen: DateTime.tryParse(item['lastSeenAt']?.toString() ?? ''),
          photoUrl: item['avatarId']?.toString() ?? '',
        );
        peers.add(peerModel);

        final latestMessageData = lastMsg is Map ? lastMsg : null;
        final latestMessageId = (latestMessageData?['id'] ??
                latestMessageData?['messageId'] ??
                item['lastMessageId'] ??
                '')
            .toString();
        final latestMessageFrom = (latestMessageData?['from'] ??
                latestMessageData?['sender'] ??
                item['lastFrom'] ??
                item['lastMessageFrom'] ??
                '')
            .toString();
        final latestDeliveredAt = DateTime.tryParse(
          (latestMessageData?['deliveredAt'] ??
                  item['lastMessageDeliveredAt'] ??
                  '')
              .toString(),
        );
        final latestSeenAt = DateTime.tryParse(
          (latestMessageData?['seenAt'] ??
                  item['lastMessageSeenAt'] ??
                  '')
              .toString(),
        );

        previews.add(ChatPreview(
          chatId: username.toLowerCase(),
          peerUid: username,
          peer: peerModel,
          isGroup: isGroupConversation,
          lastMessage: lastMsg is Map
              ? (lastMsg['isEncrypted'] == true
                  ? '🔒 Encrypted message'
                  : _chatListPreviewText(
                      lastMsg['text']?.toString(),
                      lastMsg['attachment'] is Map
                          ? Map<String, dynamic>.from(lastMsg['attachment'])
                          : null,
                    ))
              : lastMsg?.toString() ?? '',
          lastMessageId: latestMessageId,
          lastMessageFrom: latestMessageFrom,
          lastMessageDeliveredAt: latestDeliveredAt,
          lastMessageSeenAt: latestSeenAt,
          // Conversations without a message have no activity time.
          // Keep a stable old sentinel for sorting; the UI hides this value.
          lastTime:
              DateTime.tryParse(item['lastTimestamp']?.toString() ?? '') ??
                  DateTime(2000),
          unreadCount: (item['unreadCount'] as num?)?.toInt() ?? 0,
        ));
      }

      // Track peers whose restored local preview wins reconciliation so a
      // stale encrypted envelope from the same friend_list snapshot cannot
      // overwrite the repaired preview during the decryption pass.
      final locallyPreferredPreviewPeers = <String>{};
      // A server friend_list can briefly omit conversations (including
      // non-friend message threads) or their last-message metadata. Keep durable
      // local previews unless the user explicitly hid that chat.
      try {
        final serverPeers = <String, Map<String, dynamic>>{};
        for (final item in list) {
          final direct = item['username']?.toString().trim() ?? '';
          final groupId = item['groupId']?.toString().trim() ?? '';
          final isGroup = item['kind']?.toString().toLowerCase() == 'group' ||
              (direct.isEmpty && groupId.isNotEmpty);
          final peer = (direct.isNotEmpty ? direct : groupId).toLowerCase();
          if (peer.isNotEmpty) serverPeers[peer] = {...item, '_isGroup': isGroup};
        }
        // Read Hive directly here: HybridDbService.getChats overlays Drift rows,
        // which may still be stale immediately after a restore writes Hive.
        final cachedRows = await LocalDbService.getChats();
        final cachedPeerIds = cachedRows
            .map((chat) => chat['peerUid']?.toString() ?? '')
            .where((peer) => peer.isNotEmpty)
            .toList(growable: false);
        final cachedUsers = await HybridDbService.getUsers(cachedPeerIds);
        for (final cached in cachedRows) {
          final peerUid = cached['peerUid']?.toString().trim() ?? '';
          final peerKey = peerUid.toLowerCase();
          if (peerKey.isEmpty) continue;

          final cachedTime = DateTime.tryParse(
                cached['lastTime']?.toString() ?? '',
              ) ??
              DateTime(2000);
          final cachedMessage = cached['lastMessage']?.toString() ?? '';
          final cachedMessageId = cached['lastMessageId']?.toString() ?? '';
          final existingPreviewIndex = previews.indexWhere(
            (chat) => chat.peerUid.toLowerCase() == peerKey,
          );

          // A restored local conversation can be newer than the server's
          // friend_list metadata. Reconcile by activity timestamp instead of
          // blindly trusting a stale server preview for an existing peer.
          if (existingPreviewIndex >= 0) {
            final serverPreview = previews[existingPreviewIndex];
            final cachedHasPreview =
                cachedMessage.isNotEmpty || cachedMessageId.isNotEmpty;
            final sameActivityTime =
                cachedTime.isAtSameMomentAs(serverPreview.lastTime);
            final cachedPreviewDiffers =
                cachedMessage != serverPreview.lastMessage ||
                cachedMessageId != serverPreview.lastMessageId;
            // A legacy local cache may only contain the generic [File] label,
            // while the server's latest-message envelope now includes the
            // actual attachment filename. Do not let that older placeholder
            // overwrite the more useful server preview for the same message.
            final serverHasBetterFileName =
                cachedMessageId.isNotEmpty &&
                cachedMessageId == serverPreview.lastMessageId &&
                _isGenericAttachmentPreviewText(cachedMessage) &&
                serverPreview.lastMessage.trim().isNotEmpty &&
                !_isGenericAttachmentPreviewText(serverPreview.lastMessage);
            // A restored backup can correct the text/ID without changing the
            // message timestamp (for example, same-second messages or edits).
            // Prefer that durable local preview on ties as well as newer times.
            final cachedIsNewer = cachedHasPreview &&
                !serverHasBetterFileName &&
                (cachedTime.isAfter(serverPreview.lastTime) ||
                    (sameActivityTime && cachedPreviewDiffers));
            if (cachedIsNewer) {
              previews[existingPreviewIndex] = serverPreview.copyWith(
                lastMessage: cachedMessage,
                lastTime: cachedTime,
                lastMessageId: cachedMessageId,
                lastMessageFrom: cached['lastMessageFrom']?.toString() ?? '',
                lastMessageDeliveredAt: DateTime.tryParse(
                  cached['lastMessageDeliveredAt']?.toString() ?? '',
                ),
                lastMessageSeenAt: DateTime.tryParse(
                  cached['lastMessageSeenAt']?.toString() ?? '',
                ),
                clearLastMessageReceipts:
                    cachedMessageId != serverPreview.lastMessageId,
              );
              locallyPreferredPreviewPeers.add(peerKey);
            }
            continue;
          }

          final serverPeer = serverPeers[peerKey];
          final isGroup = serverPeer?['_isGroup'] == true || cached['isGroup'] == true;
          if (!isGroup && _hiddenChatUsernames.contains(peerKey)) continue;
          final lastTime = DateTime.tryParse(cached['lastTime']?.toString() ?? '') ?? DateTime(2000);
          final lastMessage = cached['lastMessage']?.toString() ?? '';
          final lastMessageId = cached['lastMessageId']?.toString() ?? '';
          if (lastTime.year <= 2000 && lastMessage.isEmpty && lastMessageId.isEmpty) continue;
          final cachedPeer = cachedUsers[peerUid] ?? UserModel(
            uid: peerUid,
            name: (serverPeer?['displayName'] ?? serverPeer?['name'] ?? peerUid).toString(),
            username: peerUid,
            email: '',
            bio: serverPeer?['bio']?.toString() ?? '',
            createdAt: DateTime.fromMillisecondsSinceEpoch(0),
          );
          // The local message preview may be newer than the server's message
          // metadata, but its cached user presence is never authoritative.
          // Always reconcile the Home row with the latest server contact record.
          final peerModel = isGroup
              ? cachedPeer
              : mergeServerPresenceIntoCachedUser(cachedPeer, serverPeer);
          previews.add(ChatPreview(
            chatId: cached['chatId']?.toString() ?? peerKey,
            peerUid: peerUid,
            peer: peerModel,
            isGroup: isGroup,
            lastMessage: lastMessage,
            lastMessageId: lastMessageId,
            lastMessageFrom: cached['lastMessageFrom']?.toString() ?? '',
            lastMessageDeliveredAt: DateTime.tryParse(cached['lastMessageDeliveredAt']?.toString() ?? ''),
            lastMessageSeenAt: DateTime.tryParse(cached['lastMessageSeenAt']?.toString() ?? ''),
            lastTime: lastTime,
            unreadCount: (cached['unreadCount'] as num?)?.toInt() ?? 0,
            isPinned: cached['isPinned'] == true,
            isArchived: cached['isArchived'] == true,
          ));
        }
      } catch (error) {
        debugPrint('[NovynSocket] Local chat preview merge failed: $error');
      }

      // Decrypt the latest encrypted previews before publishing the snapshot.
      // Publishing the placeholder first caused the Chats list to flash
      // "Encrypted message" while each preview was decrypted asynchronously.
      for (final item in list) {
        try {
          final raw = item['lastMessageData'] ?? item['lastMessage'];
          if (raw is! Map || raw['isEncrypted'] != true) continue;
          final peer = item['username']?.toString() ?? '';
          if (peer.isEmpty) continue;

          final previewIndex = previews.indexWhere(
            (chat) => chat.peerUid.toLowerCase() == peer.toLowerCase(),
          );
          if (previewIndex < 0) continue;
          final localPreview = previews[previewIndex].lastMessage;
          if (locallyPreferredPreviewPeers.contains(peer.toLowerCase())) {
            final serverMessageId =
                (raw['id'] ?? raw['messageId'] ?? '').toString();
            final localMessageId = previews[previewIndex].lastMessageId;
            final serverEnvelopeIsStale = localMessageId.isNotEmpty &&
                serverMessageId.isNotEmpty &&
                localMessageId != serverMessageId;
            final localPreviewIsReadable = localPreview.isNotEmpty &&
                localPreview != '🔒 Encrypted message' &&
                localPreview != 'Encrypted message';
            if (serverEnvelopeIsStale || localPreviewIsReadable) continue;
          }

          final previousIndex = _conversations.indexWhere(
            (chat) => chat.peerUid.toLowerCase() == peer.toLowerCase(),
          );
          final incomingTime = previews[previewIndex].lastTime;
          // Keep an already-decrypted preview visible for the same activity
          // while refreshing the snapshot; never flash the placeholder again.
          if (previousIndex >= 0 &&
              _conversations[previousIndex]
                  .lastTime
                  .isAtSameMomentAs(incomingTime) &&
              _conversations[previousIndex].lastMessage.isNotEmpty &&
              _conversations[previousIndex].lastMessage !=
                  '🔒 Encrypted message') {
            previews[previewIndex] = previews[previewIndex].copyWith(
              lastMessage: _conversations[previousIndex].lastMessage,
            );
          }

          final decrypted = await encryption.decrypt(
            Message(
              id: raw['id']?.toString() ?? '',
              chatId: peer,
              text: raw['text']?.toString() ?? '🔒 Encrypted message',
              isFromMe: raw['from']?.toString().toLowerCase() ==
                  account.toLowerCase(),
              isEncrypted: true,
              ciphertext: raw['ciphertext']?.toString(),
              iv: raw['iv']?.toString(),
              senderPublicKey: raw['senderPublicKey']?.toString(),
            ),
            account,
            raw['from']?.toString().toLowerCase() == account.toLowerCase()
                ? _peerKeys[peer.toLowerCase()]
                : (raw['senderPublicKey']?.toString().isNotEmpty == true
                    ? raw['senderPublicKey']?.toString()
                    : _peerKeys[peer.toLowerCase()]),
          );
          if (_myUsername != account) return;
          if (!decrypted.needsMessageKey) {
            previews[previewIndex] = previews[previewIndex].copyWith(
              lastMessage: decrypted.text,
            );
          }
        } catch (error) {
          debugPrint('[NovynSocket] Could not decrypt chat preview: $error');
        }
      }

      if (_myUsername != account) return;

      // Preserve any live status changes received while encrypted previews
      // were being decrypted. Without this merge, the older friend_list payload
      // could overwrite a newer user_status event on the Chats home screen.
      _mergeLivePresenceEventsIntoFriendList(
        peers: peers,
        previews: previews,
        newerThanRevision: presenceRevisionAtStart,
      );

      // Publish one stable snapshot only after preview decryption has settled.
      // Local persistence remains asynchronous and does not block first render.
      _conversations = previews;
      _hasLoadedConversations = true;
      notifyListeners();

      unawaited(() async {
        await Future.wait([
          HybridDbService.saveUsers(peers),
          HybridDbService.saveChats(previews),
        ]);
      }());
    } catch (error, stackTrace) {
      debugPrint('[NovynSocket] Friend list refresh failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      // Keep the last good snapshot visible; a later server event can retry.
      notifyListeners();
    }
  }

  /// Persist a chat's hidden/deleted state on the authenticated account.
  /// Local UI state remains responsive; the caller can retry when offline.
  Future<bool> setChatHidden(String username, bool hidden) async {
    final connection = _socket;
    final peer = username.trim().toLowerCase();
    if (peer.isEmpty || peer == _myUsername?.toLowerCase() ||
        connection == null || !_isAuthenticated || !_isConnected) {
      return false;
    }

    final reply = Completer<Map<String, dynamic>>();
    connection.emitWithAck(
      'set_chat_hidden',
      {'username': peer, 'hidden': hidden},
      ack: (dynamic result) {
        if (reply.isCompleted) return;
        reply.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{});
      },
    );
    final result = await reply.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () => <String, dynamic>{},
    );
    if (result['ok'] != true) return false;

    final rawHidden = result['hiddenChats'];
    if (rawHidden is List) {
      _hiddenChatUsernames
        ..clear()
        ..addAll(rawHidden
            .map((value) => value.toString().trim().toLowerCase())
            .where((value) => value.isNotEmpty));
      notifyListeners();
    }
    return true;
  }

  // ── Open a chat ────────────────────────────────────────────────────────────
  /// Opens the conversation and completes when the authenticated server has
  /// returned its history (including a legitimate empty-history response).
  /// On timeout, returns the current local timeline for backward compatibility;
  /// callers can check [activeChatHistoryReceived] to identify that fallback.
  Future<List<Message>> openChat(
    String peerUsername,
    List<Message> cachedHistory, {
    bool isGroup = false,
  }) {
    final olderRequest = _olderHistoryCompleter;
    if (olderRequest != null && !olderRequest.isCompleted) {
      olderRequest.complete(false);
    }
    _olderHistoryCompleter = null;
    _olderHistoryTarget = null;
    final previousRequest = _chatHistoryCompleter;
    if (previousRequest != null && !previousRequest.isCompleted) {
      previousRequest.complete(const <Message>[]);
    }

    final runningBackfill = _historyBackfillCompleter;
    if (runningBackfill != null && !runningBackfill.isCompleted) {
      runningBackfill.complete({'saved': 0, 'hasMore': false, 'cancelled': true});
    }
    _historyBackfillCompleter = null;
    _historyBackfillTarget = null;
    _historyBackfillBefore = null;
    _historyBackfillRunningTarget = null;

    final historyRequest = Completer<List<Message>>();
    _chatHistoryCompleter = historyRequest;
    _chatHistoryTarget = peerUsername.trim().toLowerCase();
    _historyReceivedFor = null;
    _lastHistoryNextBefore = null;

    if (_typingTargetKey != null) _stopActiveTyping();
    _currentChatWith = peerUsername;
    _currentChatIsGroup = isGroup;
    // Restore the last server-confirmed local value synchronously so the
    // chat never paints its default theme while waiting for the socket reply.
    final cachedWallpaper = HybridDbService.getCachedChatWallpaperSync(
      peerUsername,
      isGroup: isGroup,
    );
    _chatWallpaper = cachedWallpaper ?? '';
    _chatWallpaperReady = cachedWallpaper != null;
    final expiredCached = cachedHistory
        .where((message) =>
            message.expiresAt != null &&
            !message.expiresAt!.isAfter(DateTime.now()))
        .map((message) => message.id)
        .where((id) => id.isNotEmpty)
        .toSet();
    _messages = cachedHistory
        .where((message) => !expiredCached.contains(message.id))
        .toList(growable: true);
    for (final id in expiredCached) {
      unawaited(HybridDbService.deleteMessage(id));
    }
    _peerIsTyping = false;
    _peerIsRecordingVoice =
        _voiceUsersInChats[peerUsername.toLowerCase()]?.isNotEmpty == true;
    _restorePendingMessagesForOpenChat();
    unawaited(_restorePersistedMessageStatuses(peerUsername));
    _setActiveChatCaptureProtected(false);
    notifyListeners();

    unawaited(decryptCurrentMessages());

    // Ask the server whether this chat partner has enabled Stealth Mode.
    // Their preference protects their messages from being exported by us.
    final connection = _socket;
    connection?.emit('set_active_chat',
        {'to': peerUsername, 'kind': isGroup ? 'group' : 'friend'});
    if (connection != null && !isGroup) {
      connection.emitWithAck('get_chat_protection', {'to': peerUsername},
          ack: (dynamic result) {
        if (_socket != connection ||
            _currentChatWith?.toLowerCase() != peerUsername.toLowerCase())
          return;
        final protected = result is Map &&
            result['ok'] == true &&
            result['protected'] == true;
        if (_setActiveChatCaptureProtected(protected)) notifyListeners();
      });
    }
    connection?.emit('get_history', {
      'to': peerUsername,
      'kind': isGroup ? 'group' : 'friend',
    });
    // Local-first encrypted messages are excluded from server history. Ask
    // for any still-pending messages after this chat becomes the active target.
    if (connection != null && !isGroup) {
      connection.emit('request_pending_local_messages');
    }
    connection?.emit('get_chat_wallpaper',
        {'to': peerUsername, 'toType': isGroup ? 'group' : 'friend'});

    return historyRequest.future
        .timeout(
      const Duration(seconds: 12),
      onTimeout: () => List<Message>.unmodifiable(_messages),
    )
        .whenComplete(() {
      if (identical(_chatHistoryCompleter, historyRequest)) {
        _chatHistoryCompleter = null;
        _chatHistoryTarget = null;
      }
    });
  }

  Future<void> _syncStealthModePreference() async {
    try {
      await updateStealthMode(_stealthModePreference);
    } catch (error) {
      _stealthPreferenceSynced = false;
      debugPrint(
          '[NovynSecurity] Could not sync saved Stealth Mode preference: $error');
    }
  }

  Future<void> updateStealthMode(bool enabled) async {
    // Use the shared account-settings acknowledgement path so Stealth Mode
    // and Smart Presence report connection loss and server rejection
    // consistently.
    final result = await updateAccountSettings({'stealthModeEnabled': enabled});
    if (result['ok'] != true) {
      throw StateError(
        result['message']?.toString() ??
            'Could not sync Stealth Mode with your account. Please reconnect and try again.',
      );
    }
    _stealthModePreference = enabled;
  }

  void closeChat({bool notify = true}) {
    if (_typingTargetKey != null) _stopActiveTyping();
    stopVoiceActivity();
    final olderHistory = _olderHistoryCompleter;
    if (olderHistory != null && !olderHistory.isCompleted) {
      olderHistory.complete(false);
    }
    _olderHistoryCompleter = null;
    _olderHistoryTarget = null;
    final pendingHistory = _chatHistoryCompleter;
    if (pendingHistory != null && !pendingHistory.isCompleted) {
      pendingHistory.complete(const <Message>[]);
    }
    _chatHistoryCompleter = null;
    _chatHistoryTarget = null;
    final backfill = _historyBackfillCompleter;
    if (backfill != null && !backfill.isCompleted) {
      backfill.complete({'saved': 0, 'hasMore': false, 'cancelled': true});
    }
    _historyBackfillCompleter = null;
    _historyBackfillTarget = null;
    _historyBackfillBefore = null;
    _historyBackfillRunningTarget = null;
    _lastHistoryNextBefore = null;
    _currentChatWith = null;
    _currentChatIsGroup = false;
    _setActiveChatCaptureProtected(false);
    _messages = [];
    _peerIsTyping = false;
    _peerIsRecordingVoice = false;

    // ChatDetailScreen calls closeChat while its own Provider subscription is
    // being disposed. Notifying listeners during that unmount pass causes an
    // unnecessary rebuild of the route that is already leaving.
    if (notify) notifyListeners();
  }

  Future<bool> loadOlderHistory(String peerUsername, String beforeMessageId,
      {bool isGroup = false}) async {
    if (beforeMessageId.isEmpty) return false;

    // Prefer a previously backfilled local page, including while offline.
    final boundary = _messages.where((message) => message.id == beforeMessageId);
    if (boundary.isNotEmpty) {
      final localOlder = await HybridDbService.getOlderMessages(
        peerUsername,
        boundary.first.createdAt,
        beforeId: beforeMessageId,
        limit: 30,
      );
      final now = DateTime.now();
      final validOlder = localOlder.where((message) =>
          message.expiresAt == null || message.expiresAt!.isAfter(now)).toList();
      final expiredIds = localOlder
          .where((message) =>
              message.expiresAt != null && !message.expiresAt!.isAfter(now))
          .map((message) => message.id)
          .where((id) => id.isNotEmpty);
      for (final id in expiredIds) {
        unawaited(HybridDbService.deleteMessage(id));
      }
      if (validOlder.isNotEmpty) {
        prependOlderMessages(validOlder);
        return true;
      }
    }

    if (!_isConnected || !_isAuthenticated) return false;
    _olderHistoryCompleter?.complete(false);
    final completer = Completer<bool>();
    _olderHistoryCompleter = completer;
    _olderHistoryTarget = peerUsername.trim().toLowerCase();
    _socket?.emit('get_history', {
      'to': peerUsername,
      'kind': isGroup ? 'group' : 'friend',
      'limit': 30,
      'before': beforeMessageId,
    });
    try {
      return await completer.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => false,
      );
    } finally {
      if (identical(_olderHistoryCompleter, completer)) {
        _olderHistoryCompleter = null;
        _olderHistoryTarget = null;
      }
    }
  }
  /// Download retained server history in small pages into Hive/Drift without
  /// expanding the active in-memory timeline. Existing local rows are upserted
  /// by message ID; no local or server history is cleared.
  Future<int> backfillChatHistory(
    String peerUsername, {
    bool isGroup = false,
    int maxPages = 1000,
  }) async {
    final target = peerUsername.trim().toLowerCase();
    final connection = _socket;
    if (target.isEmpty ||
        connection == null ||
        !_isConnected ||
        !_isAuthenticated ||
        _currentChatWith?.toLowerCase() != target ||
        _historyBackfillRunningTarget == target) {
      return 0;
    }

    final savedState = await HybridDbService.getHistoryBackfillState(
      peerUsername,
      isGroup: isGroup,
    );
    if (savedState['complete'] == true) return 0;
    var cursor = savedState['cursor']?.toString();
    if (cursor == null || cursor.isEmpty) cursor = _lastHistoryNextBefore;
    if (cursor == null || cursor.isEmpty) return 0;
    _historyBackfillRunningTarget = target;
    var savedCount = 0;
    var pages = 0;
    final visitedCursors = <String>{};

    try {
      while (pages < maxPages &&
          _isConnected &&
          _isAuthenticated &&
          _currentChatWith?.toLowerCase() == target &&
          cursor != null &&
          cursor.isNotEmpty &&
          visitedCursors.add(cursor)) {
        final completer = Completer<Map<String, dynamic>>();
        _historyBackfillCompleter = completer;
        _historyBackfillTarget = target;
        _historyBackfillBefore = cursor;
        connection.emit('get_history', {
          'to': peerUsername,
          'kind': isGroup ? 'group' : 'friend',
          'limit': 100,
          'before': cursor,
          'backgroundBackfill': true,
        });

        Map<String, dynamic> page;
        try {
          page = await completer.future.timeout(const Duration(seconds: 18));
        } catch (_) {
          break;
        } finally {
          if (identical(_historyBackfillCompleter, completer)) {
            _historyBackfillCompleter = null;
            _historyBackfillTarget = null;
            _historyBackfillBefore = null;
          }
        }

        if (page['cancelled'] == true) break;
        pages++;
        savedCount += (page['saved'] as int?) ?? 0;
        final next = page['nextBefore']?.toString();
        if (page['hasMore'] != true ||
            next == null ||
            next.isEmpty ||
            next == cursor) {
          await HybridDbService.saveHistoryBackfillState(
            peerUsername,
            const {'complete': true, 'cursor': ''},
            isGroup: isGroup,
          );
          break;
        }
        cursor = next;
        await HybridDbService.saveHistoryBackfillState(
          peerUsername,
          {'complete': false, 'cursor': cursor},
          isGroup: isGroup,
        );

        // Stay comfortably below the server's per-socket history rate limit.
        await Future<void>.delayed(const Duration(milliseconds: 750));
      }
    } finally {
      _historyBackfillCompleter = null;
      _historyBackfillTarget = null;
      _historyBackfillBefore = null;
      if (_historyBackfillRunningTarget == target) {
        _historyBackfillRunningTarget = null;
      }
    }
    return savedCount;
  }

  /// Merge server history with the locally cached timeline without dropping
  /// older cached messages that are outside the server's latest-page window.
  void mergeChatHistory(List<Message> incoming) {
    final merged = <String, Message>{};
    for (final message in _messages) {
      if (message.id.isNotEmpty) merged[message.id] = message;
    }
    for (final message in incoming) {
      if (message.id.isNotEmpty) merged[message.id] = message;
    }
    final timeline = merged.values.toList()
      ..sort(compareMessagesChronologically);
    _messages = _resolveReplyPreviews(timeline);
    notifyListeners();
  }

  /// Adds local cache rows that are still missing from the active timeline.
  /// Unlike [mergeChatHistory], an existing server row is never replaced by
  /// a potentially stale cached copy.
  void mergeCachedChatHistory(
    String chatId,
    List<Message> cachedHistory, {
    bool isGroup = false,
  }) {
    final target = chatId.trim().toLowerCase();
    if (target.isEmpty ||
        _currentChatWith?.trim().toLowerCase() != target ||
        _currentChatIsGroup != isGroup ||
        cachedHistory.isEmpty) {
      return;
    }

    final now = DateTime.now();
    final expiredIds = cachedHistory
        .where((message) =>
            message.expiresAt != null && !message.expiresAt!.isAfter(now))
        .map((message) => message.id)
        .where((id) => id.isNotEmpty)
        .toSet();
    for (final id in expiredIds) {
      unawaited(HybridDbService.deleteMessage(id));
    }

    final existingIds = _messages.map((message) => message.id).toSet();
    final missing = cachedHistory
        .where((message) =>
            message.id.isNotEmpty &&
            !expiredIds.contains(message.id) &&
            !existingIds.contains(message.id))
        .toList(growable: false);
    if (missing.isEmpty) return;

    mergeChatHistory(missing);
    unawaited(decryptCurrentMessages());
  }

  void prependOlderMessages(List<Message> older) {
    final merged = <String, Message>{};
    for (final message in [...older, ..._messages]) {
      if (message.id.isNotEmpty) merged[message.id] = message;
    }
    final timeline = merged.values.toList()
      ..sort(compareMessagesChronologically);
    _messages = _resolveReplyPreviews(timeline);
    notifyListeners();
  }

  // ── Send a message ─────────────────────────────────────────────────────────
  /// Encrypts a selected attachment for a direct chat before it reaches storage.
  /// Group media continues to use the existing group-media flow.
  Future<Map<String, dynamic>> prepareEncryptedAttachment(
    Uint8List bytes,
    String peerUsername,
  ) async {
    final account = _myUsername;
    if (account == null || account.isEmpty) {
      throw StateError('Sign in before sending attachments.');
    }
    if (bytes.isEmpty) throw StateError('The selected attachment is empty.');
    if (bytes.length + 16 > 15 * 1024 * 1024) {
      throw StateError('Direct-chat attachments must be smaller than 15 MB.');
    }
    await _waitForSocketAuthentication();
    _requireConnection();
    await _registerEncryptionIdentity();
    if (_registeredIdentityAccount != account.toLowerCase()) {
      throw StateError('Secure identity registration is pending.');
    }

    final connection = _socket;
    if (connection == null || !_isAuthenticated) {
      throw StateError('Novyn is reconnecting. Please try again.');
    }
    final keyReply = Completer<Map<String, dynamic>>();
    connection.emitWithAck('get_public_key', {'username': peerUsername},
        ack: (dynamic result) {
      if (!keyReply.isCompleted) {
        keyReply.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{});
      }
    });
    final keyResult = await keyReply.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => <String, dynamic>{},
    );
    final peerPublicKey = keyResult['publicKey']?.toString() ?? '';
    if (peerPublicKey.isEmpty) {
      throw StateError('The contact encryption key is not available yet.');
    }
    _peerKeys[peerUsername.toLowerCase()] = peerPublicKey;
    final encrypted = await encryption.encryptAttachmentBytes(
      bytes, account, peerPublicKey,
    );
    return {
      'bytes': encrypted['ciphertext'] as Uint8List,
      'metadata': {
        'encrypted': true,
        'encryptionVersion': 1,
        'iv': encrypted['iv'],
        'senderPublicKey': encrypted['senderPublicKey'],
        // The sender uses this public key to decrypt their own uploaded copy.
        'peerPublicKey': peerPublicKey,
      },
    };
  }

  Future<void> sendMessage(
    String text,
    String toPeerUsername, {
    String? replyToId,
    String? replyToText,
    String? replyToSender,
    Map<String, dynamic>? attachment,
    bool isGroup = false,
  }) async {
    final account = _myUsername;
    if (account == null) throw StateError('Sign in before sending messages.');
    final trimmedText = text.trim();
    if (trimmedText.isEmpty && attachment == null) {
      throw StateError('Write a message or attach a file first.');
    }
    final clientTempId = 'tmp_${DateTime.now().microsecondsSinceEpoch}';
    final rawText = trimmedText.isNotEmpty
        ? trimmedText
        : (attachment?['kind'] == 'image' ? '[Image]' : '[File]');
    final createdAt = DateTime.now();
    final tempMsg = Message(
      id: clientTempId,
      chatId: toPeerUsername,
      text: rawText,
      senderId: account,
      isFromMe: true,
      createdAt: createdAt,
      replyToId: replyToId,
      replyToText: replyToText,
      replyToSender: replyToSender,
      attachment: attachment,
      isEncrypted: false,
    );

    _messageStatuses[clientTempId] = 'sending';
    _messageStatusRevision++;
    _messages = [..._messages, tempMsg];
    notifyListeners();

    try {
      final accountId = _myAccountId ?? account.trim().toLowerCase();
      await (_outboxActivation ?? SyncService().activateAccount(accountId));
      if (_myUsername != account || _myAccountId != accountId) {
        throw StateError(
            'Your account changed before this message was queued.');
      }
      // Persist the retry record before mirroring the optimistic bubble. If the
      // process stops immediately after queueing, openChat rebuilds the bubble.
      await SyncService().addPendingMessage(PendingMessage(
        accountId: accountId,
        tempId: clientTempId,
        text: rawText,
        receiverId: toPeerUsername,
        chatId: toPeerUsername,
        createdAt: createdAt,
        replyToId: replyToId,
        replyToText: replyToText,
        replyToSender: replyToSender,
        isGroup: isGroup,
        attachment: attachment,
      ));
      await HybridDbService.saveMessage(tempMsg);

      // Offline sends are accepted into the durable outbox immediately.
      // Authenticated reconnect flushes text; encrypted media registers its
      // own identity and recipient key on demand before sending.
      if (_isConnected && _isAuthenticated) {
        await _flushPendingMessageOutbox();
      }
    } catch (error) {
      _messageStatuses[clientTempId] = 'failed';
      _messageStatusRevision++;
      notifyListeners();
      rethrow;
    }
  }

  /// Requeues a message that the server explicitly rejected. Reusing its
  /// clientTempId lets the server return the original message if it had already
  /// stored it before a response was lost.
  Future<void> retryPendingMessage(
    String tempId, {
    required bool isGroup,
  }) async {
    final account = _myUsername;
    if (account == null) throw StateError('Sign in before retrying messages.');
    Message? message;
    for (final candidate in _messages) {
      if (candidate.id == tempId) {
        message = candidate;
        break;
      }
    }
    if (message == null) throw StateError('This message is no longer available.');

    final accountId = _myAccountId ?? account.trim().toLowerCase();
    await (_outboxActivation ?? SyncService().activateAccount(accountId));
    if (_myUsername != account || _myAccountId != accountId) {
      throw StateError('Your account changed before retrying this message.');
    }

    PendingMessage? pending;
    for (final queued in SyncService().pendingMessages) {
      if (queued.tempId == tempId &&
          queued.accountId == accountId) {
        pending = queued.copyWith(isFailed: false, lastError: '');
        break;
      }
    }
    pending ??= PendingMessage(
      accountId: accountId,
      tempId: tempId,
      text: message.text,
      receiverId: message.chatId,
      chatId: message.chatId,
      createdAt: message.createdAt,
      replyToId: message.replyToId,
      replyToText: message.replyToText,
      replyToSender: message.replyToSender,
      isGroup: isGroup,
      attachment: message.attachment,
    );

    _messageStatuses[tempId] = 'sending';
    _messageStatusRevision++;
    notifyListeners();
    try {
      await SyncService().addPendingMessage(pending);
      if (_isConnected && _isAuthenticated) {
        await _flushPendingMessageOutbox();
      }
    } catch (error) {
      _messageStatuses[tempId] = 'failed';
      _messageStatusRevision++;
      notifyListeners();
      rethrow;
    }
  }

  Future<Map<String, dynamic>> joinRandomGame(String gameType) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Connect to Novyn before starting a random game.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('join_random_game', {
      'gameType': gameType,
    }, ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false, 'message': 'Could not join matchmaking.'});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Matchmaking request timed out.'},
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Could not join matchmaking.');
    }
    return result;
  }

  Future<Map<String, dynamic>> joinRajaMantriMatchmaking(int playerCount) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Connect to Novyn before searching for players.');
    }
    if (playerCount != 3 && playerCount != 4) {
      throw ArgumentError.value(playerCount, 'playerCount', 'Only 3 or 4 players are supported.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      'join_rajamantri_matchmaking',
      {'playerCount': playerCount},
      ack: (dynamic result) {
        if (completer.isCompleted) return;
        completer.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{'ok': false, 'message': 'Could not join Raja Mantri matchmaking.'});
      },
    );
    final result = await completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Player search request timed out. Please try again.',
      },
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Could not find players.');
    }
    return result;
  }

  Future<void> cancelRajaMantriMatchmaking() async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect before cancelling player search.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('cancel_rajamantri_matchmaking', {}, ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Could not cancel player search.'},
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Could not cancel player search.');
    }
  }

  String? rajaMantriSessionForInvite(String messageId) =>
      _rajaMantriInviteSessions[messageId];

  bool isRajaMantriInviteExpired(String messageId) =>
      _rajaMantriExpiredInvites.contains(messageId);

  Future<void> leaveRajaMantriInvite(String messageId) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect before leaving this room.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      'leave_rajamantri_invite',
      {'messageId': messageId},
      ack: (dynamic result) {
        if (completer.isCompleted) return;
        completer.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{'ok': false});
      },
    );
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Could not leave this room.'},
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'This room invitation is no longer active.');
    }
  }

  Future<Map<String, dynamic>> startRajaMantriFriendRoom({
    required int playerCount,
    required List<String> inviteMessageIds,
    required int botCount,
  }) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect to Novyn before starting this room.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      'start_rajamantri_friend_room',
      {
        'playerCount': playerCount,
        'inviteMessageIds': inviteMessageIds,
        'botCount': botCount,
      },
      ack: (dynamic result) {
        if (completer.isCompleted) return;
        completer.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{'ok': false, 'message': 'Could not start this room.'});
      },
    );
    final result = await completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Starting the room timed out. Please try again.',
      },
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Could not start this room.');
    }
    return result;
  }

  Map<String, dynamic>? rajaMantriGameFor(String sessionId) {
    final game = _rajaMantriGames[sessionId];
    return game == null ? null : Map<String, dynamic>.from(game);
  }

  Future<Map<String, dynamic>> _rajaMantriGameAction(
    String event,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect to Novyn before updating this match.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck(event, payload, ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false, 'message': 'Unexpected match response.'});
    });
    final result = await completer.future.timeout(
      timeout,
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'The match update timed out. Please retry.'},
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Could not update this match.');
    }
    final game = result['game'];
    if (game is Map && payload['sessionId'] != null) {
      final sessionId = payload['sessionId'].toString();
      _rajaMantriGames[sessionId] = Map<String, dynamic>.from(game);
      notifyListeners();
    }
    return result;
  }

  Future<void> leaveRajaMantriGame(String sessionId) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect before leaving this match.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('leave_rajamantri_game', {'sessionId': sessionId},
        ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Could not leave the match.'},
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Could not leave the match.');
    }
  }

  Future<Map<String, dynamic>> getRajaMantriGame(String sessionId) {
    return _rajaMantriGameAction('get_rajamantri_game', {'sessionId': sessionId});
  }

  Future<Map<String, dynamic>> pickRajaMantriChit(String sessionId) {
    return _rajaMantriGameAction('pick_rajamantri_chit', {'sessionId': sessionId});
  }

  Future<Map<String, dynamic>> guessRajaMantriChor(
    String sessionId,
    String suspectUsername,
  ) {
    return _rajaMantriGameAction('guess_rajamantri_chor', {
      'sessionId': sessionId,
      'suspectUsername': suspectUsername,
    });
  }

  Future<Map<String, dynamic>> advanceRajaMantriRound(String sessionId) {
    return _rajaMantriGameAction('advance_rajamantri_round', {'sessionId': sessionId});
  }

  Future<Map<String, dynamic>> moveRandomGame(
    String sessionId,
    Map<String, dynamic> moveData,
  ) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect to Novyn before sending your move.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('random_game_move', {
      'sessionId': sessionId,
      'moveData': moveData,
    }, ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false, 'message': 'Could not update the game.'});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Game move timed out. Please retry.'},
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Game move failed.');
    }
    final game = result['game'];
    if (game is Map) {
      _randomGames[sessionId] = Map<String, dynamic>.from(game);
      notifyListeners();
    }
    return result;
  }

  Future<Map<String, dynamic>> joinChessVoice({
    required String scope,
    String? sessionId,
    String? messageId,
    String? peerUsername,
  }) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect to Novyn before joining Chess voice.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('chess_voice_join', {
      'scope': scope,
      if (sessionId != null) 'sessionId': sessionId,
      if (messageId != null) 'messageId': messageId,
      if (peerUsername != null) 'peerUsername': peerUsername,
    }, ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{
              'ok': false,
              'message': 'The server did not confirm Chess voice access.',
            });
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Chess voice request timed out. Please retry.',
      },
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ??
          'Could not join Chess voice.');
    }
    return result;
  }

  Future<void> sendChessVoiceSignal(
    String roomId,
    Map<String, dynamic> signal,
  ) async {
    final normalizedRoomId = roomId.trim();
    if (normalizedRoomId.isEmpty) {
      throw StateError('The Chess voice room is no longer available.');
    }
    await _waitForSocketAuthentication();
    final connection = _socket;
    if (connection == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect to Novyn to continue Chess voice.');
    }

    final acknowledgement = Completer<Map<String, dynamic>>();
    connection.emitWithAck(
      'chess_voice_signal',
      {
        'roomId': normalizedRoomId,
        'signal': signal,
      },
      ack: (dynamic result) {
        if (acknowledgement.isCompleted) return;
        acknowledgement.complete(
          result is Map
              ? Map<String, dynamic>.from(result)
              : <String, dynamic>{
                  'ok': false,
                  'message': 'Chess voice connection was not confirmed.',
                },
        );
      },
    );

    final result = await acknowledgement.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Chess voice signaling timed out. Please retry.',
      },
    );
    if (result['ok'] != true) {
      throw StateError(
        result['message']?.toString() ??
            'Could not establish the Chess voice connection.',
      );
    }
  }

  void leaveChessVoice(String roomId) {
    if (roomId.isEmpty) return;
    _socket?.emit('chess_voice_leave', {'roomId': roomId});
  }

  /// Sends a short-lived Chess quick message or reaction without creating
  /// a conversation message, unread count, notification, or chat history item.
  Future<Map<String, dynamic>> sendChessQuickSignal({
    String? sessionId,
    String? messageId,
    String? peerUsername,
    required String kind,
    required String content,
  }) async {
    final randomSession = sessionId?.trim() ?? '';
    final matchMessageId = messageId?.trim() ?? '';
    final peer = peerUsername?.trim() ?? '';
    final text = content.trim();
    final isRandom = randomSession.isNotEmpty;
    final isFriend = matchMessageId.isNotEmpty;

    if (isRandom == isFriend || (isFriend && peer.isEmpty)) {
      throw StateError('This Chess match is no longer available.');
    }
    if (!const {'message', 'reaction'}.contains(kind) ||
        text.isEmpty ||
        text.length > (kind == 'reaction' ? 16 : 120)) {
      throw StateError('Choose a valid quick message or reaction.');
    }

    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect to Novyn before sending a Chess signal.');
    }

    final acknowledgement = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      'chess_quick_signal',
      <String, dynamic>{
        if (isRandom) 'sessionId': randomSession,
        if (isFriend) 'messageId': matchMessageId,
        if (isFriend) 'peerUsername': peer,
        'kind': kind,
        'content': text,
      },
      ack: (dynamic result) {
        if (acknowledgement.isCompleted) return;
        acknowledgement.complete(
          result is Map
              ? Map<String, dynamic>.from(result)
              : <String, dynamic>{
                  'ok': false,
                  'message': 'The server did not confirm this Chess signal.',
                },
        );
      },
    );

    final result = await acknowledgement.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => throw TimeoutException(
        'Chess signal delivery was not confirmed. Please retry.',
      ),
    );
    if (result['ok'] != true) {
      throw StateError(
        result['message']?.toString() ?? 'Could not send this Chess signal.',
      );
    }
    return result;
  }

  Future<void> cancelRandomGame() async {
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect before cancelling matchmaking.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('cancel_random_game', {}, ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(
        result is Map
            ? Map<String, dynamic>.from(result)
            : <String, dynamic>{'ok': false},
      );
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => throw StateError('Matchmaking cancellation timed out. Please try again.'),
    );
    if (result['ok'] != true || result['cancelled'] != true) {
      throw StateError(
        result['message']?.toString() ??
            'Matchmaking is no longer waiting. Please refresh the Games screen.',
      );
    }
  }

  Future<void> acceptGameInvite(String messageId) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect before joining this game.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('accept_game_invite', {'messageId': messageId},
        ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => throw StateError('Could not join the invite in time.'),
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'This game invite has expired.');
    }
  }

  Future<List<Map<String, dynamic>>> getPendingGameInvitations() async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect to load game invitations.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('get_pending_game_invites', const <String, dynamic>{},
        ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () => throw StateError('Game invitations could not be loaded.'),
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Game invitations could not be loaded.');
    }
    final raw = result['invitations'];
    if (raw is! List) return <Map<String, dynamic>>[];
    return raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
  }

  Future<void> rejectGameInvite(String messageId) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect before rejecting this invite.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('reject_game_invite', {'messageId': messageId},
        ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => throw StateError('Invitation rejection timed out.'),
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'This invite is no longer active.');
    }
  }

  Future<void> cancelGameInvite(String messageId) async {
    await _waitForSocketAuthentication();
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Reconnect before cancelling this invite.');
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('cancel_game_invite', {'messageId': messageId},
        ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{'ok': false});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => throw StateError('Invite cancellation timed out.'),
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'The invite is no longer active.');
    }
  }

  Future<String> sendGameChallenge(String gameType, String peerUsername,
      {bool isGroup = false}) async {
    // A socket transport can be connected while resume_session is still
    // being verified. Wait for the authenticated session before sending a
    // game challenge instead of failing immediately with a stale UI state.
    await _waitForSocketAuthentication();
    _requireConnection();
    final connection = _socket;
    if (connection == null) {
      throw StateError('Novyn disconnected. Reconnect and try the game again.');
    }
    final timestamp = DateTime.now().microsecondsSinceEpoch.toString();
    final response = Completer<Map<String, dynamic>>();

    connection.emitWithAck(
      'private_message',
      {
        'to': peerUsername,
        'toType': isGroup ? 'group' : 'friend',
        'text': '🎮 Started a game of ' + _gameTitle(gameType) + '!',
        'clientTempId': 'tmp_game_' + timestamp,
        'game': {
          'id': 'game_' + timestamp,
          'gameType': gameType,
        },
      },
      ack: (dynamic result) {
        if (response.isCompleted) return;
        response.complete(
          result is Map
              ? Map<String, dynamic>.from(result)
              : <String, dynamic>{
                  'ok': false,
                  'message': 'Could not send the game invitation.',
                },
        );
      },
    );

    final result = await response.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Game invitation timed out. Please retry.',
      },
    );
    if (result['ok'] != true) {
      throw StateError(
        result['message']?.toString() ?? 'Could not send the game invitation.',
      );
    }
    final messageId = result['id']?.toString() ?? '';
    if (messageId.isEmpty) {
      throw StateError('The game invitation was sent, but its game ID was missing.');
    }
    return messageId;
  }

  String _gameTitle(String type) {
    const titles = {
      'tictactoe': 'Tic-Tac-Toe',
      'rps': 'Rock • Paper • Scissors',
      'chess': 'Chess',
      'rajamantri': 'Raja Mantri Chor Sipahi',
    };
    return titles[type] ?? 'Game';
  }

  Future<Map<String, dynamic>> makeGameMove(
    String messageId,
    String peerUsername,
    Map<String, dynamic> moveData, {
    bool isGroup = false,
  }) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('game_move', {
      'messageId': messageId,
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
      'moveData': moveData,
    }, ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {'ok': false, 'message': 'Could not update the game.'});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () =>
          {'ok': false, 'message': 'Game move timed out. Please retry.'},
    );
    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Game move failed.');
    }
    return result;
  }

  Future<Map<String, dynamic>> sendRiddle({
    required String peerUsername,
    required String secret,
    required String question,
    required String answer,
    String? hint,
    int maxTries = 3,
    bool isGroup = false,
  }) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('riddle_message', {
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
      'secret': secret,
      'question': question,
      'answer': answer,
      'hint': hint,
      'maxTries': maxTries == 5 ? 5 : 3,
      'clientTempId': 'riddle_${DateTime.now().millisecondsSinceEpoch}',
    }, ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {'ok': false, 'message': 'Could not send riddle.'});
    });
    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => {'ok': false, 'message': 'Riddle send timed out.'},
    );
  }

  Future<Map<String, dynamic>> unlockRiddle({
    required String messageId,
    required String fromUsername,
    required String answer,
    bool isGroup = false,
  }) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('unlock_riddle', {
      'messageId': messageId,
      'from': fromUsername,
      'to': fromUsername,
      'toType': isGroup ? 'group' : 'friend',
      'answer': answer,
    }, ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {'ok': false, 'message': 'Could not unlock riddle.'});
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => {'ok': false, 'message': 'Unlock timed out.'},
    );
    if (result['riddle'] is Map) {
      final index = _messages.indexWhere((message) => message.id == messageId);
      if (index != -1) {
        final updated = List<Message>.from(_messages);
        updated[index] = updated[index].copyWith(
          riddle: Map<String, dynamic>.from(result['riddle']),
        );
        _messages = updated;
        await HybridDbService.saveMessage(updated[index]);
        notifyListeners();
      }
    }
    return result;
  }

  /// Prime the visible chat theme from the device cache before the first
  /// ChatDetailScreen frame. The server response later reconciles this value.
  void primeChatWallpaper(String peerUsername, {bool isGroup = false}) {
    final cachedWallpaper = HybridDbService.getCachedChatWallpaperSync(
      peerUsername,
      isGroup: isGroup,
    );
    _chatWallpaper = cachedWallpaper ?? '';
    _chatWallpaperReady = cachedWallpaper != null;
  }

  void setChatWallpaper(String wallpaper, String peerUsername,
      {bool isGroup = false}) {
    _requireConnection();
    _socket!.emit('set_chat_wallpaper', {
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
      'wallpaper': wallpaper,
    });
  }

  void pinMessage(String messageId, String peerUsername,
      {bool isGroup = false}) {
    _requireConnection();
    _socket!.emit('pin_message', {
      'messageId': messageId,
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
    });
  }

  void unpinMessage(String messageId, String peerUsername,
      {bool isGroup = false}) {
    _requireConnection();
    _socket!.emit('unpin_message', {
      'messageId': messageId,
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
    });
  }

  void createPoll(String question, List<String> options, String peerUsername,
      {bool isGroup = false}) {
    _requireConnection();
    _socket!.emit('create_poll', {
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
      'question': question,
      'options': options,
      'clientTempId': 'tmp_poll_${DateTime.now().millisecondsSinceEpoch}',
    });
  }

  void votePoll(String messageId, String optionId, String peerUsername,
      {bool isGroup = false}) {
    _requireConnection();
    _socket!.emit('poll_vote', {
      'messageId': messageId,
      'optionId': optionId,
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
    });
  }

  void forwardMessage(Message message, String targetUsername,
      {bool isGroup = false}) {
    _requireConnection();
    _socket!.emit('private_message', {
      'to': targetUsername,
      'toType': isGroup ? 'group' : 'friend',
      'text': message.text,
      'attachment': message.attachment,
      'clientTempId': 'tmp_forward_${DateTime.now().millisecondsSinceEpoch}',
    });
  }

  Future<void> decryptCurrentMessages() async {
    final account = _myUsername;
    final peer = _currentChatWith;
    if (account == null || peer == null) return;

    // Cached messages already decrypted on a previous open keep their
    // ciphertext envelope, but only placeholder messages need crypto work.
    final pending = _messages
        .where(encryption.needsDecryption)
        .toList(growable: false);
    var changed = false;
    if (pending.isNotEmpty) {
      // Decrypt in small batches instead of scheduling every cached encrypted
      // message at once. AES work shares the UI isolate on some devices; a
      // single large Future.wait can starve route transitions and scrolling.
      const batchSize = 8;
      final decrypted = <Message>[];
      for (var offset = 0; offset < pending.length; offset += batchSize) {
        if (_myUsername != account || _currentChatWith != peer) return;
        final end = offset + batchSize < pending.length
            ? offset + batchSize
            : pending.length;
        final batch = await Future.wait(
          pending.sublist(offset, end).map((message) {
            final peerKey = message.isFromMe
                ? _peerKeys[peer.toLowerCase()]
                : (message.senderPublicKey?.isNotEmpty == true
                    ? message.senderPublicKey
                    : _peerKeys[peer.toLowerCase()]);
            return _decryptMessageOnce(message, account, peerKey);
          }),
        );
        decrypted.addAll(batch);
        // Yield to the event loop between batches so Flutter can produce
        // pending animation/scroll frames before more crypto is scheduled.
        if (end < pending.length) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (_myUsername != account || _currentChatWith != peer) return;

      final byId = {for (final message in decrypted) message.id: message};
      final updated = _messages.map((message) {
        final clear = byId[message.id];
        if (clear == null ||
            clear.ciphertext != message.ciphertext ||
            clear.text == message.text) {
          return message;
        }
        changed = true;
        // Preserve any reactions/status-adjacent fields updated while crypto
        // was in flight; only replace the plaintext body.
        return message.copyWith(text: clear.text);
      }).toList();

      if (changed) {
        _messages = _resolveReplyPreviews(updated);
        await HybridDbService.saveMessages(_messages);
      }
    }

    if (_myUsername != account || _currentChatWith != peer) return;

    // Keep the conversation-list preview in sync even when the cached chat
    // messages were already decrypted before this open.
    if (_messages.isNotEmpty) {
      final latest = _messages.reduce(
        (a, b) => a.createdAt.isAfter(b.createdAt) ? a : b,
      );
      if (latest.text.isNotEmpty &&
          latest.text != '🔒 Encrypted message' &&
          !latest.needsMessageKey) {
        final previewIndex = _conversations.indexWhere(
          (chat) => chat.peerUid.toLowerCase() == peer.toLowerCase(),
        );
        if (previewIndex >= 0) {
          final existing = _conversations[previewIndex];
          final latestPreviewText =
              _chatListPreviewText(latest.text, latest.attachment);
          if (existing.lastMessage != latestPreviewText ||
              existing.lastTime != latest.createdAt) {
            final updated = List<ChatPreview>.from(_conversations);
            updated[previewIndex] = existing.copyWith(
              lastMessage: latestPreviewText,
              lastTime: latest.createdAt,
            );
            _conversations = updated;
            await HybridDbService.saveChat(updated[previewIndex]);
            changed = true;
          }
        }
      }
    }
    if (changed) notifyListeners();
  }

  Message _resolveReplyPreviewForMessage(Message message) {
    final replyId = message.replyToId;
    if (replyId == null || replyId.isEmpty) return message;
    for (final original in _messages) {
      if (original.id != replyId ||
          original.text.isEmpty ||
          original.text == '🔒 Encrypted message') {
        continue;
      }
      return message.copyWith(
        replyToText: original.text,
        replyToSender: message.replyToSender?.isNotEmpty == true
            ? message.replyToSender
            : (original.isFromMe ? 'You' : original.senderId),
      );
    }
    return message;
  }

  List<Message> _resolveReplyPreviews(List<Message> messages) {
    final originals = <String, Message>{
      for (final message in messages) message.id: message,
    };
    return messages.map((message) {
      final replyId = message.replyToId;
      if (replyId == null || replyId.isEmpty) return message;
      final original = originals[replyId];
      if (original == null ||
          original.text.isEmpty ||
          original.text == '🔒 Encrypted message') {
        return message;
      }
      return message.copyWith(
        replyToText: original.text,
        replyToSender: message.replyToSender?.isNotEmpty == true
            ? message.replyToSender
            : (original.isFromMe ? 'You' : original.senderId),
      );
    }).toList();
  }

  Future<int> importMessageKeys(String file, String password) async {
    final account = _myUsername;
    if (account == null) {
      throw StateError('Sign in before importing message keys.');
    }
    final count = await encryption.importKeys(file, password, account);
    if (_myUsername != account) {
      throw StateError('Your account changed. Reopen this chat.');
    }
    await decryptCurrentMessages();
    _socket?.emit('resume_session');
    if (_currentChatWith != null) {
      _socket?.emit('get_history', {'to': _currentChatWith, 'kind': 'friend'});
    }
    return count;
  }

  // ── Typing indicators ──────────────────────────────────────────────────────
  // Emit once on transition to typing, then emit a stop after the user pauses.
  // Per-keystroke events can hit the server's socket rate limit.
  void startTyping(String peerUsername, {bool isGroup = false}) {
    final key = '${isGroup ? 'group' : 'friend'}:${peerUsername.toLowerCase()}';
    if (_typingTargetKey != null && _typingTargetKey != key) {
      _stopActiveTyping();
    }
    if (_typingTargetKey != key) {
      _typingTargetKey = key;
      _typingTargetUsername = peerUsername;
      _typingTargetIsGroup = isGroup;
      _socket?.emit('typing', {
        'to': peerUsername,
        'isTyping': true,
        'toType': isGroup ? 'group' : 'friend',
      });
    }
    _typingStopTimer?.cancel();
    _typingStopTimer = Timer(const Duration(milliseconds: 2200), () {
      stopTyping(peerUsername, isGroup: isGroup);
    });
  }

  void stopTyping(String peerUsername, {bool isGroup = false}) {
    final key = '${isGroup ? 'group' : 'friend'}:${peerUsername.toLowerCase()}';
    if (_typingTargetKey != key) return;
    _stopActiveTyping();
  }

  void _stopActiveTyping() {
    final username = _typingTargetUsername;
    if (username == null) return;
    _typingStopTimer?.cancel();
    _socket?.emit('typing', {
      'to': username,
      'isTyping': false,
      'toType': _typingTargetIsGroup ? 'group' : 'friend',
    });
    _typingTargetKey = null;
    _typingTargetUsername = null;
    _typingTargetIsGroup = false;
  }

  void startVoiceActivity(String peerUsername, {bool isGroup = false}) {
    final username = peerUsername.trim();
    if (username.isEmpty) return;
    final key = '${isGroup ? 'group' : 'friend'}:${username.toLowerCase()}';
    if (_voiceActivityTargetKey == key) return;
    stopVoiceActivity();
    _voiceActivityTargetKey = key;
    _voiceActivityTargetUsername = username;
    _voiceActivityTargetIsGroup = isGroup;
    _emitVoiceActivity(true);
  }

  void stopVoiceActivity() {
    final username = _voiceActivityTargetUsername;
    if (username == null) return;
    _emitVoiceActivity(false);
    _voiceActivityTargetKey = null;
    _voiceActivityTargetUsername = null;
    _voiceActivityTargetIsGroup = false;
  }

  void _emitVoiceActivity(bool isSpeaking) {
    final username = _voiceActivityTargetUsername;
    final connection = _socket;
    if (username == null ||
        connection == null ||
        !_isConnected ||
        !_isAuthenticated) {
      return;
    }
    connection.emit('voice_activity', {
      'to': username,
      'isSpeaking': isSpeaking,
      'toType': _voiceActivityTargetIsGroup ? 'group' : 'friend',
    });
  }

  // ── Edit / Unsend ─────────────────────────────────────────────────────────
  void editMessage(String messageId, String newText, String peerUsername) {
    _socket?.emit('edit_message', {
      'messageId': messageId,
      'text': newText,
      'to': peerUsername,
    });
    // Optimistic update
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx != -1) {
      final updated = List<Message>.from(_messages);
      updated[idx] = updated[idx].copyWith(text: newText, edited: true);
      _messages = updated;
      notifyListeners();
    }
  }

  void unsendMessage(String messageId, String peerUsername) {
    _socket?.emit('unsend_message', {
      'messageId': messageId,
      'to': peerUsername,
    });
    _messages = _messages.where((m) => m.id != messageId).toList();
    notifyListeners();
  }

  // ── Reactions ─────────────────────────────────────────────────────────────
  void addReaction(String messageId, String emoji, String peerUsername,
      {bool isGroup = false}) {
    _socket?.emit('add_reaction', {
      'messageId': messageId,
      'emoji': emoji,
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
    });
  }

  void removeReaction(String messageId, String peerUsername,
      {bool isGroup = false}) {
    _socket?.emit('remove_reaction', {
      'messageId': messageId,
      'to': peerUsername,
      'toType': isGroup ? 'group' : 'friend',
    });
  }

  // ── Friend management ─────────────────────────────────────────────────────
  Future<void> sendFriendRequest(String username, {String note = ''}) async {
    _requireConnection();
    final result = Completer<void>();
    final target = <String, dynamic>{'to': username, if (note.trim().isNotEmpty) 'note': note.trim()};
    _socket!.emitWithAck('add_friend', target, ack: (dynamic data) {
      if (result.isCompleted) return;
      if (data is Map && data['ok'] == true) {
        contacts.applyEvent(
            'friend_request_sent', {'to': data['username'] ?? username});
        result.complete();
      } else {
        result.completeError(StateError(data is Map
            ? data['message']?.toString() ?? 'Friend request failed.'
            : 'Friend request failed.'));
      }
    });
    await result.future.timeout(const Duration(seconds: 15));
  }

  Future<void> cancelFriendRequest(String username) async {
    _requireConnection();
    final completer = Completer<void>();
    _socket!.emitWithAck('cancel_friend_request', username,
        ack: (dynamic data) {
      if (data is Map && data['ok'] == true) {
        contacts.applyEvent('friend_request_cancelled', {'to': username});
        if (!completer.isCompleted) completer.complete();
      } else if (!completer.isCompleted) {
        completer.completeError(StateError(
          data is Map
              ? data['message']?.toString() ?? 'Could not cancel request.'
              : 'Could not cancel request.',
        ));
      }
    });
    await completer.future.timeout(const Duration(seconds: 12));
  }

  Future<void> acceptFriendRequest(String fromUsername) async {
    _requireConnection();
    final completer = Completer<void>();
    _socket!.emitWithAck('accept_friend', fromUsername, ack: (dynamic data) {
      if (completer.isCompleted) return;
      if (data is Map && data['ok'] == true) {
        completer.complete();
      } else {
        completer.completeError(StateError(
          data is Map
              ? data['message']?.toString() ?? 'Could not accept request.'
              : 'Could not accept request.',
        ));
      }
    });
    await completer.future.timeout(const Duration(seconds: 12));
  }

  /// Re-publish durable local previews after a backup restore.
  /// Server-backed rows remain authoritative when they already have newer
  /// activity; restored-only rows are added immediately to the active list.
  Future<void> refreshLocalChatPreviews() async {
    final account = _myUsername?.trim();
    if (account == null || account.isEmpty) return;

    try {
      // Read Hive first because the indexed Drift store can still contain
      // pre-restore rows until the synchronization below completes.
      final cachedRows = await LocalDbService.getChats();
      if (_myUsername?.trim().toLowerCase() != account.toLowerCase()) return;

      final cachedPeerIds = cachedRows
          .map((chat) => chat['peerUid']?.toString().trim() ?? '')
          .where((peer) => peer.isNotEmpty)
          .toList(growable: false);
      final cachedUsers = await HybridDbService.getUsers(cachedPeerIds);
      if (_myUsername?.trim().toLowerCase() != account.toLowerCase()) return;

      final updated = List<ChatPreview>.from(_conversations);
      for (final cached in cachedRows) {
        final peerUid = cached['peerUid']?.toString().trim() ?? '';
        final peerKey = peerUid.toLowerCase();
        if (peerKey.isEmpty || peerKey == account.toLowerCase()) continue;

        final isGroup = cached['isGroup'] == true;
        if (!isGroup && _hiddenChatUsernames.contains(peerKey)) continue;

        final lastTime = DateTime.tryParse(
              cached['lastTime']?.toString() ?? '',
            ) ??
            DateTime(2000);
        final lastMessage = cached['lastMessage']?.toString() ?? '';
        final lastMessageId = cached['lastMessageId']?.toString() ?? '';
        if (lastTime.year <= 2000 &&
            lastMessage.isEmpty &&
            lastMessageId.isEmpty) {
          continue;
        }

        final lastMessageFrom =
            cached['lastMessageFrom']?.toString() ?? '';
        final existingIndex = updated.indexWhere(
          (chat) => chat.peerUid.toLowerCase() == peerKey,
        );
        if (existingIndex >= 0) {
          final existing = updated[existingIndex];
          final cachedHasPreview =
              lastMessage.isNotEmpty || lastMessageId.isNotEmpty;
          final sameActivityTime = lastTime.isAtSameMomentAs(existing.lastTime);
          final cachedPreviewDiffers =
              lastMessage != existing.lastMessage ||
              lastMessageId != existing.lastMessageId;
          // Backup restoration may repair preview text/ID while retaining the
          // same timestamp. Do not require a strictly newer timestamp here.
          final cachedIsNewer = cachedHasPreview &&
              (lastTime.isAfter(existing.lastTime) ||
                  (sameActivityTime && cachedPreviewDiffers));
          if (cachedIsNewer) {
            updated[existingIndex] = existing.copyWith(
              lastMessage: lastMessage,
              lastTime: lastTime,
              lastMessageId: lastMessageId,
              lastMessageFrom: lastMessageFrom,
              lastMessageDeliveredAt: DateTime.tryParse(
                cached['lastMessageDeliveredAt']?.toString() ?? '',
              ),
              lastMessageSeenAt: DateTime.tryParse(
                cached['lastMessageSeenAt']?.toString() ?? '',
              ),
              clearLastMessageReceipts:
                  lastMessageId != existing.lastMessageId,
            );
          }
          continue;
        }

        final peer = cachedUsers[peerUid] ??
            UserModel(
              uid: peerUid,
              name: peerUid,
              username: peerUid,
              email: '',
              bio: '',
              createdAt: lastTime,
            );
        updated.add(ChatPreview(
          chatId: cached['chatId']?.toString() ?? peerKey,
          peerUid: peerUid,
          peer: peer,
          lastMessage: lastMessage,
          lastMessageId: lastMessageId,
          lastMessageFrom: lastMessageFrom,
          lastMessageDeliveredAt: DateTime.tryParse(
            cached['lastMessageDeliveredAt']?.toString() ?? '',
          ),
          lastMessageSeenAt: DateTime.tryParse(
            cached['lastMessageSeenAt']?.toString() ?? '',
          ),
          lastTime: lastTime,
          unreadCount: (cached['unreadCount'] as num?)?.toInt() ?? 0,
          isPinned: cached['isPinned'] == true,
          isArchived: cached['isArchived'] == true,
          isGroup: isGroup,
        ));
      }

      updated.sort((a, b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
        return b.lastTime.compareTo(a.lastTime);
      });
      _conversations = updated;
      notifyListeners();
      // Keep the indexed Drift store aligned so subsequent list reads and
      // future server snapshots retain the restored conversations.
      await HybridDbService.saveChats(updated);
    } catch (error, stackTrace) {
      debugPrint('[NovynSocket] Restored chat-list refresh failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _refreshChatListSnapshot() async {
    final connection = _socket;
    if (connection == null || !_isConnected || !_isAuthenticated) return;
    final completer = Completer<void>();
    connection.emitWithAck('refresh_chat_list', <String, dynamic>{},
        ack: (dynamic data) {
      if (completer.isCompleted) return;
      if (data is Map && data['ok'] == true && data['friends'] is List) {
        _handleFriendList(<String, dynamic>{
          'friends': data['friends'],
          'hiddenChats': data['hiddenChats'] is List
              ? data['hiddenChats']
              : <dynamic>[],
        });
        completer.complete();
      } else {
        completer.completeError(StateError(data is Map
            ? data['message']?.toString() ?? 'Could not refresh chats.'
            : 'Could not refresh chats.'));
      }
    });
    try {
      await completer.future.timeout(const Duration(seconds: 10));
    } catch (error) {
      debugPrint('[NovynSocket] Accepted-message chat refresh failed: $error');
    }
  }

  Future<void> _runMessageRequestAction(String event, String username) async {
    _requireConnection();
    final completer = Completer<void>();
    _socket!.emitWithAck(event, {'username': username}, ack: (dynamic data) {
      if (completer.isCompleted) return;
      if (data is Map && data['ok'] == true) {
        completer.complete();
      } else {
        completer.completeError(StateError(data is Map
            ? data['message']?.toString() ?? 'Could not update message request.'
            : 'Could not update message request.'));
      }
    });
    await completer.future.timeout(const Duration(seconds: 12));
    if (event == 'accept_message_request') {
      // The recipient should see the newly accepted non-friend chat immediately.
      await _refreshChatListSnapshot();
    }
  }

  Future<void> acceptMessageRequest(String username) =>
      _runMessageRequestAction('accept_message_request', username);

  Future<void> deleteMessageRequest(String username) =>
      _runMessageRequestAction('delete_message_request', username);

  Future<void> blockMessageRequest(String username) =>
      _runMessageRequestAction('block_message_request', username);

  Future<void> rejectFriendRequest(String fromUsername) async {
    _requireConnection();
    final completer = Completer<void>();
    _socket!.emitWithAck('reject_friend', fromUsername, ack: (dynamic data) {
      if (completer.isCompleted) return;
      if (data is Map && data['ok'] == true) {
        completer.complete();
      } else {
        completer.completeError(StateError(
          data is Map
              ? data['message']?.toString() ?? 'Could not decline request.'
              : 'Could not decline request.',
        ));
      }
    });
    await completer.future.timeout(const Duration(seconds: 12));
  }

  void removeFriend(String username) {
    _requireConnection();
    _socket!.emit('remove_friend', username);
  }

  Future<Map<String, dynamic>> setMute(
    String username, {
    required bool muted,
    bool isGroup = false,
  }) async {
    await _requireAuthenticatedConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('set_mute', {
      'username': username,
      'muted': muted,
      'kind': isGroup ? 'group' : 'friend',
      if (isGroup) 'groupId': username,
    }, ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{
              'ok': false,
              'message': 'The server did not confirm the mute update.',
            });
    });
    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Updating muted chats timed out. Try again.',
      },
    );
  }

  void clearChat(String username) {
    _requireConnection();
    _socket!.emit('clear_chat', {'to': username, 'kind': 'friend'});
    _messages = [];
    notifyListeners();
  }

  Future<Map<String, dynamic>> markConversationAsRead(
    String username, {
    bool isGroup = false,
  }) async {
    await _requireAuthenticatedConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('mark_chat_read', {
      'to': username,
      'kind': isGroup ? 'group' : 'friend',
    }, ack: (dynamic result) {
      if (completer.isCompleted) return;
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{
              'ok': false,
              'message': 'The server did not confirm the read update.',
            });
    });
    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Marking this chat as read timed out.',
      },
    );
  }

  void clearChatUnreadCount(String peerUsername) {
    final idx = _conversations.indexWhere(
      (c) => c.peerUid.toLowerCase() == peerUsername.toLowerCase(),
    );
    if (idx != -1 && _conversations[idx].unreadCount > 0) {
      final list = List<ChatPreview>.from(_conversations);
      list[idx] = list[idx].copyWith(unreadCount: 0);
      _conversations = list;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> markAllConversationsAsRead() async {
    await _requireAuthenticatedConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('mark_all_read', <String, dynamic>{},
        ack: (dynamic result) {
      if (completer.isCompleted) return;
      if (result is Map && result['ok'] == true) {
        _conversations = _conversations.map((c) => c.copyWith(unreadCount: 0)).toList();
        notifyListeners();
      }
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{
              'ok': false,
              'message': 'The server did not confirm the read update.',
            });
    });
    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Marking chats as read timed out. Try again.',
      },
    );
  }

  void requestDiscover() {
    if (_isConnected && _isAuthenticated && _socket != null) {
      _socket!.emit('discover_online');
    }
  }

  Future<Map<String, dynamic>> joinDiscoverRoom(String room) async {
    _requireConnection();
    final socket = _socket!;
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      'discover_global_join',
      {'room': room},
      ack: (dynamic data) {
        if (completer.isCompleted) return;
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : <String, dynamic>{'ok': false, 'message': 'The room did not respond.'});
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Joining the room timed out.'},
    );
  }

  void leaveDiscoverRoom(String room) {
    if (_socket == null || !_isConnected || !_isAuthenticated) return;
    _socket!.emit('discover_global_leave', {'room': room});
  }

  Future<Map<String, dynamic>> sendDiscoverRoomMessage(
    String room,
    String text,
  ) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck(
      'discover_global_send',
      {'room': room, 'text': text},
      ack: (dynamic data) {
        if (completer.isCompleted) return;
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : <String, dynamic>{'ok': false, 'message': 'Your message was not confirmed.'});
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Sending the message timed out.'},
    );
  }

  Future<Map<String, dynamic>> editDiscoverRoomMessage(
    String room,
    String id,
    String text,
  ) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck(
      'discover_global_edit',
      {'room': room, 'id': id, 'text': text},
      ack: (dynamic data) {
        if (completer.isCompleted) return;
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : <String, dynamic>{'ok': false, 'message': 'The edit was not confirmed.'});
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Editing the message timed out.'},
    );
  }

  Future<Map<String, dynamic>> deleteDiscoverRoomMessage(
    String room,
    String id,
  ) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck(
      'discover_global_delete',
      {'room': room, 'id': id},
      ack: (dynamic data) {
        if (completer.isCompleted) return;
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : <String, dynamic>{'ok': false, 'message': 'The deletion was not confirmed.'});
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => <String, dynamic>{'ok': false, 'message': 'Deleting the message timed out.'},
    );
  }

  void _requireConnection() {
    if (!_isConnected || _socket == null) {
      throw StateError(
          'Connect to Novyn before sending messages or changing contacts.');
    }
    if (!_isAuthenticated) {
      throw StateError(
          'Novyn is verifying your session. Please wait and try again.');
    }
  }

  // ── Call signaling ────────────────────────────────────────────────────────
  String sendCallInvite(String toUsername, {bool isVideo = false}) {
    final callId = DateTime.now().microsecondsSinceEpoch.toString();
    _socket?.emit('call_start', {
      'to': toUsername,
      'isVideo': isVideo,
      'callId': callId,
    });
    return callId;
  }

  Future<Map<String, dynamic>> acceptCall(
    String fromUsername,
    String callId,
  ) async {
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      return {'ok': false, 'message': 'You are offline. Reconnect to answer this call.'};
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      'call_accept',
      {'to': fromUsername, 'callId': callId},
      ack: (dynamic data) {
        if (completer.isCompleted) return;
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : {'ok': false, 'message': 'The server did not confirm the call.'});
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () => {
        'ok': false,
        'message': 'The call could not be confirmed. Check your connection and try again.',
      },
    );
  }

  Future<String?> checkCallStatus(String peerUsername, String callId) async {
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) return null;
    final response = Completer<String?>();
    socket.emitWithAck(
      'call_check',
      {'to': peerUsername, 'callId': callId},
      ack: (dynamic data) {
        if (response.isCompleted) return;
        if (data is Map && data['callId']?.toString() == callId) {
          response.complete(data['status']?.toString());
        } else {
          response.complete(null);
        }
      },
    );
    return response.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () => null,
    );
  }

  void rejectCall(String fromUsername, String callId) {
    endCall(fromUsername, callId: callId, reason: 'Call declined');
  }

  void resumeCall(String callId) {
    final id = callId.trim();
    if (id.isEmpty || _socket == null || !_isConnected || !_isAuthenticated) return;
    _socket!.emit('call_reconnect', {'callId': id});
  }

  void endCall(String peerUsername, {required String callId, String? reason}) {
    _socket?.emit('call_end', {
      'to': peerUsername,
      'callId': callId,
      if (reason != null) 'reason': reason,
    });
  }

  // ── WebRTC signaling ──────────────────────────────────────────────────────
  void sendWebRTCSignal(String toUsername, String callId, dynamic signal) {
    _socket?.emit('webrtc_signal', {
      'to': toUsername,
      'callId': callId,
      'signal': signal,
    });
  }

  void updateCallScreenShare(
    String toUsername,
    String callId,
    String? streamId, {
    bool replacesVideoTrack = false,
  }) {
    _socket?.emit('call_screen_share_state', {
      'to': toUsername,
      'callId': callId,
      'streamId': streamId,
      'replacesVideoTrack': replacesVideoTrack,
    });
    // The web client shares through the ordinary WebRTC signal channel and
    // listens for this boolean state packet rather than call_screen_share_state.
    _socket?.emit('webrtc_signal', {
      'to': toUsername,
      'callId': callId,
      'signal': {
        'type': 'screen_share_state',
        'isSharing': streamId != null && streamId.isNotEmpty,
        'streamId': streamId,
        'replacesVideoTrack': replacesVideoTrack,
      },
    });
  }

  void requestCallMediaUpgrade(String toUsername, String callId) {
    _socket?.emit(
        'call_media_upgrade_request', {'to': toUsername, 'callId': callId});
  }

  void respondCallMediaUpgrade(String toUsername, String callId,
      {required bool accepted}) {
    _socket?.emit('call_media_upgrade_response', {
      'to': toUsername,
      'callId': callId,
      'accepted': accepted,
    });
  }

  Future<Map<String, dynamic>> promoteCallToGroup({
    required String callId,
    required bool isVideo,
    List<String> invitees = const <String>[],
  }) async {
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      return {'ok': false, 'message': 'Connect to Novyn before adding participants.'};
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('group_call_promote', {
      'callId': callId,
      'isVideo': isVideo,
      'invitees': invitees
          .map((value) => value.trim().replaceFirst(RegExp(r'^@+'), ''))
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList(),
    }, ack: (dynamic data) {
      if (!completer.isCompleted) {
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : {'ok': false, 'message': 'Unexpected group-call response.'});
      }
    });
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => {'ok': false, 'message': 'Could not prepare the group call. Try again.'},
    );
  }

  Future<Map<String, dynamic>> inviteToGroupCall({
    required String groupCallId,
    required String username,
  }) async {
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      return {'ok': false, 'message': 'Connect to Novyn before inviting someone.'};
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('group_call_invite', {
      'groupCallId': groupCallId,
      'to': username,
    }, ack: (dynamic data) {
      if (!completer.isCompleted) {
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : {'ok': false, 'message': 'Unexpected invitation response.'});
      }
    });
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => {'ok': false, 'message': 'Invitation timed out. Try again.'},
    );
  }

  Future<Map<String, dynamic>> acceptGroupCall(String groupCallId) async {
    final socket = _socket;
    if (socket == null || !_isConnected || !_isAuthenticated) {
      return {'ok': false, 'message': 'Connect to Novyn before joining the call.'};
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck('group_call_accept', {'groupCallId': groupCallId},
        ack: (dynamic data) {
      if (!completer.isCompleted) {
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : {'ok': false, 'message': 'Unexpected join response.'});
      }
    });
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => {'ok': false, 'message': 'Could not join the group call. Try again.'},
    );
  }

  Future<void> declineGroupCall(String groupCallId) async {
    _socket?.emit('group_call_decline', {'groupCallId': groupCallId});
  }

  void resumeGroupCall(String groupCallId) {
    final id = groupCallId.trim();
    if (id.isEmpty || _socket == null || !_isConnected || !_isAuthenticated) return;
    _socket!.emit('group_call_reconnect', {'groupCallId': id});
  }

  Future<void> leaveGroupCall(String groupCallId) async {
    _socket?.emit('group_call_leave', {'groupCallId': groupCallId});
    _pendingGroupCallSignals.removeWhere(
      (packet) => packet['groupCallId']?.toString() == groupCallId,
    );
  }

  void sendGroupWebRTCSignal(
      String toUsername, String groupCallId, dynamic signal) {
    _socket?.emit('group_call_signal', {
      'groupCallId': groupCallId,
      'to': toUsername,
      'signal': signal,
    });
  }

  List<Map<String, dynamic>> takePendingGroupCallSignals(String groupCallId) {
    final matched = _pendingGroupCallSignals
        .where((packet) => packet['groupCallId']?.toString() == groupCallId)
        .toList(growable: false);
    _pendingGroupCallSignals.removeWhere(
      (packet) => packet['groupCallId']?.toString() == groupCallId,
    );
    return matched;
  }

  void updateGroupCallMediaState(
    String groupCallId, {
    required bool audioEnabled,
    required bool videoEnabled,
  }) {
    _socket?.emit('group_call_media_state', {
      'groupCallId': groupCallId,
      'audioEnabled': audioEnabled,
      'videoEnabled': videoEnabled,
    });
  }

  void updateGroupCallScreenShare(
    String groupCallId,
    String? streamId, {
    bool replacesVideoTrack = false,
  }) {
    _socket?.emit('group_call_screen_share_state', {
      'groupCallId': groupCallId,
      'streamId': streamId,
      'replacesVideoTrack': replacesVideoTrack,
    });
  }

  // ── Callback registrations ────────────────────────────────────────────────
  VoidCallback? onProfileUpdated;
  bool Function([String? sender])? notificationsMuted;
  Future<void> Function([String? sender])? notificationsVibrate;
  String Function()? notificationTone;
  double Function()? messageSoundVolume;
  void Function(Map<String, dynamic>)? onProfileData;

  void playIncomingNotificationFeedback([String? sender]) {
    if (!(notificationsMuted?.call(sender) ?? false)) {
      unawaited(_playIncomingMessageSound());
    }
    final vibrate = notificationsVibrate;
    if (vibrate != null) unawaited(vibrate(sender));
  }

  Future<void> _playIncomingMessageSound() async {
    final tone = notificationTone?.call() ?? 'Drift';
    final asset = SettingsService.messageToneAsset(tone);
    final volume =
        (messageSoundVolume?.call() ?? 0.8).clamp(0.0, 1.0).toDouble();
    try {
      await _audioPlayer.setAudioContext(AudioContext(
        android: AudioContextAndroid(
          audioFocus: AndroidAudioFocus.none,
          usageType: AndroidUsageType.notification,
          contentType: AndroidContentType.sonification,
        ),
      ));
      await _audioPlayer.setVolume(volume);
      if (volume > 0) await _audioPlayer.play(AssetSource(asset));
    } catch (_) {
      // A missing sound asset must not interrupt message delivery.
    }
  }

  bool _changingPassword = false;

  Future<Map<String, dynamic>> requestEmailChangeCode(String email) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('request_email_change_code', {'email': email.trim()},
        ack: (dynamic data) {
      if (!completer.isCompleted) {
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : {'ok': false, 'message': 'Unexpected server response.'});
      }
    });
    return completer.future.timeout(const Duration(seconds: 20),
        onTimeout: () =>
            {'ok': false, 'message': 'Email request timed out. Try again.'});
  }

  Future<Map<String, dynamic>> verifyEmailChangeCode({
    required String email,
    required String code,
  }) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('verify_email_change_code', {
      'email': email.trim(),
      'code': code.trim(),
    }, ack: (dynamic data) {
      if (!completer.isCompleted) {
        completer.complete(data is Map
            ? Map<String, dynamic>.from(data)
            : {'ok': false, 'message': 'Unexpected server response.'});
      }
    });
    return completer.future.timeout(const Duration(seconds: 20),
        onTimeout: () =>
            {'ok': false, 'message': 'Verification timed out. Try again.'});
  }

  Future<void> changeUsername({
    required String newUsername,
    String currentPassword = '',
  }) async {
    _requireConnection();
    final connection = _socket!;
    final completer = Completer<void>();
    void succeeded(dynamic data) {
      if (!completer.isCompleted) completer.complete();
    }

    void failed(dynamic data) {
      if (!completer.isCompleted) {
        final message = data is Map ? data['message']?.toString() : null;
        completer
            .completeError(StateError(message ?? 'Could not change username.'));
      }
    }

    void disconnected(dynamic _) {
      if (!completer.isCompleted) {
        completer.completeError(StateError(
            'Connection lost before the username change was confirmed.'));
      }
    }

    connection.on('username_changed', succeeded);
    connection.on('username_change_failed', failed);
    connection.on('disconnect', disconnected);
    try {
      connection.emit('change_username', {
        'newUsername': newUsername.trim().toLowerCase(),
        'currentPassword': currentPassword,
      });
      await completer.future.timeout(const Duration(seconds: 20),
          onTimeout: () => throw StateError(
              'Username change timed out. Check your connection and try again.'));

      final previousUsername = _myUsername?.trim() ?? '';
      final normalizedUsername = newUsername.trim().toLowerCase();
      if (previousUsername.isNotEmpty &&
          previousUsername.toLowerCase() != normalizedUsername) {
        // Ignore the server's immediate post-rename snapshot until both local
        // stores and the outbox have moved to the new account namespace.
        _usernameMigrationInProgress = true;
        try {
          await SyncService().deactivateAccount();
          // Username changes do not create a new cryptographic identity.
          // Keep the existing private E2EE identity and conversation keys.
          await encryption.renameAccount(previousUsername, normalizedUsername);
          // Hive and Drift are scoped by immutable account ID now, so a public
          // username change only updates display metadata; chat databases stay put.
          await HybridDbService.updateAccountUsername(normalizedUsername);
          _myUsername = normalizedUsername;
          final stableAccountId =
              _myAccountId ?? normalizedUsername;
          _outboxActivation =
              _activatePendingMessageOutbox(stableAccountId);
          await _outboxActivation;
        } finally {
          _usernameMigrationInProgress = false;
        }
      }
    } finally {
      connection.off('username_changed', succeeded);
      connection.off('username_change_failed', failed);
      connection.off('disconnect', disconnected);
    }
  }

  Future<void> changePassword(
      String currentPassword, String newPassword) async {
    _requireConnection();
    if (_changingPassword) {
      throw StateError('A password change is already in progress.');
    }
    _changingPassword = true;
    final connection = _socket!;
    final confirmed = Completer<void>();
    void succeeded(dynamic _) {
      if (!confirmed.isCompleted) confirmed.complete();
    }

    void failed(dynamic data) {
      if (!confirmed.isCompleted) {
        final message = data is Map ? data['message']?.toString() : null;
        confirmed.completeError(
            StateError(message ?? 'Could not change your password.'));
      }
    }

    void disconnected(dynamic _) {
      if (!confirmed.isCompleted) {
        confirmed.completeError(StateError(
            'Connection lost before the password change was confirmed. Please sign in again.'));
      }
    }

    connection.on('password_changed', succeeded);
    connection.on('password_change_failed', failed);
    connection.on('disconnect', disconnected);
    try {
      connection.emit('change_password', {
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      });
      await confirmed.future.timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw StateError(
          'Could not confirm the password change. Check your connection and try signing in again.');
    } finally {
      connection.off('password_changed', succeeded);
      connection.off('password_change_failed', failed);
      connection.off('disconnect', disconnected);
      _changingPassword = false;
    }
  }

  Future<void> deleteAccount({
    required String confirmationText,
    String currentPassword = '',
  }) async {
    _requireConnection();
    final connection = _socket!;
    final completer = Completer<void>();
    void deleted(dynamic _) {
      if (!completer.isCompleted) completer.complete();
    }

    void failed(dynamic data) {
      if (!completer.isCompleted) {
        final message = data is Map ? data['message']?.toString() : null;
        completer.completeError(StateError(
          message ??
              'Account deletion was rejected. Check your confirmation and password.',
        ));
      }
    }

    void disconnected(dynamic _) {
      if (!completer.isCompleted) {
        completer.completeError(StateError(
          'Connection closed before the server confirmed account deletion.',
        ));
      }
    }

    connection.on('account_deleted', deleted);
    connection.on('account_deletion_failed', failed);
    connection.on('disconnect', disconnected);
    try {
      connection.emit('delete_account', {
        'currentPassword': currentPassword,
        'confirmationText': confirmationText,
        'confirmed': true,
      });
      await completer.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () => throw StateError(
          'The server did not confirm account deletion. Please check your connection.',
        ),
      );
    } finally {
      connection.off('account_deleted', deleted);
      connection.off('account_deletion_failed', failed);
      connection.off('disconnect', disconnected);
    }
  }

  Future<Map<String, dynamic>> registerFcmToken(String token) async {
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('register_fcm_token', {'token': token},
        ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {
              'ok': false,
              'message': 'The server did not confirm this device.'
            });
    });
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () =>
          {'ok': false, 'message': 'Device registration timed out.'},
    );
  }

  Future<Map<String, dynamic>> clearFcmToken() async {
    if (!_isConnected || _socket == null) {
      return {'ok': false, 'message': 'Device is offline.'};
    }
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('clear_fcm_token', {}, ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {
              'ok': false,
              'message': 'The server did not confirm device removal.'
            });
    });
    return completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => {'ok': false, 'message': 'Device removal timed out.'},
    );
  }

  Future<Map<String, dynamic>> approveWebDevicePairing({
    required String id,
    required String secret,
    required String browserPublicKey,
  }) async {
    await _requireAuthenticatedConnection();
    final account = _myUsername;
    if (account == null)
      return {'ok': false, 'message': 'Sign in on this phone first.'};
    final encryptedIdentity = await encryption.exportIdentityForPairing(
      account,
      browserPublicKey,
    );
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('approve_device_pairing', {
      'id': id,
      'secret': secret,
      'browserPublicKey': browserPublicKey,
      'encryptedIdentity': encryptedIdentity,
    }, ack: (dynamic result) {
      if (!completer.isCompleted) {
        completer.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : {
                'ok': false,
                'message': 'The server did not confirm device pairing.'
              });
      }
    });
    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () =>
          {'ok': false, 'message': 'Device pairing timed out. Try again.'},
    );
  }

  Future<Map<String, dynamic>> setBlockedUser(
    String username, {
    required bool blocked,
  }) async {
    _requireConnection();
    final value = username.trim().replaceFirst(RegExp(r'^@+'), '');
    if (value.isEmpty) {
      return {'ok': false, 'message': 'Enter a valid username.'};
    }
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('set_block', {
      'username': value,
      'blocked': blocked,
    }, ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {
              'ok': false,
              'message': 'The server did not confirm this change.'
            });
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => {'ok': false, 'message': 'Block update timed out.'},
    );
    if (result['ok'] == true) {
      final key = value.toLowerCase();
      _blockedUsers.removeWhere((entry) => entry.toLowerCase() == key);
      if (blocked) _blockedUsers.add(value);
      notifyListeners();
    }
    return result;
  }

  Future<Map<String, dynamic>> fetchBuddyStats(String username) async {
    await _requireAuthenticatedConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('get_buddy_stats', username, ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {'ok': false, 'message': 'Buddy details are unavailable.'});
    });
    return completer.future.timeout(const Duration(seconds: 10),
        onTimeout: () => {'ok': false, 'message': 'Loading buddy details timed out.'});
  }

  Future<Map<String, dynamic>> setDisappearingMessages(String username, bool enabled) async {
    await _requireAuthenticatedConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('set_disappearing_messages', {
      'to': username,
      'enabled': enabled,
    }, ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {'ok': false, 'message': 'The server did not confirm this change.'});
    });
    return completer.future.timeout(const Duration(seconds: 10),
        onTimeout: () => {'ok': false, 'message': 'Disappearing-message update timed out.'});
  }

  Future<Map<String, dynamic>> fetchAccountSettings() async {
    await _requireAuthenticatedConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck('get_account_settings', <String, dynamic>{},
        ack: (dynamic result) {
      completer.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : {
              'ok': false,
              'message': 'The server did not return account settings.'
            });
    });
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () =>
          {'ok': false, 'message': 'Loading account settings timed out.'},
    );
  }

  Future<Map<String, dynamic>> updateAccountSettings(
      Map<String, dynamic> changes) async {
    await _requireAuthenticatedConnection();
    final connection = _socket!;
    final completer = Completer<Map<String, dynamic>>();

    void disconnected(dynamic _) {
      if (!completer.isCompleted) {
        completer.complete({
          'ok': false,
          'message': 'Connection was lost before Novyn confirmed the change. Reconnect and try again.',
        });
      }
    }

    connection.on('disconnect', disconnected);
    try {
      connection.emitWithAck('update_profile', changes, ack: (dynamic result) {
        if (completer.isCompleted) return;
        completer.complete(result is Map
            ? Map<String, dynamic>.from(result)
            : {
                'ok': false,
                'message': 'The server did not confirm this setting.'
              });
      });
      return await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => {
          'ok': false,
          'message': 'Novyn did not confirm the settings update in time. Check your connection and try again.',
        },
      );
    } finally {
      connection.off('disconnect', disconnected);
    }
  }

  Future<void> updatePresence(String mode) async {
    final result = await updateAccountSettings({'presenceMode': mode});
    if (result['ok'] != true) {
      throw StateError(
        result['message']?.toString() ??
            'The server did not confirm the status update. Please reconnect and try again.',
      );
    }
  }

  // messagesReadByPeer — used by chat_detail_screen for read tick color
  bool get messagesReadByPeer =>
      false; // novyn-chat tracks this via message_status events

  void onCallInvite(Function(Map) cb) => onCallInviteCallback = cb;
  void onCallAccepted(Function(Map) cb) => onCallAcceptedCallback = cb;
  void onCallRejected(VoidCallback cb) => onCallRejectedCallback = cb;
  void onCallEnded(Function(Map) cb) => onCallEndedCallback = cb;
  void onWebRTCSignal(Function(Map) cb) => onWebRTCSignalCallback = cb;

  // WebRTC setters used by call_screen.dart (old API used separate offer/answer/ice)
  // novyn-chat uses a single 'webrtc_signal' event; we map them here.
  Function(Map)? onWebRTCOffer;
  Function(Map)? onWebRTCAnswer;
  Function(Map)? onWebRTCIceCandidate;

  // sendOffer / sendAnswer / sendIceCandidate — old webrtc_service.dart API
  void sendOffer(String receiverId, String callId, dynamic offer) {
    sendWebRTCSignal(receiverId, callId, {
      'type': 'offer',
      if (offer is Map) ...Map<String, dynamic>.from(offer),
    });
  }

  void sendAnswer(String callerId, String callId, dynamic answer) {
    sendWebRTCSignal(callerId, callId, {
      'type': 'answer',
      if (answer is Map) ...Map<String, dynamic>.from(answer),
    });
  }

  void sendIceCandidate(String receiverId, String callId, dynamic candidate) {
    sendWebRTCSignal(receiverId, callId, {
      'type': 'candidate',
      if (candidate is Map) ...Map<String, dynamic>.from(candidate),
    });
  }

  // createGroup — emits create_group socket event
  Future<Map<String, dynamic>> getGroupInfo(String groupId) async {
    await _waitForSocketAuthentication();
    final connection = _socket;
    if (connection == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Connect to Novyn to load group information.');
    }
    final acknowledgement = Completer<Map<String, dynamic>>();
    connection.emitWithAck('get_group_info', {'groupId': groupId},
        ack: (dynamic result) {
      if (acknowledgement.isCompleted) return;
      acknowledgement.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{
              'ok': false,
              'message': 'Unexpected server response.'
            });
    });
    final result = await acknowledgement.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Loading group information timed out.'
      },
    );
    if (result['ok'] != true || result['group'] is! Map) {
      throw StateError(
          result['message']?.toString() ?? 'Could not load group information.');
    }
    _latestGroupInfo = Map<String, dynamic>.from(result['group'] as Map);
    notifyListeners();
    return Map<String, dynamic>.from(result['group'] as Map);
  }

  Future<Map<String, dynamic>> _groupAction(
    String event,
    Map<String, dynamic> payload,
  ) async {
    await _waitForSocketAuthentication();
    _requireConnection();
    final completer = Completer<Map<String, dynamic>>();
    _socket!.emitWithAck(event, payload, ack: (dynamic response) {
      if (completer.isCompleted) return;
      completer.complete(response is Map
          ? Map<String, dynamic>.from(response)
          : <String, dynamic>{
              'ok': false,
              'message': 'The server did not confirm this group update.'
            });
    });
    final result = await completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Group update timed out. Please retry.'
      },
    );
    final group = result['group'];
    if (group is Map) {
      _latestGroupInfo = Map<String, dynamic>.from(group);
      notifyListeners();
    }
    return result;
  }

  Future<Map<String, dynamic>> addGroupMembers(
    String groupId,
    List<String> usernames,
  ) =>
      _groupAction('add_group_members', {
        'groupId': groupId,
        'members': usernames,
      });

  Future<Map<String, dynamic>> removeGroupMember(
    String groupId,
    String username,
  ) =>
      _groupAction('remove_group_member', {
        'groupId': groupId,
        'username': username,
      });

  Future<Map<String, dynamic>> setGroupMemberRole(
    String groupId,
    String username, {
    required String role,
  }) =>
      _groupAction('set_group_member_role', {
        'groupId': groupId,
        'username': username,
        'role': role,
      });

  Future<Map<String, dynamic>> leaveGroup(String groupId) =>
      _groupAction('leave_group', {'groupId': groupId});

  Future<String> createGroup({
    required String name,
    required List<String> memberIds,
  }) async {
    await _waitForSocketAuthentication();
    final connection = _socket;
    if (connection == null || !_isConnected || !_isAuthenticated) {
      throw StateError('Connect to Novyn before creating a group.');
    }
    final members = memberIds
        .map((value) => value.trim().replaceFirst(RegExp(r'^@+'), ''))
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList();
    if (members.isEmpty) {
      throw StateError('Select at least one friend.');
    }
    final acknowledgement = Completer<Map<String, dynamic>>();
    connection.emitWithAck('create_group', {
      'name': name.trim(),
      // The API authorizes members by Novyn username, not Firebase UID.
      'members': members,
    }, ack: (dynamic result) {
      if (acknowledgement.isCompleted) return;
      acknowledgement.complete(result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{
              'ok': false,
              'message': 'Unexpected server response.'
            });
    });
    final result = await acknowledgement.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => <String, dynamic>{
        'ok': false,
        'message': 'Group creation timed out. Please try again.'
      },
    );
    if (result['ok'] != true) {
      throw StateError(
          result['message']?.toString() ?? 'Could not create group.');
    }
    final group = result['group'];
    final id =
        group is Map ? group['id']?.toString() : result['groupId']?.toString();
    if (id == null || id.isEmpty) {
      throw StateError(
          'The server created no group ID. Refresh your chats and try again.');
    }
    return id;
  }

  // deleteMessage — alias for unsendMessage with forEveryone flag
  void deleteMessage(String messageId, String peerUsername,
      {bool forEveryone = false}) {
    if (forEveryone) {
      unsendMessage(messageId, peerUsername);
    } else {
      // Delete for me only — remove locally
      _messages = _messages.where((m) => m.id != messageId).toList();
      notifyListeners();
    }
  }

  // prependMessages — used by chat_detail_screen for pagination
  void prependMessages(List<Message> older) {
    _messages = [...older, ..._messages];
    notifyListeners();
    unawaited(decryptCurrentMessages());
  }

  // ── Update and persist the latest home-chat preview ────────────────────────
  Future<void> _updateConversationPreview(
    String peerUsername,
    String text,
    String senderUsername,
    DateTime time, {
    required String messageId,
    bool isGroup = false,
    DateTime? deliveredAt,
    DateTime? seenAt,
    bool isCurrentChat = false,
    Map<String, dynamic>? attachment,
  }) async {
    final peerKey = peerUsername.trim().toLowerCase();
    if (peerKey.isEmpty) return;

    final idx = _conversations.indexWhere(
      (chat) => chat.peerUid.trim().toLowerCase() == peerKey,
    );
    final old = idx >= 0 ? _conversations[idx] : null;

    // Late echoes/retries must never replace a newer message in the home row.
    if (old != null && time.isBefore(old.lastTime)) return;

    final normalizedMessageId = messageId.trim();
    final sameLatestMessage = normalizedMessageId.isNotEmpty &&
        old?.lastMessageId == normalizedMessageId;
    final isNewLatestMessage = old == null ||
        (normalizedMessageId.isNotEmpty &&
            old.lastMessageId != normalizedMessageId);
    final senderIsMe =
        senderUsername.trim().toLowerCase() == _myUsername?.toLowerCase();
    final previewText = _chatListPreviewText(text, attachment);

    final nextUnreadCount = isCurrentChat
        ? 0
        : senderIsMe
            ? (old?.unreadCount ?? 0)
            : sameLatestMessage
                ? (old?.unreadCount ?? 0)
                : (old?.unreadCount ?? 0) + 1;

    late final ChatPreview updated;
    if (old != null) {
      updated = old.copyWith(
        lastMessage: previewText,
        lastTime: time,
        unreadCount: nextUnreadCount,
        lastMessageId: normalizedMessageId.isEmpty
            ? old.lastMessageId
            : normalizedMessageId,
        lastMessageFrom: senderUsername,
        lastMessageDeliveredAt: deliveredAt,
        lastMessageSeenAt: seenAt,
        clearLastMessageReceipts: isNewLatestMessage,
      );
    } else {
      // A first message can arrive before the next friend_list snapshot. Create
      // its row immediately so it appears on the Chats home screen.
      final cachedPeer = isGroup ? null : await HybridDbService.getUser(peerUsername);
      final peer = cachedPeer ?? UserModel(
        uid: peerUsername,
        name: isGroup ? 'Group' : peerUsername,
        username: peerUsername,
        email: '',
        bio: '',
        createdAt: time,
      );
      updated = ChatPreview(
        chatId: peerKey,
        peerUid: peerUsername,
        peer: peer,
        lastMessage: previewText,
        lastTime: time,
        unreadCount: nextUnreadCount,
        isGroup: isGroup,
        lastMessageId: normalizedMessageId,
        lastMessageFrom: senderUsername,
        lastMessageDeliveredAt: deliveredAt,
        lastMessageSeenAt: seenAt,
      );
    }

    final next = List<ChatPreview>.from(_conversations);
    if (idx >= 0) {
      next[idx] = updated;
    } else {
      next.add(updated);
    }
    next.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.lastTime.compareTo(a.lastTime);
    });
    _conversations = next;

    // Keep Hive and Drift in step with the in-memory list. Without this, the
    // correct preview disappears again after returning to the app.
    await HybridDbService.saveChat(updated);
  }

  // ── Disconnect ────────────────────────────────────────────────────────────
  void disconnect() {
    _stopPendingOutboxRetry();
    _socketAuthRetryTimer?.cancel();
    _socketAuthRetryTimer = null;
    _socketAuthRetryAttempt = 0;
    _manualDisconnect = true;
    SyncService().setOnlineStatus(false);
    unawaited(SyncService().deactivateAccount());
    // Presence snapshots belong to one signed-in account only. Do not let
    // events from a previous account participate in the next account's sync.
    _latestLivePresenceByUsername.clear();
    _presenceEventRevision = 0;
    _myUsername = null;
    _myAccountId = null;
    _outboxActivation = null;
    _isAuthenticated = false;
    _hasLoadedConversations = false;
    _registeredIdentityAccount = null;
    _identityRegistration = null;
    _authenticationReady = null;
    onAuthenticated = null;
    _peerKeys.clear();
    _messageStatuses.clear();
    _messageStatusRevision++;
    _blockedUsers.clear();
    _incomingMessageRequests = [];
    _sentMessageRequests = [];
    _conversations = [];
    _latestGroupInfo = null;
    _messages = [];
    _currentChatWith = null;
    _currentChatIsGroup = false;
    _chatWallpaper = '';
    _chatWallpaperReady = false;
    _peerIsTyping = false;
    _peerIsRecordingVoice = false;
    _typingInChats.clear();
    _typingUsersInChats.clear();
    _voiceUsersInChats.clear();
    contacts.clear();
    _reconnectTimer?.cancel();
    _stopActiveTyping();
    stopVoiceActivity();
    _socket?.dispose();
    _reconnectTimer?.cancel();
    _socket = null;
    _socketSessionCookie = null;
    _isConnected = false;
    _isConnecting = false;
    _transportReconnectAttempt = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    disconnect();
    _audioPlayer.dispose();
    contacts.dispose();
    unawaited(_gameInvitationStreamController.close());
    unawaited(_gameUpdateStreamController.close());
    unawaited(_gameInvitationTimeoutStreamController.close());
    unawaited(_gameInvitationResolvedStreamController.close());
    unawaited(_chessQuickSignalStreamController.close());
    unawaited(_discoverGlobalStreamController.close());
    unawaited(_authenticatedEventController.close());
    super.dispose();
  }
}
