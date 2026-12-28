import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import '../../widgets/novyn_alert.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import '../../widgets/game_message_card.dart';
import '../../widgets/riddle_message_card.dart';
import '../../widgets/chat_audio_message_bubble.dart';
import '../../widgets/chat_media_viewer_screen.dart';
import '../../widgets/rich_link_preview_card.dart';
import '../../models/user_model.dart';
import '../../models/chat_models.dart';
import '../../services/auth_service.dart';
import '../security/app_lock_screen.dart';
import '../../services/socket_service.dart';
import '../../services/api_service.dart';
import '../../services/hybrid_db_service.dart';
import '../../services/saved_items_service.dart';
import '../../services/draft_service.dart';
import '../../services/settings_service.dart';
import '../../services/media_storage_service.dart';
import '../../widgets/user_avatar.dart';
import '../../utils/presence_utils.dart';
import '../../utils/quick_reaction_preferences.dart';
import '../../widgets/novyn_toast.dart';
import 'profile_info_screen.dart';
import 'group_info_screen.dart';
import '../../screens/calls/call_screen.dart';
import 'package:novyn/services/haptic_service.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../widgets/custom_emoji.dart';
import '../../widgets/chat_link_text.dart';
import '../../widgets/message_status_indicator.dart';

const String _dinoChatThemeValue = 'builtin:novyn-dino';
const Color _dinoChatCanvas = Color(0xFFF5F9F1);
const Color _dinoOutgoingBubble = Color(0xFFDFF0CE);
const Color _dinoIncomingBubble = Colors.white;
const Color _dinoChatInk = Color(0xFF2D3A2A);
const Color _dinoChatMeta = Color(0xFF71816A);
const Color _dinoChatAccent = Color(0xFF718F5F);

bool _isDinoChatTheme(String value) =>
    value.trim() == _dinoChatThemeValue;

String _mimeForFile(String filename) {
  final name = filename.toLowerCase();
  if (name.endsWith('.pdf')) return 'application/pdf';
  if (name.endsWith('.doc')) return 'application/msword';
  if (name.endsWith('.docx'))
    return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  if (name.endsWith('.txt')) return 'text/plain';
  if (name.endsWith('.csv')) return 'text/csv';
  if (name.endsWith('.zip')) return 'application/zip';
  if (name.endsWith('.apk')) return 'application/vnd.android.package-archive';
  if (name.endsWith('.rar')) return 'application/vnd.rar';
  if (name.endsWith('.mp3')) return 'audio/mpeg';
  if (name.endsWith('.m4a')) return 'audio/mp4';
  if (name.endsWith('.wav')) return 'audio/wav';
  if (name.endsWith('.ogg')) return 'audio/ogg';
  if (name.endsWith('.aac')) return 'audio/aac';
  if (name.endsWith('.mp4')) return 'video/mp4';
  if (name.endsWith('.mov')) return 'video/quicktime';
  if (name.endsWith('.m4v')) return 'video/mp4';
  if (name.endsWith('.heic')) return 'image/heic';
  if (name.endsWith('.webm')) return 'video/webm';
  if (name.endsWith('.gif')) return 'image/gif';
  if (name.endsWith('.png')) return 'image/png';
  if (name.endsWith('.webp')) return 'image/webp';
  if (name.endsWith('.bmp')) return 'image/bmp';
  if (name.endsWith('.jpg') || name.endsWith('.jpeg')) return 'image/jpeg';
  return 'application/octet-stream';
}

class ChatAttachmentLoader {
  // Keep decrypted media in a bounded LRU. A chat can contain a long history
  // of large encrypted images, so an unbounded static byte cache grows for
  // the entire app session.
  static const int _maxCachedBytes = 32 * 1024 * 1024;
  static const int _maxCachedEntries = 48;
  static int _cachedByteCount = 0;
  static final LinkedHashMap<String, Future<Uint8List>> _bytesCache =
      LinkedHashMap<String, Future<Uint8List>>();
  static final Map<String, int> _cachedByteSizes = {};

  // This cache is deliberately in-flight-only. Completed files are discovered
  // through findPreparedFile and do not need a retained Future for the session.
  static final Map<String, Future<String>> _fileCache = {};

  static void _rememberBytes(
    String key,
    Future<Uint8List> future,
    Uint8List bytes,
  ) {
    if (!identical(_bytesCache[key], future)) return;
    if (bytes.length > _maxCachedBytes) {
      _bytesCache.remove(key);
      return;
    }

    _cachedByteSizes[key] = bytes.length;
    _cachedByteCount += bytes.length;
    while (_bytesCache.length > _maxCachedEntries ||
        _cachedByteCount > _maxCachedBytes) {
      final oldestKey = _bytesCache.keys.first;
      _bytesCache.remove(oldestKey);
      _cachedByteCount -= _cachedByteSizes.remove(oldestKey) ?? 0;
    }
  }

  static String _safeCachePart(String value) {
    final cleaned = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.substring(0, math.min(cleaned.length, 70).toInt());
  }

  static Future<File> _persistentFileFor(
    Map attachment,
    Message message,
  ) async {
    final root = await getApplicationDocumentsDirectory();
    final directory = Directory('${root.path}/Novyn Downloads/.attachment_cache');
    await directory.create(recursive: true);
    final rawName = attachment['name']?.toString().trim();
    final safeName = _safeCachePart(
      rawName == null || rawName.isEmpty ? 'attachment' : rawName,
    );
    final safeId = _safeCachePart(message.id);
    return File('${directory.path}/novyn_${safeId}_${safeName}');
  }

  static Future<String?> findPreparedFile(
    Map attachment,
    Message message,
  ) async {
    final url = attachment['url']?.toString() ?? '';
    if (url.isEmpty) return null;

    if (attachment['encrypted'] != true) {
      final downloaded = await MediaStorageService.getDownloadedAttachmentPath(
        message.id,
        url,
      );
      if (downloaded != null) return downloaded;
    }

    final file = await _persistentFileFor(attachment, message);
    if (await file.exists() && await file.length() > 0) return file.path;
    return null;
  }

  static Future<Uint8List> loadBytes(
    BuildContext context,
    Map attachment,
    Message message,
  ) async {
    final url = attachment['url']?.toString() ?? '';
    final backupLocalPath = attachment['backupLocalPath']?.toString() ?? '';
    if (url.isEmpty && backupLocalPath.isEmpty) {
      throw StateError('Attachment link is missing.');
    }
    final encrypted = attachment['encrypted'] == true;
    final socket = encrypted ? context.read<SocketService>() : null;
    final account = socket?.myUsername ?? '';
    final peerPublicKey = encrypted
        ? (message.isFromMe ? attachment['peerPublicKey'] : attachment['senderPublicKey'])?.toString() ?? ''
        : '';
    if (encrypted && account.isEmpty) throw StateError('Sign in to open this attachment.');
    if (encrypted && peerPublicKey.isEmpty) throw StateError('The attachment encryption key is missing.');
    final cacheKey = '$url|${attachment['iv'] ?? ''}|${message.isFromMe}|$account|$peerPublicKey';
    final cached = _bytesCache.remove(cacheKey);
    if (cached != null) {
      // Reinsert on access so the map order represents least-to-most recent.
      _bytesCache[cacheKey] = cached;
      return cached;
    }
    final loading = () async {
      final localFile = backupLocalPath.isEmpty ? null : File(backupLocalPath);
      final bytes = localFile != null && await localFile.exists()
          ? Uint8List.fromList(await localFile.readAsBytes())
          : await ApiService.downloadMediaBytes(url);
      if (!encrypted) return bytes;
      return socket!.encryption.decryptAttachmentBytes(
        bytes, account, peerPublicKey, attachment['iv']?.toString() ?? '',
      );
    }();
    _bytesCache[cacheKey] = loading;
    try {
      final bytes = await loading;
      _rememberBytes(cacheKey, loading, bytes);
      return bytes;
    } catch (_) {
      if (identical(_bytesCache[cacheKey], loading)) {
        _bytesCache.remove(cacheKey);
      }
      rethrow;
    }
  }

  static Future<String> prepareFile(
    BuildContext context,
    Map attachment,
    Message message,
  ) async {
    final readyPath = await findPreparedFile(attachment, message);
    if (readyPath != null) return readyPath;

    final peerPublicKey = (message.isFromMe
            ? attachment['peerPublicKey']
            : attachment['senderPublicKey'])?.toString() ?? '';
    final account = context.read<SocketService>().myUsername ?? '';
    final cacheKey = '${attachment['url']}|${attachment['iv'] ?? ''}|${message.isFromMe}|$account|$peerPublicKey';
    final existing = _fileCache[cacheKey];
    if (existing != null) {
      try {
        final path = await existing;
        if (await File(path).exists()) return path;
      } catch (_) {
        _fileCache.remove(cacheKey);
      }
    }

    final loading = () async {
      final bytes = await loadBytes(context, attachment, message);
      final file = await _persistentFileFor(attachment, message);
      await file.writeAsBytes(bytes, flush: true);
      await MediaStorageService.markAttachmentDownloaded(
        messageId: message.id,
        url: attachment['url']?.toString() ?? '',
        localPath: file.path,
      );
      return file.path;
    }();
    _fileCache[cacheKey] = loading;
    try {
      return await loading;
    } finally {
      // Keep concurrent callers deduplicated while a download is in flight,
      // but let the persistent-file lookup handle later requests.
      if (identical(_fileCache[cacheKey], loading)) {
        _fileCache.remove(cacheKey);
      }
    }
  }
}

class _ChatContentSnapshot {
  const _ChatContentSnapshot({
    required this.messages,
    required this.peerIsTyping,
    required this.peerIsRecordingVoice,
    required this.chatWallpaper,
    required this.chatWallpaperReady,
  });

  final List<Message> messages;
  final bool peerIsTyping;
  final bool peerIsRecordingVoice;
  final String chatWallpaper;
  final bool chatWallpaperReady;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _ChatContentSnapshot ||
        peerIsTyping != other.peerIsTyping ||
        peerIsRecordingVoice != other.peerIsRecordingVoice ||
        chatWallpaper != other.chatWallpaper ||
        chatWallpaperReady != other.chatWallpaperReady ||
        messages.length != other.messages.length) {
      return false;
    }
    return identical(messages, other.messages);
  }

  @override
  int get hashCode => Object.hash(
        identityHashCode(messages),
        peerIsTyping,
        peerIsRecordingVoice,
        chatWallpaper,
        chatWallpaperReady,
      );
}

class ChatDetailScreen extends StatefulWidget {
  final UserModel peer;
  final bool isGroup;
  final bool chatLockAlreadyVerified;
  final String? initialMessageId;

  const ChatDetailScreen({
    super.key,
    required this.peer,
    this.isGroup = false,
    this.chatLockAlreadyVerified = false,
    this.initialMessageId,
  });

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

class _ChatDetailScreenState extends State<ChatDetailScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late final AnimationController _typingAnimation;
  late final SocketService _socketService;
  bool _appIsForeground = true;
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _messageFocusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  final GlobalKey _headerMenuButtonKey = GlobalKey();
  final GlobalKey _initialMessageKey = GlobalKey();
  bool _initialMessageScrollStarted = false;
  AudioPlayer? _audioPlayer;
  AudioPlayer get _audioPlayerInstance =>
      _audioPlayer ??= AudioPlayer();
  bool _loading = true;
  bool _sending = false;
  bool _loadingOlder = false;
  bool _hasMore = true;
  bool _fetchingFromServer =
      false; // true only when cache empty + waiting for API
  bool _historyLoadFailed = false;
  bool _historyRetrying = false;
  String? _chatId;
  String? _myUid;
  bool _peerIsOnline = false;
  String _peerPresence = 'offline';
  DateTime? _peerLastSeen;
  bool _showPeerLastSeen = false;
  Timer? _presenceTransitionTimer;
  Timer? _lastSeenRefreshTimer;
  Timer? _keyboardMetricsTimer;
  dynamic _replyingTo; // the message being replied to
  bool _uploadingAttachment = false;
  double _uploadProgress = 0;
  DateTime? _lastUploadProgressPublishedAt;
  final ValueNotifier<double> _uploadProgressListenable = ValueNotifier<double>(0);
  bool _cancelUploadRequested = false;
  bool _canCancelAttachmentUpload = false;
  Future<void> Function()? _retryAttachment;
  String? _pendingUploadFilePath;
  final ImagePicker _imagePicker = ImagePicker();
  AudioRecorder? _voiceRecorder;
  AudioRecorder get _voiceRecorderInstance =>
      _voiceRecorder ??= AudioRecorder();
  Timer? _voiceTimer;
  bool _isRecordingVoice = false;
  bool _showJumpToLatest = false;
  bool _isNearLatest = true;
  bool _suppressNextCountScroll = false;
  int _voiceSeconds = 0;
  String? _voiceRecordingPath;
  bool _peerMuted = false;

  String get _mutePreferenceId => widget.isGroup
      ? (widget.peer.uid.isNotEmpty ? widget.peer.uid : widget.peer.username)
      : widget.peer.username;
  List<String> _quickEmojis =
      List<String>.from(defaultQuickReactionEmojis);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _typingAnimation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _socketService = context.read<SocketService>();
    // Prime the cached wallpaper in initState, before the first chat frame.
    // The socket's openChat call will repeat this value and the server will
    // later reconcile it if the wallpaper changed on another device.
    _socketService.primeChatWallpaper(
      widget.isGroup
          ? (widget.peer.uid.isNotEmpty
              ? widget.peer.uid
              : widget.peer.username)
          : widget.peer.username,
      isGroup: widget.isGroup,
    );
    _socketService.addListener(_syncTypingAnimation);
    _syncTypingAnimation();
    _peerIsOnline = widget.peer.isOnline;
    _peerPresence = widget.peer.status.trim().toLowerCase();
    _peerLastSeen = widget.peer.lastSeen;
    _schedulePeerLastSeenReveal();
    _loadQuickEmojis();
    _loadPeerMutePreference();
    _initializeChatAccess();
    _scroll.addListener(_onScroll);

    // Load draft message
    _loadDraft();

    // Auto-save draft on text change
    _ctrl.addListener(_saveDraft);

    // Listen only to the shared contacts store. Do not wrap the global socket
    // callback here: doing so retained every opened chat in a growing chain.
    _socketService.contacts.addListener(_handlePeerPresenceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _handlePeerPresenceChanged();
    });
  }

  Future<void> _initializeChatAccess() async {
    if (!widget.chatLockAlreadyVerified) {
      final username =
          context.read<AuthService>().user?.username.trim().toLowerCase() ?? '';
      final peerUsername = widget.peer.username.trim().toLowerCase();
      if (username.isNotEmpty && peerUsername.isNotEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final lockedChats =
              prefs.getStringList('novyn_locked_chats_$username') ??
                  const <String>[];
          if (lockedChats
              .map((value) => value.trim().toLowerCase())
              .contains(peerUsername)) {
            final settings = context.read<SettingsService>();
            if (!settings.appLockEnabled ||
                settings.appLockPin == null ||
                settings.appLockPin!.isEmpty ||
                !settings.secureStorageAvailable) {
              if (mounted) {
                context.showNovynAlert(const SnackBar(
                  content: Text(
                      'This chat is locked. Restore App Lock in Security & Privacy to unlock it.'),
                  behavior: SnackBarBehavior.floating,
                ));
                Navigator.of(context).pop();
              }
              return;
            }

            final unlocked = await Navigator.of(context).push<bool>(
              MaterialPageRoute<bool>(
                builder: (lockContext) => AppLockScreen(
                  onUnlocked: () => Navigator.of(lockContext).pop(true),
                ),
              ),
            );
            if (unlocked != true || !mounted) {
              if (mounted) Navigator.of(context).pop();
              return;
            }
          }
        } catch (error) {
          debugPrint('[NovynChatLock] Could not verify chat access: $error');
          if (mounted) {
            context.showNovynAlert(const SnackBar(
              content:
                  Text('Could not verify this chat lock. Please try again.'),
              behavior: SnackBarBehavior.floating,
            ));
            Navigator.of(context).pop();
          }
          return;
        }
      }
    }
    if (mounted) await _init();
  }

  bool _isOfflinePresenceState() =>
      !_peerIsOnline ||
      _peerPresence == 'offline' ||
      _peerPresence == 'invisible';

  String _peerStatusLabel() {
    if (_peerPresence == 'away') return 'Away';
    if (_peerPresence == 'busy' || _peerPresence == 'dnd') return 'Busy';
    if (_isOfflinePresenceState()) {
      return _showPeerLastSeen && _peerLastSeen != null
          ? formatLastSeenLabel(_peerLastSeen)
          : 'Offline';
    }
    return 'Online';
  }

  void _schedulePeerLastSeenReveal() {
    _presenceTransitionTimer?.cancel();
    _lastSeenRefreshTimer?.cancel();
    _showPeerLastSeen = false;
    if (widget.isGroup || !_isOfflinePresenceState() || _peerLastSeen == null)
      return;
    // Keep Offline visible briefly, then transition inside a fixed-height slot.
    _presenceTransitionTimer = Timer(const Duration(milliseconds: 850), () {
      if (!mounted || !_isOfflinePresenceState() || _peerLastSeen == null)
        return;
      setState(() => _showPeerLastSeen = true);
      _lastSeenRefreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted && _showPeerLastSeen) setState(() {});
      });
    });
  }

  void _handlePeerPresenceChanged() {
    if (!mounted || widget.isGroup) return;
    final currentPeer = _socketService.contacts.findUser(widget.peer.username);
    if (currentPeer == null) return;

    final nextOnline = currentPeer.isOnline;
    final nextPresence = currentPeer.status.trim().toLowerCase();
    final nextLastSeen = currentPeer.lastSeen;
    if (_peerIsOnline == nextOnline &&
        _peerPresence == nextPresence &&
        _peerLastSeen == nextLastSeen) return;

    setState(() {
      _peerIsOnline = nextOnline;
      _peerPresence = nextPresence;
      _peerLastSeen = nextLastSeen;
    });
    _schedulePeerLastSeenReveal();
  }

  // Load draft message for this chat
  Future<void> _loadDraft() async {
    if (_chatId == null) {
      // Wait for chatId to be set
      await Future.delayed(const Duration(milliseconds: 500));
    }
    if (_chatId != null) {
      final draft = await DraftService.getDraft(_chatId!);
      if (draft != null && draft.isNotEmpty && mounted) {
        _ctrl.text = draft;
      }
    }
  }

  // Auto-save draft (debounced)
  void _saveDraft() {
    if (_chatId != null) {
      DraftService.saveDraft(_chatId!, _ctrl.text);
    }
  }

  String get _pendingUploadKey =>
      'novyn_pending_upload_${Uri.encodeComponent((_myUid ?? '').toLowerCase())}_${Uri.encodeComponent((_chatId ?? '').toLowerCase())}';

  Future<void> _persistPendingAttachmentUpload({
    required Uint8List bytes,
    required String filename,
    required String mime,
    required int size,
    required String recipient,
    required String kind,
    required Map<String, dynamic> encryptionMetadata,
    String? displayName,
    Map<String, dynamic> attachmentExtra = const <String, dynamic>{},
    bool voiceEndpoint = false,
    String? replyToId,
    String? replyToText,
    String? replyToSender,
  }) async {
    try {
      final root = await getApplicationSupportDirectory();
      final directory = Directory('${root.path}/novyn_pending_uploads');
      await directory.create(recursive: true);
      final file = File(
        '${directory.path}/upload_${DateTime.now().microsecondsSinceEpoch}.bin',
      );
      await file.writeAsBytes(bytes, flush: true);
      final prefs = await SharedPreferences.getInstance();
      final previousPath = _pendingUploadFilePath;
      await prefs.setString(
        _pendingUploadKey,
        jsonEncode({
          'path': file.path,
          'filename': filename,
          'mime': mime,
          'size': size,
          'recipient': recipient,
          'kind': kind,
          'encryptionMetadata': encryptionMetadata,
          'displayName': displayName,
          'attachmentExtra': attachmentExtra,
          'voiceEndpoint': voiceEndpoint,
          'replyToId': replyToId,
          'replyToText': replyToText,
          'replyToSender': replyToSender,
        }),
      );
      _pendingUploadFilePath = file.path;
      if (previousPath != null && previousPath != file.path) {
        try {
          await File(previousPath).delete();
        } catch (_) {}
      }
    } catch (error) {
      debugPrint('[NovynUpload] Could not persist retry file: $error');
    }
  }

  Future<void> _restorePendingAttachmentUpload() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingUploadKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final record = Map<String, dynamic>.from(decoded);
      final path = record['path']?.toString() ?? '';
      final file = File(path);
      if (path.isEmpty || !await file.exists()) {
        await prefs.remove(_pendingUploadKey);
        return;
      }
      // Check file metadata only during chat opening. Attachment bytes can be
      // large, so read them only if the user explicitly retries the upload.
      if (await file.length() <= 0) {
        await prefs.remove(_pendingUploadKey);
        return;
      }
      final metadata = record['encryptionMetadata'] is Map
          ? Map<String, dynamic>.from(record['encryptionMetadata'] as Map)
          : <String, dynamic>{};
      final attachmentExtra = record['attachmentExtra'] is Map
          ? Map<String, dynamic>.from(record['attachmentExtra'] as Map)
          : <String, dynamic>{};
      _pendingUploadFilePath = path;
      _retryAttachment = () async {
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          throw StateError('The saved attachment is empty. Please select it again.');
        }
        await _uploadAndSendPreparedAttachment(
          Uint8List.fromList(bytes),
          record['filename']?.toString() ?? 'attachment',
          record['mime']?.toString() ?? 'application/octet-stream',
          (record['size'] as num?)?.toInt() ?? bytes.length,
          record['recipient']?.toString() ?? widget.peer.username,
          record['kind']?.toString() ?? 'file',
          metadata,
          displayName: record['displayName']?.toString(),
          attachmentExtra: attachmentExtra,
          voiceEndpoint: record['voiceEndpoint'] == true,
          replyToId: record['replyToId']?.toString(),
          replyToText: record['replyToText']?.toString(),
          replyToSender: record['replyToSender']?.toString(),
        );
      };
      if (mounted) setState(() {});
    } catch (error) {
      debugPrint('[NovynUpload] Could not restore retry file: $error');
    }
  }

  Future<void> _discardPendingAttachmentUpload() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingUploadKey);
    final path = _pendingUploadFilePath;
    _pendingUploadFilePath = null;
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    if (mounted) setState(() => _retryAttachment = null);
  }

  // Load older messages when scrolled to top
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final nearLatest = _scroll.position.extentAfter <= 120;
    if (nearLatest != _isNearLatest && mounted) {
      setState(() {
        _isNearLatest = nearLatest;
        _showJumpToLatest = !nearLatest;
      });
    }
    if (_scroll.position.pixels <= 80 &&
        !_loadingOlder &&
        _hasMore &&
        _chatId != null) {
      _loadOlderMessages();
    }
  }

  Future<void> _loadOlderMessages() async {
    if (_loadingOlder || !_hasMore || _chatId == null) return;
    final socket = context.read<SocketService>();
    final messages = socket.messages;
    if (messages.isEmpty) return;

    setState(() => _loadingOlder = true);
    final previousExtent =
        _scroll.hasClients ? _scroll.position.maxScrollExtent : 0.0;
    final previousPixels = _scroll.hasClients ? _scroll.position.pixels : 0.0;

    try {
      final hasMore = await socket.loadOlderHistory(
        _chatId!,
        messages.first.id,
        isGroup: widget.isGroup,
      );
      if (!mounted) return;
      _hasMore = hasMore;
      _suppressNextCountScroll = true;
      setState(() => _loadingOlder = false);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients || !mounted) return;
        final newExtent = _scroll.position.maxScrollExtent;
        final delta = newExtent - previousExtent;
        if (delta > 0) {
          _scroll.jumpTo(
            (previousPixels + delta)
                .clamp(0.0, _scroll.position.maxScrollExtent)
                .toDouble(),
          );
        }
      });
    } catch (_) {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _scrollToInitialMessage() async {
    if (_initialMessageScrollStarted) return;
    _initialMessageScrollStarted = true;
    final targetId = widget.initialMessageId?.trim() ?? '';
    if (targetId.isEmpty) return;

    final socket = context.read<SocketService>();
    for (var page = 0; page < 24 && mounted; page++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;

      final targetIndex = socket.messages.indexWhere(
        (message) => message.id == targetId,
      );
      if (targetIndex >= 0) {
        // ListView.builder lazily creates distant rows. Jump close to the
        // target first, then use the row's GlobalKey for a precise alignment.
        await WidgetsBinding.instance.endOfFrame;
        if (!_scroll.hasClients) return;
        final timelineIndex = _timelineChildIndices[targetId];
        if (timelineIndex == null) return;
        final totalChildren = (_timelineIndices.length + 1).clamp(1, 1 << 30);
        final targetChild = timelineIndex + 1;
        final ratio = (targetChild / totalChildren).clamp(0.0, 1.0);
        final estimatedOffset = _scroll.position.maxScrollExtent * ratio;
        _scroll.jumpTo(
          estimatedOffset.clamp(0.0, _scroll.position.maxScrollExtent),
        );
        await WidgetsBinding.instance.endOfFrame;
        final targetContext = _initialMessageKey.currentContext;
        if (targetContext != null) {
          await Scrollable.ensureVisible(
            targetContext,
            alignment: .48,
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
          );
          return;
        }
        // A variable-height timeline may make the first estimate approximate.
        // A small bounded correction gives the lazy list another chance to
        // build the target row without rendering the entire chat at once.
        if (_scroll.hasClients) {
          final correction = _scroll.position.maxScrollExtent *
              ((targetIndex + 1) / socket.messages.length);
          _scroll.jumpTo(
            correction.clamp(0.0, _scroll.position.maxScrollExtent),
          );
          await WidgetsBinding.instance.endOfFrame;
          final correctedContext = _initialMessageKey.currentContext;
          if (correctedContext != null) {
            await Scrollable.ensureVisible(
              correctedContext,
              alignment: .48,
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
            );
            return;
          }
        }
        return;
      }

      if (!_hasMore || _loadingOlder) return;
      final beforeCount = socket.messages.length;
      await _loadOlderMessages();
      if (!mounted) return;
      if (socket.messages.length == beforeCount && !_hasMore) return;
    }
  }

  Future<void> _init() async {
    final auth = context.read<AuthService>();
    final socket = context.read<SocketService>();
    _myUid = auth.user?.username;
    if (_myUid == null || _myUid!.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    // Direct-message history and notification deep-links use the peer
    // username as the canonical conversation key. Groups retain their UID key.
    _chatId = widget.isGroup
        ? (widget.peer.uid.isNotEmpty ? widget.peer.uid : widget.peer.username)
        : widget.peer.username;
    final chatId = _chatId!;

    // Open the active socket target immediately. Waiting for local database
    // initialization before requesting history made the chat feel unresponsive
    // even when the server could return messages much sooner.
    final historyRequest = socket.openChat(
      chatId,
      const <Message>[],
      isGroup: widget.isGroup,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _fetchingFromServer = socket.messages.isEmpty;
      _historyLoadFailed = false;
    });

    // Keep the header, composer and loading shimmer visible while local cache
    // opens. Restoring an upload and the secondary indexed cache must not hold
    // the first usable chat frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_restorePendingAttachmentUpload());
    });

    final cacheWatch = Stopwatch()..start();
    List<Message> cachedMessages = const <Message>[];
    try {
      cachedMessages = await HybridDbService.getCachedMessages(chatId)
          .timeout(const Duration(seconds: 4), onTimeout: () => <Message>[]);
      final savedMessageId = widget.initialMessageId?.trim() ?? '';
      if (savedMessageId.isNotEmpty &&
          !cachedMessages.any((message) => message.id == savedMessageId)) {
        final savedMessage =
            await HybridDbService.getMessageById(savedMessageId);
        if (savedMessage != null &&
            (savedMessage.chatId.trim().isEmpty ||
                savedMessage.chatId.trim().toLowerCase() ==
                    chatId.trim().toLowerCase())) {
          cachedMessages = [...cachedMessages, savedMessage];
        }
      }
    } catch (error) {
      debugPrint('[NovynChat] Local message cache read failed: $error');
    }
    debugPrint(
        '[NovynPerf] chat_cache_ms=${cacheWatch.elapsedMilliseconds} count=${cachedMessages.length}');
    if (!mounted || _chatId != chatId) return;

    if (cachedMessages.isNotEmpty) {
      // Only add IDs that have not already arrived from the server. Server
      // versions win for duplicate IDs, preserving fresh reactions/statuses.
      socket.mergeCachedChatHistory(
        chatId,
        cachedMessages,
        isGroup: widget.isGroup,
      );
    }
    final hasLocalTimeline = socket.messages.isNotEmpty;
    setState(() {
      _fetchingFromServer =
          !hasLocalTimeline && !socket.activeChatHistoryReceived;
    });

    if (hasLocalTimeline) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _chatId == chatId) _jumpToLatestOnce();
      });
    }

    // Drift may contain additional retained rows not present in the fast
    // local cache. Hydrate it only after the first visible frame and cache merge.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _chatId != chatId) return;
      unawaited(Future<void>.delayed(const Duration(milliseconds: 240), () {
        if (mounted && _chatId == chatId) {
          unawaited(_hydrateIndexedCache(chatId, socket));
        }
      }));
    });

    try {
      final history = await historyRequest;
      if (!mounted || _chatId != chatId) return;

      if (history.isNotEmpty) {
        // The socket service has already merged these messages into the
        // active timeline. Persist the confirmed snapshot and reveal it.
        unawaited(HybridDbService.saveMessages(history));
        unawaited(HybridDbService.setLastSync(chatId, DateTime.now()));
        _jumpToLatestImmediately();
      } else if (socket.messages.isNotEmpty) {
        // A live message may have arrived while the history request was in flight.
        _jumpToLatestImmediately();
      }

      // Backfill older retained pages into local Hive/Drift in the
      // background. The visible timeline stays bounded to its current pages.
      unawaited(socket.backfillChatHistory(
        chatId,
        isGroup: widget.isGroup,
      ));

      socket.clearChatUnreadCount(widget.peer.username);
      final settings = context.read<SettingsService>();
      if (settings.readReceipts && !widget.isGroup) {
        unawaited(ApiService.markRead(chatId, _myUid!));
      }
    } catch (error) {
      debugPrint('[NovynChat] Conversation history load failed: $error');
      if (mounted && _chatId == chatId && socket.messages.isNotEmpty) {
        _jumpToLatestImmediately();
      }
    } finally {
      if (mounted && _chatId == chatId) {
        setState(() {
          _fetchingFromServer = false;
          _historyLoadFailed =
              socket.messages.isEmpty && !socket.activeChatHistoryReceived;
        });
      }
    }
    if (widget.initialMessageId?.isNotEmpty == true) {
      unawaited(_scrollToInitialMessage());
    }
  }

  Future<void> _retryChatHistory() async {
    final chatId = _chatId;
    if (chatId == null || chatId.isEmpty || _historyRetrying) return;
    final socket = context.read<SocketService>();
    setState(() {
      _historyRetrying = true;
      _historyLoadFailed = false;
      _fetchingFromServer = socket.messages.isEmpty;
    });

    try {
      if (!socket.isAuthenticated) {
        await socket.reconnectWithCurrentSession();
        for (var attempt = 0; attempt < 24; attempt++) {
          if (!mounted || socket.isAuthenticated) break;
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      if (!mounted) return;
      final history = await socket.openChat(
        chatId,
        List<Message>.from(socket.messages),
        isGroup: widget.isGroup,
      );
      if (!mounted) return;
      if (history.isNotEmpty) {
        unawaited(HybridDbService.saveMessages(history));
        unawaited(HybridDbService.setLastSync(chatId, DateTime.now()));
        _jumpToLatestImmediately();
      }
      unawaited(socket.backfillChatHistory(chatId, isGroup: widget.isGroup));
      socket.clearChatUnreadCount(widget.peer.username);
    } catch (error) {
      debugPrint('[NovynChat] Notification/history retry failed: $error');
    } finally {
      if (mounted) {
        setState(() {
          _historyRetrying = false;
          _fetchingFromServer = false;
          _historyLoadFailed =
              socket.messages.isEmpty && !socket.activeChatHistoryReceived;
        });
      }
    }
  }

  Future<void> _hydrateIndexedCache(String chatId, SocketService socket) async {
    final watch = Stopwatch()..start();
    try {
      final merged = await HybridDbService.getMessages(chatId);
      if (!mounted || _chatId != chatId || merged.isEmpty) return;
      // Do not let a late, potentially stale disk mirror overwrite newer
      // socket/server message state; only backfill IDs missing from memory.
      final existingIds = socket.messages.map((message) => message.id).toSet();
      final missing =
          merged.where((message) => !existingIds.contains(message.id)).toList();
      if (missing.isNotEmpty) socket.mergeChatHistory(missing);
      debugPrint(
          '[NovynPerf] chat_secondary_cache_ms=${watch.elapsedMilliseconds} backfilled=${missing.length}');
    } catch (error) {
      debugPrint('[NovynChat] Secondary cache hydration failed: $error');
    }
  }

  void _syncTypingAnimation() {
    if (!mounted) return;
    final shouldAnimate = _appIsForeground &&
        (_socketService.peerIsTyping ||
            _socketService.peerIsRecordingVoice ||
            _isRecordingVoice);
    if (shouldAnimate) {
      if (!_typingAnimation.isAnimating) _typingAnimation.repeat();
    } else if (_typingAnimation.isAnimating) {
      _typingAnimation.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appIsForeground = true;
      _syncTypingAnimation();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _appIsForeground = false;
      _typingAnimation.stop();
    }
  }

  @override
  void didChangeMetrics() {
    // Android reports several inset changes during one keyboard animation.
    // Coalesce them and only preserve the latest position when the user was
    // already at the bottom; never yank someone away from older messages.
    if (!_messageFocusNode.hasFocus || !_isNearLatest) return;
    _keyboardMetricsTimer?.cancel();
    _keyboardMetricsTimer = Timer(const Duration(milliseconds: 100), () {
      if (!mounted ||
          !_messageFocusNode.hasFocus ||
          !_isNearLatest ||
          !_scroll.hasClients ||
          !_scroll.position.hasContentDimensions) {
        return;
      }
      final position = _scroll.position;
      final target = position.maxScrollExtent;
      if ((target - position.pixels).abs() > 1) {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _typingAnimation.dispose();
    _voiceTimer?.cancel();
    _presenceTransitionTimer?.cancel();
    _lastSeenRefreshTimer?.cancel();
    _keyboardMetricsTimer?.cancel();
    final voiceRecorder = _voiceRecorder;
    if (voiceRecorder != null) {
      unawaited(() async {
        if (_isRecordingVoice) {
          try {
            await voiceRecorder.stop();
          } catch (_) {
            // The recorder may already have stopped during route teardown.
          }
        }
        await voiceRecorder.dispose();
      }());
    }
    _socketService.stopVoiceActivity();
    _socketService.removeListener(_syncTypingAnimation);
    _socketService.contacts.removeListener(_handlePeerPresenceChanged);
    _socketService.closeChat(notify: false);
    _scroll.removeListener(_onScroll);
    _ctrl.removeListener(_saveDraft);
    _ctrl.dispose();
    _messageFocusNode.dispose();
    _scroll.dispose();
    _audioPlayer?.dispose();
    _uploadProgressListenable.dispose();
    super.dispose();
  }

  Future<void> _saveMessage(Message message) async {
    final username = (_myUid ?? '').trim();
    final chatId = (_chatId ?? '').trim();
    if (username.isEmpty || chatId.isEmpty) {
      if (mounted) {
        NovynAlert.show(context, 'Sign in to save messages.');
      }
      return;
    }
    // Persist the full message before writing its Saved pointer, so the
    // profile can resolve and reopen it even if the chat is not in memory.
    await HybridDbService.saveMessage(message);
    final added = await SavedItemsService.save(
      username: username,
      messageId: message.id,
      chatId: chatId,
      isGroup: widget.isGroup,
      peerUid: widget.peer.uid,
      peerUsername: widget.peer.username,
      peerName: widget.peer.name,
      peerPhotoUrl: widget.peer.photoUrl,
    );
    if (!mounted) return;
    NovynAlert.show(
      context,
      added ? 'Saved to your collection.' : 'This message is already saved.',
      title: added ? 'Saved' : 'Already saved',
      icon: Icons.bookmark_added_rounded,
    );
  }

  void _startReply(dynamic message) {
    setState(() => _replyingTo = message);
    // Bring the composer into view and open the keyboard immediately after
    // the reply preview has been laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _messageFocusNode.requestFocus();
      _scrollToBottom(force: true);
    });
  }

  void _playSentSound() {
    // Audio plugin setup must never hold the composer or the next send.
    unawaited(() async {
      try {
        final player = _audioPlayerInstance;
        await player.setAudioContext(AudioContext(
          android: AudioContextAndroid(
            audioFocus: AndroidAudioFocus.none,
            usageType: AndroidUsageType.notification,
            contentType: AndroidContentType.sonification,
          ),
        ));
        await player.play(AssetSource('audio/message_sent.mp3'));
      } catch (error) {
        debugPrint('[NovynChat] Sent sound playback failed: $error');
      }
    }());
  }

  void _send() async {
    final text = _ctrl.text.trim();
    if (_sending || text.isEmpty || _myUid == null || _chatId == null) return;
    HapticService.vibrate(NovynHapticType.light, category: HapticCategory.chat);

    final socket = context.read<SocketService>();
    socket.stopTyping(widget.peer.uid, isGroup: widget.isGroup);
    _sending = true;
    try {
      // sendMessage adds its optimistic bubble synchronously before its first
      // network wait. Clear the composer now so the UI reacts to the tap
      // immediately, even when Android is still resuming the socket.
      final pendingSend = socket.sendMessage(
        text,
        widget.peer.uid.isNotEmpty ? widget.peer.uid : widget.peer.username,
        replyToId: _replyingTo?.id?.toString(),
        replyToText: _replyingTo?.text?.toString(),
        replyToSender: _replyingTo?.isFromMe == true ? 'You' : widget.peer.name,
        isGroup: widget.isGroup,
      );
      final optimisticMessageId = socket.messages.isNotEmpty
          ? socket.messages.last.id
          : null;

      if (mounted) {
        if (_ctrl.text.trim() == text) _ctrl.clear();
        DraftService.deleteDraft(_chatId!);
        setState(() => _replyingTo = null);
        _scrollToBottom();
      }

      await pendingSend;
      if (!mounted) return;
      if (optimisticMessageId != null &&
          socket.messageStatusFor(optimisticMessageId) != 'sending' &&
          socket.messageStatusFor(optimisticMessageId) != 'failed') {
        _playSentSound();
      }
    } catch (error) {
      if (mounted) {
        // Restore the failed text only when the user has not started another
        // draft; never overwrite newer text typed during reconnection.
        if (_ctrl.text.trim().isEmpty) _ctrl.text = text;
        NovynAlert.show(
          context,
          error is StateError
              ? error.message.toString()
              : error is TimeoutException
                  ? (error.message ??
                      'Message delivery was not confirmed. Check your connection.')
                  : 'Could not send message: $error',
          isError: true,
          title: 'Message not sent',
          icon: Icons.send_rounded,
          tone: NovynAlertTone.warning,
        );
      }
    } finally {
      _sending = false;
    }
  }

  // Open at the latest message with one post-layout jump. Repeated delayed
  // polling used to compete with ListView layout and count-driven auto-scroll.
  void _jumpToLatestOnce() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients ||
          !_scroll.position.hasContentDimensions) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
      _isNearLatest = true;
      if (_showJumpToLatest) setState(() => _showJumpToLatest = false);
    });
  }

  void _jumpToLatestImmediately() {
    _jumpToLatestOnce();
  }

  void _scrollToBottom({bool force = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients || !mounted) return;
      if (!force && !_isNearLatest) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
      if (_showJumpToLatest && mounted) {
        setState(() {
          _showJumpToLatest = false;
          _isNearLatest = true;
        });
      }
    });
  }

  void _jumpToLatest() {
    _isNearLatest = true;
    _scrollToBottom(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final socket = context.read<SocketService>();
    final snapshot = context.select<SocketService, _ChatContentSnapshot>(
      (service) => _ChatContentSnapshot(
        messages: service.messages,
        peerIsTyping: service.peerIsTyping,
        peerIsRecordingVoice: service.peerIsRecordingVoice,
        chatWallpaper: service.chatWallpaper,
        chatWallpaperReady: service.chatWallpaperReady,
      ),
    );
    final historyReceived = context.select<SocketService, bool>(
      (service) => service.activeChatHistoryReceived,
    );
    final messages = snapshot.messages;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: snapshot.chatWallpaperReady
                ? _wallpaperDecoration(snapshot.chatWallpaper)
                : BoxDecoration(
                    color: Theme.of(context).scaffoldBackgroundColor,
                  ),
          ),
        ),
        if (snapshot.chatWallpaperReady &&
            _isDinoChatTheme(snapshot.chatWallpaper))
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: SvgPicture.asset(
                  'assets/images/chat_theme_dino.svg',
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
        if (snapshot.chatWallpaperReady &&
            snapshot.chatWallpaper.trim().isEmpty)
          Positioned.fill(
            child: Builder(
              builder: (wallpaperContext) {
                final settings = wallpaperContext.watch<SettingsService>();
                final theme = Theme.of(wallpaperContext);
                final accent = settings.accentColorEnabled
                    ? Color(settings.accentColorValue)
                    : theme.colorScheme.primary;
                return Opacity(
                  opacity: theme.brightness == Brightness.dark ? 0.14 : 0.98,
                  child: SvgPicture.asset(
                    'assets/images/novyn_chat_wallpaper.svg',
                    fit: BoxFit.cover,
                    colorFilter: ColorFilter.mode(
                      accent.withValues(
                        alpha: theme.brightness == Brightness.dark ? 0.24 : 0.14,
                      ),
                      BlendMode.srcATop,
                    ),
                  ),
                );
              },
            ),
          ),
        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: _buildAppBar(socket),
          body: Container(
            color: Colors.transparent,
            child: Column(
              children: [
                // Keep the message timeline fixed during socket reconnects.
                // Outgoing bubbles retain their own sending and failed/retry indicators.
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _loading
                            ? Center(
                                child: CircularProgressIndicator(
                                    color: Theme.of(context).colorScheme.primary))
                            : messages.isEmpty
                                ? _fetchingFromServer
                                    ? _buildLoadingShimmer()
                                    : (_historyLoadFailed && !historyReceived)
                                        ? _buildHistoryLoadError()
                                        : _buildEmptyChat()
                                : _buildMessageList(
                                    messages,
                                    snapshot.peerIsTyping,
                                    peerIsRecordingVoice:
                                        snapshot.peerIsRecordingVoice,
                                    useDinoTheme:
                                        _isDinoChatTheme(snapshot.chatWallpaper),
                                  ),
                      ),
                      if (_showJumpToLatest && messages.isNotEmpty)
                        Positioned(
                          right: 18,
                          bottom: 18,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0.82, end: 1),
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutBack,
                            builder: (context, scale, child) => Transform.scale(
                              scale: scale,
                              child: child,
                            ),
                            child: Builder(
                              builder: (buttonContext) {
                                final dino = snapshot.chatWallpaperReady &&
                                    _isDinoChatTheme(snapshot.chatWallpaper);
                                final scheme = Theme.of(buttonContext).colorScheme;
                                final accent = dino
                                    ? _dinoChatAccent
                                    : snapshot.chatWallpaperReady
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant;
                                return Material(
                                  color: dino
                                      ? _dinoOutgoingBubble
                                      : snapshot.chatWallpaperReady
                                          ? scheme.surface
                                          : scheme.surfaceContainerHighest,
                                  elevation: 7,
                                  shape: const CircleBorder(),
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: _jumpToLatest,
                                    child: Container(
                                      width: 48,
                                      height: 48,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: dino
                                              ? _dinoChatAccent.withValues(alpha: .48)
                                              : accent.withValues(alpha: .18),
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.keyboard_double_arrow_down_rounded,
                                        color: accent,
                                        size: 25,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  left: false,
                  right: false,
                  child: _buildInputBar(socket),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool _isSameMinute(DateTime a, DateTime b) {
    final x = a.toLocal();
    final y = b.toLocal();
    return x.year == y.year &&
        x.month == y.month &&
        x.day == y.day &&
        x.hour == y.hour &&
        x.minute == y.minute;
  }

  PreferredSizeWidget _buildAppBar(SocketService socket) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final topInset = MediaQuery.paddingOf(context).top;
    const cardHeight = 48.0;
    const gapTop = 8.0;
    const gapBottom = 8.0;

    final peerStatusLabel = widget.isGroup
        ? (widget.peer.bio.isNotEmpty ? widget.peer.bio : 'Group conversation')
        : _peerStatusLabel();
    final peerStatusColor = widget.isGroup
        ? scheme.onSurfaceVariant
        : (_peerPresence == 'away'
            ? const Color(0xFFF59E0B)
            : (_peerPresence == 'busy' || _peerPresence == 'dnd'
                ? const Color(0xFFEC4899)
                : (_isOfflinePresenceState()
                    ? scheme.onSurfaceVariant
                    : const Color(0xFF16A34A))));

    final iconColor = isDark ? Colors.white : const Color(0xFF2D2942);
    final pillBg = isDark ? const Color(0xFF1B1A28) : Colors.white;
    final pillBorder = Border.all(
      color: scheme.outlineVariant.withValues(alpha: isDark ? .28 : .42),
      width: 1,
    );
    final pillShadow = [
      BoxShadow(
        color: isDark
            ? Colors.black26
            : scheme.primary.withValues(alpha: .045),
        blurRadius: 10,
        offset: const Offset(0, 3),
      ),
    ];

    Widget buildCirclePill({
      Key? key,
      required Widget child,
      required VoidCallback onTap,
      String? tooltip,
    }) {
      return Container(
        key: key,
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: pillBg,
          shape: BoxShape.circle,
          border: pillBorder,
          boxShadow: pillShadow,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Center(child: child),
          ),
        ),
      );
    }

    Widget buildContactPill() {
      return Container(
        height: 48,
        decoration: BoxDecoration(
          color: pillBg,
          borderRadius: BorderRadius.circular(24),
          border: pillBorder,
          boxShadow: pillShadow,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: _showContactInfo,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(5, 4, 14, 4),
              child: Row(
                children: [
                  Hero(
                    tag: 'avatar_${widget.peer.uid}',
                    child: UserAvatar(
                      name: widget.peer.name,
                      photoUrl: widget.peer.photoUrl,
                      radius: 19,
                      showOnlineIndicator: false,
                      isOnline: widget.isGroup ? false : _peerIsOnline,
                      presence: _peerPresence,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.peer.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                            height: 1.15,
                            color: isDark ? Colors.white : const Color(0xFF1E1C2A),
                          ),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          peerStatusLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 11.5,
                            height: 1.1,
                            fontWeight: FontWeight.w600,
                            color: peerStatusColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget buildCallsPill() {
      return Container(
        height: 48,
        decoration: BoxDecoration(
          color: pillBg,
          borderRadius: BorderRadius.circular(24),
          border: pillBorder,
          boxShadow: pillShadow,
        ),
        child: Material(
          color: Colors.transparent,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(24)),
                onTap: () => _startCall('voice'),
                child: Container(
                  width: 42,
                  height: 48,
                  alignment: Alignment.center,
                  child: Icon(
                    LucideIcons.phone,
                    size: 18,
                    color: iconColor,
                  ),
                ),
              ),
              Container(
                width: 1,
                height: 18,
                color: isDark ? Colors.white24 : const Color(0xFFE6E2F0),
              ),
              InkWell(
                borderRadius: const BorderRadius.horizontal(right: Radius.circular(24)),
                onTap: () => _startCall('video'),
                child: Container(
                  width: 42,
                  height: 48,
                  alignment: Alignment.center,
                  child: Icon(
                    LucideIcons.video,
                    size: 19,
                    color: iconColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return PreferredSize(
      preferredSize: Size.fromHeight(topInset + gapTop + cardHeight + gapBottom),
      child: ColoredBox(
        // Use the same wallpaper canvas behind the header and composer.
        // A subtle veil preserves status-bar and header-control contrast.
        color: isDark
            ? Colors.black.withValues(alpha: .12)
            : Colors.white.withValues(alpha: .20),
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, topInset + gapTop, 12, gapBottom),
          child: Row(
            children: [
              buildCirclePill(
                onTap: () => Navigator.pop(context),
                tooltip: 'Back',
                child: Icon(
                  LucideIcons.chevronLeft,
                  size: 22,
                  color: iconColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: buildContactPill(),
              ),
              const SizedBox(width: 8),
              if (!widget.isGroup) ...[
                buildCallsPill(),
                const SizedBox(width: 8),
              ],
              buildCirclePill(
                key: _headerMenuButtonKey,
                onTap: _showHeaderMenu,
                tooltip: 'More options',
                child: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: iconColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showHeaderMenu() async {
    final buttonContext = _headerMenuButtonKey.currentContext;
    if (buttonContext == null || !mounted) return;
    final box = buttonContext.findRenderObject() as RenderBox?;
    if (box == null) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;

    final selected = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close menu',
      barrierColor: Colors.black.withValues(alpha: .14),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, _, __) => _ChatMenuPopover(
        anchor: anchor,
        isGroup: widget.isGroup,
        peerName: widget.peer.name,
        photoUrl: widget.peer.photoUrl,
        muted: _peerMuted,
        blocked: _isPeerBlocked(),
      ),
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeIn,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: .92, end: 1).animate(curved),
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
    );

    if (!mounted || selected == null) return;
    switch (selected) {
      case 'info':
        _showContactInfo();
        break;
      case 'search':
        showSearch<String>(
          context: context,
          delegate: _MessageSearchDelegate(peer: widget.peer),
        );
        break;
      case 'shared':
        _showSharedMedia();
        break;
      case 'mute':
        await _toggleMute();
        break;
      case 'mute-on':
        await _setPeerMuted(true);
        break;
      case 'mute-off':
        await _setPeerMuted(false);
        break;
      case 'wallpaper':
        _showWallpaperPicker();
        break;
      case 'export':
        _exportChat();
        break;
      case 'clear':
        _confirmClearChat();
        break;
      case 'block':
        _confirmToggleBlock();
        break;
    }
  }

  Widget _buildHistoryLoadError() {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 34,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              'Couldn’t load messages',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Your conversation is safe. Check your connection and retry.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                height: 1.35,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _historyRetrying ? null : _retryChatHistory,
              icon: _historyRetrying
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 18),
              label: Text(_historyRetrying ? 'Retrying' : 'Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyChat() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final accent = scheme.primary;
    final accentSoft = Color.lerp(
      accent,
      scheme.surface,
      dark ? .72 : .88,
    )!;
    final accentTint = Color.lerp(
      accent,
      scheme.surface,
      dark ? .82 : .93,
    )!;
    final ringColor = Color.lerp(
      accent,
      scheme.surface,
      dark ? .70 : .82,
    )!;

    Widget quickAction({
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: Material(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Container(
              height: 126,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: .30),
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: dark ? .035 : .045),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: accentTint,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(icon, color: accent, size: 21),
                  ),
                  const Spacer(),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 10.8,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 650;
        final illustrationSize = compact ? 146.0 : 158.0;
        final minHeight = constraints.maxHeight.isFinite
            ? math.max(0.0, constraints.maxHeight - 12).toDouble()
            : 0.0;
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: ClampingScrollPhysics(),
          ),
          padding: EdgeInsets.fromLTRB(16, compact ? 2 : 8, 16, 10),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: illustrationSize,
                  height: illustrationSize,
                  child: CustomPaint(
                    painter: _ChatEmptyRingsPainter(ring: ringColor),
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: scheme.surface,
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(
                                alpha: dark ? .13 : .07,
                              ),
                              blurRadius: 16,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: UserAvatar(
                          name: widget.peer.name,
                          photoUrl: widget.peer.photoUrl,
                          radius: compact ? 43 : 48,
                          showOnlineIndicator: !widget.isGroup,
                          isOnline: widget.peer.isOnline,
                          presence: widget.peer.status,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                Text(
                  widget.peer.name,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: compact ? 21 : 23,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.55,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.isGroup
                      ? 'Group conversation'
                      : '@${widget.peer.username}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: accentSoft,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        widget.isGroup
                            ? Icons.groups_rounded
                            : Icons.lock_outline_rounded,
                        color: accent,
                        size: 15,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        widget.isGroup
                            ? 'Group conversation'
                            : 'End-to-end encrypted',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: compact ? 12 : 16),
                Text(
                  'No messages yet. Start with something quick.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    quickAction(
                      icon: Icons.waving_hand_rounded,
                      title: 'Wave hello',
                      subtitle: 'Break the ice with a wave',
                      onTap: () {
                        unawaited(context.read<SocketService>().sendMessage(
                              '👋',
                              widget.peer.uid.isNotEmpty
                                  ? widget.peer.uid
                                  : widget.peer.username,
                              isGroup: widget.isGroup,
                            ));
                      },
                    ),
                    const SizedBox(width: 10),
                    quickAction(
                      icon: Icons.gif_box_rounded,
                      title: 'Send a GIF',
                      subtitle: 'Pick something fun',
                      onTap: _showGifPicker,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Shown when cache is empty and we're waiting for the first API response.
  /// Looks like message bubbles so the transition is smooth.
  Widget _buildLoadingShimmer() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = scheme.surfaceContainerHighest;
    final highlight = Color.lerp(
      base,
      scheme.primary,
      theme.brightness == Brightness.dark ? .10 : .045,
    )!;

    Widget shimmerBox(
        {double width = 200, double height = 40, bool fromMe = false}) {
      return Align(
        alignment: fromMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: width,
          height: height,
          margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(fromMe ? 18 : 4),
              bottomRight: Radius.circular(fromMe ? 4 : 18),
            ),
          ),
          child: ShaderMask(
            shaderCallback: (bounds) => LinearGradient(
              colors: [base, highlight, base],
              stops: const [0.0, 0.5, 1.0],
            ).createShader(bounds),
            child: Container(color: Colors.white),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      physics: const NeverScrollableScrollPhysics(),
      children: [
        shimmerBox(width: 180, height: 44, fromMe: false),
        shimmerBox(width: 240, height: 44, fromMe: true),
        shimmerBox(width: 140, height: 36, fromMe: false),
        shimmerBox(width: 200, height: 60, fromMe: true),
        shimmerBox(width: 160, height: 44, fromMe: false),
        shimmerBox(width: 220, height: 36, fromMe: true),
      ],
    );
  }

  int _lastMessageCount = 0;
  bool _initialTimelineBuild = true;
  List<Message>? _timelineSource;
  List<int> _timelineIndices = const <int>[];
  Map<String, int> _timelineChildIndices = const <String, int>{};

  Widget _buildMessageList(
    List<Message> messages,
    bool peerIsTyping, {
    bool peerIsRecordingVoice = false,
    bool useDinoTheme = false,
  }) {
    if (_initialTimelineBuild) {
      // First cached/server timeline render is initial content, not new messages.
      _initialTimelineBuild = false;
      _lastMessageCount = messages.length;
    } else if (messages.length > _lastMessageCount) {
      final addedMessages = messages.length - _lastMessageCount;
      _lastMessageCount = messages.length;
      if (_suppressNextCountScroll) {
        _suppressNextCountScroll = false;
      } else if (_isNearLatest || addedMessages == messages.length) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _scrollToBottom(force: true));
      } else if (mounted && !_showJumpToLatest) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _showJumpToLatest = true);
        });
      }
    }
    _updateTimelineIndex(messages);
    final timelineIndices = _timelineIndices;
    if (peerIsTyping && _isNearLatest) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _scrollToBottom(force: true));
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 18),
      itemCount: timelineIndices.length +
          1 +
          (peerIsTyping || peerIsRecordingVoice ? 1 : 0),
      // Preserve keyed message state when older history is prepended. Only
      // rows that explicitly request keep-alive retain state off-screen.
      findChildIndexCallback: (key) {
        if (key is ValueKey<String>) {
          return _timelineChildIndices[key.value];
        }
        return null;
      },
      addAutomaticKeepAlives: true,
      addRepaintBoundaries: true,
      cacheExtent: 250,
      itemBuilder: (context, i) {
        // Top item: loading indicator or "start of conversation"
        if (i == 0) {
          if (_loadingOlder) {
            return Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            );
          }
          if (!_hasMore) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Start of conversation',
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            );
          }
          return const SizedBox(height: 8);
        }

        final timelinePosition = i - 1;
        if ((peerIsTyping || peerIsRecordingVoice) &&
            timelinePosition == timelineIndices.length) {
          return _buildTypingIndicator(
            isVoiceRecording: peerIsRecordingVoice,
          );
        }
        final timelineItem = timelineIndices[timelinePosition];
        if (timelineItem < 0) {
          final dateMessageIndex = -timelineItem - 1;
          return _buildDateSeparator(messages[dateMessageIndex].createdAt);
        }
        final msgIndex = timelineItem;
        final current = messages[msgIndex];
        final game = current.game;
        final isPendingDirectGameInvite = !widget.isGroup &&
            game is Map &&
            (game as Map)['state']?.toString() == 'in_progress' &&
            (game as Map)['lastMoveBy'] == null;
        if (isPendingDirectGameInvite) return const SizedBox.shrink();
        final next = msgIndex + 1 < messages.length ? messages[msgIndex + 1] : null;
        // last bubble of a run from the same sender
        final lastInGroup = next == null ||
            next.isFromMe != current.isFromMe ||
            (widget.isGroup && next.senderId != current.senderId);
        return Selector<SocketService, String>(
          key: ValueKey<String>(current.id),
          selector: (_, service) => service.messageStatusFor(current.id),
          builder: (context, messageStatus, _) {
            // Compute metadata from the selected status so a failed-send
            // transition updates only this bubble rather than the whole list.
            final showMeta = lastInGroup ||
                next == null ||
                !_isSameMinute(current.createdAt, next.createdAt) ||
                (current.reactions ?? {}).isNotEmpty ||
                (current.isFromMe && messageStatus == 'failed');
            return _SwipeToReply(
              onSwipe: () => _startReply(current),
              child: _MessageBubble(
                key: current.id == widget.initialMessageId
                    ? _initialMessageKey
                    : null,
                message: current,
                scrollController: _scroll,
                showAvatar: !current.isFromMe && lastInGroup,
                showMeta: showMeta,
                peer: widget.peer,
                isGroup: widget.isGroup,
                messageStatus: messageStatus,
                myUid: _myUid ?? '',
                quickEmojis: _quickEmojis,
                useDinoTheme: useDinoTheme,
                onReply: _startReply,
                onForward: _showForwardDialog,
                onOpenMedia: _openChatMedia,
                onSave: (message) => unawaited(_saveMessage(message)),
              ),
            );
          },
        );
      },
    );
  }

  void _updateTimelineIndex(List<Message> messages) {
    final previous = _timelineSource;
    final canAppend = previous != null &&
        messages.length > previous.length &&
        (previous.isEmpty ||
            (messages.first.id == previous.first.id &&
                messages[previous.length - 1].id == previous.last.id));

    if (canAppend) {
      // Incoming and optimistic messages are appended to the active timeline.
      // Extend the existing indexes in place instead of rescanning every old
      // message and rebuilding the entire keyed-child map on each send.
      for (var index = previous.length; index < messages.length; index++) {
        if (index == 0 ||
            !_isSameChatDay(
                messages[index - 1].createdAt, messages[index].createdAt)) {
          _timelineIndices.add(-index - 1);
        }
        _timelineIndices.add(index);
        _timelineChildIndices[messages[index].id] = _timelineIndices.length;
      }
      _timelineSource = messages;
      return;
    }

    final sameTimelineShape = previous != null &&
        messages.length == previous.length &&
        (messages.isEmpty ||
            (messages.first.id == previous.first.id &&
                messages.last.id == previous.last.id));
    if (sameTimelineShape) {
      // Edits, reactions, and optimistic-to-server ID replacements do not
      // change row positions or date separators.
      _timelineSource = messages;
      return;
    }

    // A prepend, deletion, or reorder is uncommon and needs a full rebuild.
    final indices = <int>[];
    final childIndices = <String, int>{};
    for (var index = 0; index < messages.length; index++) {
      if (index == 0 ||
          !_isSameChatDay(
              messages[index - 1].createdAt, messages[index].createdAt)) {
        indices.add(-index - 1);
      }
      indices.add(index);
      childIndices[messages[index].id] = indices.length;
    }
    _timelineSource = messages;
    _timelineIndices = indices;
    _timelineChildIndices = childIndices;
  }

  bool _isSameChatDay(DateTime first, DateTime second) {
    final a = first.toLocal();
    final b = second.toLocal();
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  Widget _buildDateSeparator(DateTime value) {
    final local = value.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final messageDay = DateTime(local.year, local.month, local.day);
    final scheme = Theme.of(context).colorScheme;
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final label = messageDay == today
        ? 'Today'
        : messageDay == today.subtract(const Duration(days: 1))
            ? 'Yesterday'
            : '${months[local.month - 1]} ${local.day}, ${local.year}';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTypingIndicator({bool isVoiceRecording = false}) {
    final scheme = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      builder: (context, progress, child) => Opacity(
        opacity: progress,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - progress)),
          child: child,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 4, top: 5, bottom: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            UserAvatar(
                name: widget.peer.name,
                photoUrl: widget.peer.photoUrl,
                radius: 13),
            const SizedBox(width: 8),
            Container(
              width: isVoiceRecording ? 170 : 58,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(17),
                  topRight: Radius.circular(17),
                  bottomRight: Radius.circular(17),
                  bottomLeft: Radius.circular(5),
                ),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 10,
                      offset: const Offset(0, 3)),
                ],
              ),
              child: isVoiceRecording
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedBuilder(
                          animation: _typingAnimation,
                          builder: (context, child) => Transform.scale(
                            scale: .85 + (_typingAnimation.value * .3),
                            child: Icon(
                              Icons.mic_rounded,
                              size: 17,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Recording voice',
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 30,
                          height: 18,
                          child: AnimatedBuilder(
                            animation: _typingAnimation,
                            builder: (context, child) => Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: List.generate(4, (index) {
                                final wave = math
                                    .sin(
                                      (_typingAnimation.value * math.pi * 2) +
                                          (index * .9),
                                    )
                                    .abs();
                                return Container(
                                  width: 3,
                                  height: 4 + (wave * 12),
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                );
                              }),
                            ),
                          ),
                        ),
                      ],
                    )
                  : AnimatedBuilder(
                      animation: _typingAnimation,
                      builder: (context, _) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: List.generate(3, (index) {
                          final phase =
                              (_typingAnimation.value + index * .22) % 1.0;
                          final wave = math.sin(phase * math.pi * 2);
                          final lift = (wave + 1) / 2;
                          return Padding(
                            padding: EdgeInsets.only(right: index == 2 ? 0 : 5),
                            child: Transform.translate(
                              offset: Offset(0, -4 * lift),
                              child: Opacity(
                                opacity: .45 + .55 * lift,
                                child: Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _loadQuickEmojis() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(quickReactionEmojisPreferenceKey);
    if (!mounted) return;
    setState(() => _quickEmojis = normalizeQuickReactionEmojis(saved));
  }

  void _insertQuickEmoji(String emoji) {
    _insertEmojiText(novynCustomEmojis[emoji] ?? emoji);
  }

  void _insertEmojiText(String glyph) {
    final current = _ctrl.value;
    final selection = current.selection;
    final start = selection.isValid
        ? selection.start.clamp(0, current.text.length).toInt()
        : current.text.length;
    final end = selection.isValid
        ? selection.end.clamp(start, current.text.length).toInt()
        : current.text.length;
    final updated = current.text.replaceRange(start, end, glyph);
    _ctrl.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + glyph.length),
    );
    setState(() {});
  }

  Future<void> _showQuickEmojiPicker() async {
    final shouldRestoreKeyboard = _messageFocusNode.hasFocus;
    _messageFocusNode.unfocus();

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        final media = MediaQuery.of(sheetContext);
        final pickerHeight = math.min(
          440.0,
          math.max(300.0, media.size.height - media.padding.vertical - 28),
        ).toDouble();

        return SafeArea(
          child: Container(
            height: pickerHeight,
            margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(26),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .18),
                  blurRadius: 24,
                  offset: const Offset(0, -5),
                ),
              ],
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.emoji_emotions_outlined,
                        color: scheme.primary,
                        size: 21,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'Emoji',
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close emoji picker',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: Icon(
                          Icons.keyboard_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_quickEmojis.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'NOVYN QUICK EMOJIS',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 9,
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.w800,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 45,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      scrollDirection: Axis.horizontal,
                      itemCount: _quickEmojis.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final emojiKey = _quickEmojis[index];
                        final glyph = novynCustomEmojis[emojiKey] ?? emojiKey;
                        return Material(
                          color: scheme.primary.withValues(alpha: .08),
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              HapticService.vibrate(
                                NovynHapticType.selection,
                                category: HapticCategory.chat,
                              );
                              _insertQuickEmoji(emojiKey);
                            },
                            child: SizedBox(
                              width: 44,
                              child: Center(
                                child: Text(
                                  glyph,
                                  style: const TextStyle(fontSize: 25),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 7),
                  Divider(
                    height: 1,
                    color: scheme.outlineVariant.withValues(alpha: .45),
                  ),
                ],
                Expanded(
                  child: EmojiPicker(
                    onEmojiSelected: (category, emoji) {
                      _insertEmojiText(emoji.emoji);
                    },
                    config: Config(
                      height: null,
                      checkPlatformCompatibility: true,
                      viewOrderConfig: const ViewOrderConfig(
                        top: EmojiPickerItem.searchBar,
                        middle: EmojiPickerItem.emojiView,
                        bottom: EmojiPickerItem.categoryBar,
                      ),
                      emojiViewConfig: EmojiViewConfig(
                        columns: 8,
                        emojiSizeMax: 27,
                        backgroundColor: scheme.surface,
                        verticalSpacing: 5,
                        horizontalSpacing: 2,
                        gridPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                      ),
                      skinToneConfig: const SkinToneConfig(
                        rememberSkinTone: true,
                      ),
                      categoryViewConfig: CategoryViewConfig(
                        backgroundColor: scheme.surface,
                        dividerColor: Colors.transparent,
                        indicatorColor: scheme.primary,
                        iconColor: scheme.onSurfaceVariant,
                        iconColorSelected: scheme.primary,
                        tabBarHeight: 46,
                      ),
                      bottomActionBarConfig: BottomActionBarConfig(
                        backgroundColor: scheme.surface,
                        buttonIconColor: scheme.onSurfaceVariant,
                      ),
                      searchViewConfig: SearchViewConfig(
                        backgroundColor: scheme.surface,
                        buttonIconColor: scheme.onSurfaceVariant,
                        hintText: 'Search emoji',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (mounted && shouldRestoreKeyboard) {
      _messageFocusNode.requestFocus();
    }
  }

  Widget _buildInputBar(SocketService socket) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final chatWallpaperReady = socket.chatWallpaperReady;
    final useDinoTheme =
        chatWallpaperReady && _isDinoChatTheme(socket.chatWallpaper);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_uploadingAttachment)
          ValueListenableBuilder<double>(
            valueListenable: _uploadProgressListenable,
            builder: (context, uploadProgress, _) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(
                          minHeight: 3,
                          value: uploadProgress > 0 ? uploadProgress : null,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          uploadProgress > 0
                              ? 'Uploading ${(uploadProgress * 100).round()}%'
                              : 'Preparing upload…',
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 10,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_canCancelAttachmentUpload && uploadProgress < 1)
                    TextButton(
                      onPressed: () =>
                          setState(() => _cancelUploadRequested = true),
                      child: const Text('Cancel'),
                    )
                  else if (_uploadingAttachment && uploadProgress >= 1)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'Finishing…',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 10,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (!_uploadingAttachment && _retryAttachment != null)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 7, 12, 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(Icons.cloud_upload_outlined,
                    size: 18, color: theme.colorScheme.error),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Upload paused. File is ready to retry.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontFamily: 'PlusJakartaSans', fontSize: 11),
                  ),
                ),
                TextButton(
                  onPressed: _retryFailedAttachmentUpload,
                  child: const Text('Retry'),
                ),
                IconButton(
                  tooltip: 'Discard upload',
                  visualDensity: VisualDensity.compact,
                  onPressed: _discardPendingAttachmentUpload,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
        if (_isRecordingVoice)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary
                  .withValues(alpha: isDark ? .15 : .07),
              borderRadius: BorderRadius.circular(17),
              border: Border.all(
                  color: theme.colorScheme.primary.withValues(alpha: .20)),
            ),
            child: Row(
              children: [
                AnimatedBuilder(
                  animation: _typingAnimation,
                  builder: (context, child) => Transform.scale(
                    scale: .94 + (_typingAnimation.value * .12),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: .14),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.mic_rounded,
                          color: theme.colorScheme.primary, size: 19),
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          AnimatedBuilder(
                            animation: _typingAnimation,
                            builder: (context, child) => Transform.scale(
                              scale: .85 + (_typingAnimation.value * .3),
                              child: Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.error.withValues(
                                    alpha: .55 + (_typingAnimation.value * .45),
                                  ),
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: theme.colorScheme.error.withValues(
                                        alpha: .15 +
                                            (_typingAnimation.value * .25),
                                      ),
                                      blurRadius:
                                          3 + (_typingAnimation.value * 3),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text('Recording voice',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.onSurface,
                              )),
                          const SizedBox(width: 8),
                          Text(_formatVoiceDuration(_voiceSeconds),
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.primary,
                              )),
                        ],
                      ),
                      const SizedBox(height: 7),
                      AnimatedBuilder(
                        animation: _typingAnimation,
                        builder: (context, child) => Row(
                          children: List.generate(18, (index) {
                            final wave = math
                                .sin(
                                  (_typingAnimation.value * math.pi * 2) +
                                      (index * .58),
                                )
                                .abs();
                            return Expanded(
                              child: Container(
                                height: 4 + (wave * 11),
                                margin:
                                    const EdgeInsets.symmetric(horizontal: 1.2),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary
                                      .withValues(alpha: .30 + (wave * .65)),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            );
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Discard voice recording',
                  visualDensity: VisualDensity.compact,
                  onPressed: _cancelVoiceNote,
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 20, color: theme.colorScheme.error),
                ),
                Text('Tap stop to send',
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurfaceVariant,
                    )),
              ],
            ),
          ),
        // ── Reply preview bar ──────────────────────────────────────
        if (_replyingTo != null)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: theme.colorScheme.primary.withValues(alpha: 0.16)),
            ),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 36,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _replyingTo!.isFromMe ? 'You' : widget.peer.name,
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      Text(
                        (_replyingTo!.text?.toString().trim().isNotEmpty ==
                                true)
                            ? _replyingTo!.text.toString()
                            : 'Attachment',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          color: Color(0xFF94A3B8),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded,
                      size: 18, color: Color(0xFF94A3B8)),
                  tooltip: 'Cancel reply',
                  onPressed: () {
                    setState(() => _replyingTo = null);
                    _messageFocusNode.requestFocus();
                  },
                ),
              ],
            ),
          ),

        // ── Main input row ─────────────────────────────────────────
        Container(
          // Keep the composer surface transparent so the chat wallpaper
          // continues behind it instead of painting a full-width opaque strip.
          decoration: const BoxDecoration(color: Colors.transparent),
          padding: EdgeInsets.fromLTRB(12, 10, 12,
              MediaQuery.of(context).viewInsets.bottom > 0 ? 10 : 12),
          child: Row(
            // Keep the action buttons pinned to the bottom typing baseline.
            // The multiline field grows upward without moving either button.
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Keep the attachment control pinned to the same bottom
              // baseline as the send button while the text field grows upward.
              SizedBox(
                width: 52,
                height: 50,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: _AttachmentButton(
                    onSelected: _handleAttachment,
                    iconColor: useDinoTheme
                        ? _dinoChatAccent
                        : chatWallpaperReady
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Standalone message field.
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                  decoration: BoxDecoration(
                    color: useDinoTheme
                        ? _dinoIncomingBubble.withValues(alpha: .94)
                        : isDark
                            ? theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: .42)
                            : theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: .62),
                    borderRadius: BorderRadius.circular(25),
                    border: Border.all(
                      color: useDinoTheme
                          ? _dinoChatAccent.withValues(alpha: .48)
                          : theme.colorScheme.outlineVariant
                              .withValues(alpha: .55),
                      width: useDinoTheme ? 1.4 : 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: useDinoTheme
                            ? _dinoChatAccent.withValues(alpha: .08)
                            : chatWallpaperReady
                                ? const Color(0xFF3F358B)
                                    .withValues(alpha: isDark ? 0.0 : 0.06)
                                : theme.colorScheme.onSurfaceVariant
                                    .withValues(alpha: .025),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // Text field
                      Expanded(
                        child: TextField(
                          controller: _ctrl,
                          focusNode: _messageFocusNode,
                          maxLines: 4,
                          minLines: 1,
                          textInputAction:
                              context.read<SettingsService>().chatEnterToSend
                                  ? TextInputAction.send
                                  : TextInputAction.newline,
                          cursorColor: useDinoTheme
                              ? _dinoChatAccent
                              : chatWallpaperReady
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize:
                                15 * context.watch<SettingsService>().fontSize,
                            color: useDinoTheme
                                ? _dinoChatInk
                                : theme.colorScheme.onSurface,
                          ),
                          onChanged: (v) {
                            // Typing only updates the composer and socket
                            // presence; it must not rebuild the chat timeline.
                            if (v.isNotEmpty) {
                              socket.startTyping(widget.peer.uid,
                                  isGroup: widget.isGroup);
                            } else {
                              socket.stopTyping(widget.peer.uid,
                                  isGroup: widget.isGroup);
                            }
                          },
                          onSubmitted: (_) {
                            if (context.read<SettingsService>().chatEnterToSend)
                              _send();
                          },
                          decoration: InputDecoration(
                            hintText: 'Message...',
                            hintStyle: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              color: useDinoTheme
                                  ? _dinoChatMeta
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 14),
                            suffixIcon: IconButton(
                              tooltip: 'Add emoji',
                              visualDensity: VisualDensity.compact,
                              onPressed: _showQuickEmojiPicker,
                              icon: Icon(
                                Icons.emoji_emotions_outlined,
                                size: 19,
                                color: useDinoTheme
                                    ? _dinoChatAccent
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 8),

              // ── Mic / Send button ──────────────────────────────────────
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _ctrl,
                builder: (context, editingValue, _) {
                  final hasText = editingValue.text.trim().isNotEmpty;
                  return GestureDetector(
                    onTap: _uploadingAttachment
                        ? null
                        : hasText
                            ? _send
                            : _isRecordingVoice
                                ? _stopVoiceNote
                                : _startVoiceNote,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeInOut,
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: useDinoTheme
                              ? [
                                  _dinoChatAccent,
                                  Color.lerp(_dinoChatAccent, Colors.black, .12)!,
                                ]
                              : !chatWallpaperReady
                                  ? [
                                      theme.colorScheme.surfaceContainerHighest,
                                      theme.colorScheme.surface,
                                    ]
                                  : hasText
                                      ? [
                                          theme.colorScheme.primary,
                                          Color.lerp(theme.colorScheme.primary,
                                              Colors.black, 0.14)!
                                        ]
                                      : [
                                          theme.colorScheme.primary,
                                          Color.lerp(theme.colorScheme.primary,
                                              Colors.black, 0.10)!
                                        ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: (useDinoTheme
                                    ? _dinoChatAccent
                                    : chatWallpaperReady
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurfaceVariant)
                                .withValues(alpha: _isRecordingVoice ? 0.28 : 0.20),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        transitionBuilder: (child, anim) => ScaleTransition(
                          scale: anim,
                          child: child,
                        ),
                        child: Icon(
                          hasText
                              ? Icons.send_rounded
                              : (_isRecordingVoice
                                  ? Icons.stop_rounded
                                  : Icons.mic_rounded),
                          key: ValueKey('$hasText-$_isRecordingVoice'),
                          color: chatWallpaperReady
                              ? Colors.white
                              : theme.colorScheme.onSurfaceVariant,
                          size: 21,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ), // close Container (main input row)
      ], // close Column children
    ); // close Column
  }

  Future<void> _handleAttachment(String type) async {
    if (_uploadingAttachment) return;
    if (_retryAttachment != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Retry or discard the paused upload first.'),
        ),
      );
      return;
    }
    if (type.toLowerCase() == 'gifs' || type.toLowerCase() == 'stickers') {
      await _showGifPicker(
          type: type.toLowerCase() == 'stickers' ? 'stickers' : 'gifs');
      return;
    }
    if (type.toLowerCase() == 'poll') {
      await _showCreatePollDialog();
      return;
    }
    if (type.toLowerCase() == 'riddle') {
      await _showCreateRiddleDialog();
      return;
    }
    if (type.toLowerCase() == 'games') {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Open the Games tab to choose a game and start a match.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    try {
      Uint8List? bytes;
      String filename = 'attachment';
      String mime = 'application/octet-stream';
      if (type.toLowerCase() == 'camera' ||
          type.toLowerCase().contains('photo') ||
          type.toLowerCase().contains('image') ||
          type.toLowerCase().contains('video')) {
        final picked = type.toLowerCase() == 'camera'
            ? await _imagePicker.pickImage(source: ImageSource.camera)
            : await _imagePicker.pickMedia();
        if (picked == null) return;
        bytes = await picked.readAsBytes();
        filename = picked.name;
        mime = _mimeForFile(filename);
        if (mime == 'application/octet-stream') {
          mime = 'image/jpeg';
        }
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: type.toLowerCase() == 'sound' ? FileType.audio : FileType.any,
          withData: true,
        );
        if (result == null || result.files.isEmpty) return;
        final file = result.files.single;
        bytes = file.bytes;
        filename = file.name;
        mime = _mimeForFile(filename);
      }
      if (bytes == null || bytes.isEmpty)
        throw StateError('Could not read the selected file.');
      if (bytes.length > 15 * 1024 * 1024) {
        throw StateError('Choose a file smaller than 15 MB.');
      }
      if (!mounted) return;
      final selectedBytes = bytes;

      // Preview the selected item before uploading so an accidental large
      // attachment can be cancelled without consuming data or storage.
      final isImage = mime.startsWith('image/');
      final isVideo = mime.startsWith('video/');
      final shouldSend = await showDialog<bool>(
        context: context,
        builder: (previewContext) {
          final scheme = Theme.of(previewContext).colorScheme;
          final sizeLabel = selectedBytes.length < 1024 * 1024
              ? '${(selectedBytes.length / 1024).toStringAsFixed(0)} KB'
              : '${(selectedBytes.length / (1024 * 1024)).toStringAsFixed(1)} MB';
          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            title: const Text('Review attachment',
                style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontWeight: FontWeight.w800)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isImage)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.memory(
                      selectedBytes,
                      height: 190,
                      width: double.infinity,
                      // Decode only enough pixels for the compact review card.
                      cacheHeight:
                          (190 * MediaQuery.devicePixelRatioOf(previewContext))
                              .round(),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        height: 120,
                        alignment: Alignment.center,
                        color: scheme.surfaceContainerHighest,
                        child:
                            const Icon(Icons.broken_image_outlined, size: 36),
                      ),
                    ),
                  )
                else
                  Container(
                    height: 112,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: .08),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      isVideo
                          ? Icons.play_circle_outline_rounded
                          : mime.startsWith('audio/')
                              ? Icons.headphones_rounded
                              : Icons.insert_drive_file_rounded,
                      size: 46,
                      color: scheme.primary,
                    ),
                  ),
                const SizedBox(height: 12),
                Text(filename,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('$sizeLabel · ${mime.toUpperCase()}',
                    style: TextStyle(
                        fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(previewContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(previewContext, true),
                child: const Text('Send'),
              ),
            ],
          );
        },
      );
      if (shouldSend != true || !mounted) return;
      setState(() {
        _uploadingAttachment = true;
        _uploadProgress = 0;
        _uploadProgressListenable.value = 0;
        _cancelUploadRequested = false;
        _canCancelAttachmentUpload = true;
      });

      // Apply the selected Data & Storage photo-quality preference to actual
      // image bytes before upload. Non-image attachments are never recompressed.
      if (mime.startsWith('image/') &&
          !filename.toLowerCase().endsWith('.gif')) {
        final quality = context.read<SettingsService>().photoQuality;
        final jpegQuality = quality == 'low'
            ? 55
            : quality == 'medium'
                ? 75
                : 90;
        final compressed = await FlutterImageCompress.compressWithList(
          bytes,
          minWidth: quality == 'low' ? 1280 : 1920,
          minHeight: quality == 'low' ? 1280 : 1920,
          quality: jpegQuality,
          format: CompressFormat.jpeg,
        );
        if (compressed.isNotEmpty) {
          bytes = compressed;
          final dot = filename.lastIndexOf('.');
          final stem = dot > 0 ? filename.substring(0, dot) : filename;
          filename = '$stem.jpg';
          mime = 'image/jpeg';
        }
      }
      final attachmentMime = mime;
      final originalSize = bytes.length;
      final recipient = widget.peer.uid.isNotEmpty
          ? widget.peer.uid
          : widget.peer.username;
      var uploadBytes = bytes;
      final encryptionMetadata = <String, dynamic>{};
      if (!widget.isGroup) {
        final prepared = await context.read<SocketService>()
            .prepareEncryptedAttachment(bytes, recipient);
        uploadBytes = prepared['bytes'] as Uint8List;
        encryptionMetadata.addAll(
          Map<String, dynamic>.from(prepared['metadata'] as Map),
        );
      }
      final kind = attachmentMime.startsWith('image/')
          ? 'image'
          : attachmentMime.startsWith('video/')
              ? 'video'
              : attachmentMime.startsWith('audio/')
                  ? 'audio'
                  : 'file';
      // Keep the already-prepared immutable buffer for retry and upload. A
      // second 15 MB copy here only increases GC pressure while the chat is open.
      final retryUploadBytes = uploadBytes;
      final retryFileName = filename;
      final retryMime = attachmentMime;
      final retryMetadata = Map<String, dynamic>.from(encryptionMetadata);
      final retryReplyId = _replyingTo?.id?.toString();
      final retryReplyText = _replyingTo?.text?.toString();
      final retryReplySender =
          _replyingTo?.isFromMe == true ? 'You' : widget.peer.name;
      await _persistPendingAttachmentUpload(
        bytes: retryUploadBytes,
        filename: retryFileName,
        mime: retryMime,
        size: originalSize,
        recipient: recipient,
        kind: kind,
        encryptionMetadata: retryMetadata,
        replyToId: retryReplyId,
        replyToText: retryReplyText,
        replyToSender: retryReplySender,
      );
      _retryAttachment = () => _uploadAndSendPreparedAttachment(
            retryUploadBytes,
            retryFileName,
            retryMime,
            originalSize,
            recipient,
            kind,
            retryMetadata,
            replyToId: retryReplyId,
            replyToText: retryReplyText,
            replyToSender: retryReplySender,
          );
      await _retryAttachment!();
      _retryAttachment = null;
      if (mounted) setState(() => _replyingTo = null);
    } catch (error) {
      if (mounted) {
        if (error is UploadCancelledException) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Upload paused. You can retry it here.')),
          );
        } else NovynAlert.show(
            context,
            error is StateError
                ? error.message.toString()
                : 'Could not attach this file.',
            isError: true,
            title: 'Attachment failed',
            icon: Icons.attach_file_rounded);
      }
    } finally {
      if (mounted) {
        setState(() {
          _uploadingAttachment = false;
          _uploadProgress = 0;
          _uploadProgressListenable.value = 0;
          _canCancelAttachmentUpload = false;
        });
      }
    }
  }

  void _reportUploadProgress(double progress) {
    if (!mounted) return;
    final next = progress.clamp(0.0, 1.0).toDouble();
    if (next < 1 &&
        (_uploadProgress * 100).floor() == (next * 100).floor()) {
      return;
    }

    // Multipart streams can report many chunk updates in a short burst.
    // Keep the small progress strip to at most ~10 UI updates per second;
    // the chat timeline itself remains completely untouched.
    final now = DateTime.now();
    final lastPublished = _lastUploadProgressPublishedAt;
    if (next < 1 &&
        lastPublished != null &&
        now.difference(lastPublished) < const Duration(milliseconds: 100)) {
      return;
    }

    _uploadProgress = next;
    _lastUploadProgressPublishedAt = now;
    _uploadProgressListenable.value = next;
  }

  Future<void> _uploadAndSendPreparedAttachment(
    Uint8List bytes,
    String filename,
    String mime,
    int size,
    String recipient,
    String kind,
    Map<String, dynamic> encryptionMetadata, {
    String? displayName,
    Map<String, dynamic> attachmentExtra = const <String, dynamic>{},
    bool voiceEndpoint = false,
    String? replyToId,
    String? replyToText,
    String? replyToSender,
  }) async {
    final url = voiceEndpoint
        ? await ApiService.uploadVoice(
            bytes,
            filename,
            mime,
            onProgress: _reportUploadProgress,
            shouldCancel: () => _cancelUploadRequested,
          )
        : await ApiService.uploadMedia(
            bytes,
            filename,
            mime,
            onProgress: _reportUploadProgress,
            shouldCancel: () => _cancelUploadRequested,
          );
    if (_cancelUploadRequested) throw const UploadCancelledException();
    if (!mounted) return;
    if (url == null || url.isEmpty) {
      throw StateError('Upload failed. Please try again.');
    }
    await context.read<SocketService>().sendMessage(
          '',
          recipient,
          attachment: {
            'url': url,
            'name': displayName ?? filename,
            'mime': mime,
            'size': size,
            'kind': kind,
            ...encryptionMetadata,
            ...attachmentExtra,
          },
          replyToId: replyToId,
          replyToText: replyToText,
          replyToSender: replyToSender,
          isGroup: widget.isGroup,
        );
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingUploadKey);
    final savedPath = _pendingUploadFilePath;
    _pendingUploadFilePath = null;
    if (savedPath != null) {
      try {
        await File(savedPath).delete();
      } catch (_) {}
    }
    if (mounted) setState(() => _replyingTo = null);
  }

  Future<void> _retryFailedAttachmentUpload() async {
    final retry = _retryAttachment;
    if (retry == null || _uploadingAttachment) return;
    setState(() {
      _uploadingAttachment = true;
      _uploadProgress = 0;
      _uploadProgressListenable.value = 0;
      _cancelUploadRequested = false;
      _canCancelAttachmentUpload = true;
    });
    try {
      await retry();
      _retryAttachment = null;
    } catch (error) {
      if (mounted && error is! UploadCancelledException) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload retry failed: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _uploadingAttachment = false;
          _uploadProgress = 0;
          _uploadProgressListenable.value = 0;
          _canCancelAttachmentUpload = false;
        });
      }
    }
  }

  Future<void> _showForwardDialog(dynamic message) async {
    final socket = context.read<SocketService>();
    final search = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, refresh) {
          final chats = socket.conversations.where((chat) {
            if (chat.peerUid.toLowerCase() == widget.peer.uid.toLowerCase())
              return false;
            final query = search.text.trim().toLowerCase();
            return query.isEmpty ||
                chat.peer.name.toLowerCase().contains(query) ||
                chat.peer.username.toLowerCase().contains(query);
          }).toList();
          return Container(
            height: MediaQuery.of(context).size.height * 0.68,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(4))),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Expanded(
                        child: Text('Forward message',
                            style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 17,
                                fontWeight: FontWeight.w700))),
                    IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: Icon(Icons.close_rounded)),
                  ],
                ),
                TextField(
                  controller: search,
                  onChanged: (_) => refresh(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search friends',
                    prefixIcon: Icon(Icons.search_rounded),
                    filled: true,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: chats.isEmpty
                      ? const Center(child: Text('No other chats found'))
                      : ListView.separated(
                          itemCount: chats.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final chat = chats[index];
                            return ListTile(
                              leading: UserAvatar(
                                name: chat.peer.name,
                                photoUrl: chat.peer.photoUrl,
                                radius: 22,
                                isOnline: chat.peer.isOnline,
                              ),
                              title: Text(chat.peer.name,
                                  style: TextStyle(
                                      fontFamily: 'PlusJakartaSans',
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text('@${chat.peer.username}',
                                  style: TextStyle(
                                      fontFamily: 'PlusJakartaSans',
                                      fontSize: 12)),
                              trailing: Icon(Icons.send_rounded, size: 18),
                              onTap: () {
                                socket.forwardMessage(
                                  message,
                                  chat.peerUid,
                                  isGroup: chat.isGroup,
                                );
                                Navigator.pop(sheetContext);
                                NovynAlert.show(this.context,
                                    'Forwarded to ${chat.peer.name}.',
                                    title: 'Message forwarded',
                                    icon: Icons.forward_rounded,
                                    tone: NovynAlertTone.success);
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
    search.dispose();
  }


  Widget _composerInput({
    required TextEditingController controller,
    required String hint,
    required int maxLength,
    required ValueChanged<String> onChanged,
    bool multiline = false,
    bool obscureText = false,
    bool showCounter = true,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final border = scheme.primary.withValues(alpha: .20);
    return Container(
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: .035),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: border, width: 1.2),
      ),
      padding: const EdgeInsets.fromLTRB(15, 3, 14, 8),
      child: Column(
        children: [
          TextField(
            controller: controller,
            maxLength: maxLength,
            minLines: multiline ? 2 : 1,
            maxLines: multiline ? 3 : 1,
            obscureText: obscureText,
            onChanged: onChanged,
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 14,
              color: scheme.onSurface,
            ),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(
                color: scheme.onSurfaceVariant.withValues(alpha: .85),
                fontFamily: 'PlusJakartaSans',
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              counterText: '',
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
            ),
          ),
          if (showCounter)
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${controller.text.length}/$maxLength',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showCreateRiddleDialog() async {
    if (widget.isGroup) {
      NovynAlert.show(
        context,
        'Riddle Lock is currently available in direct chats only.',
        isError: true,
        title: 'Direct chats only',
        icon: Icons.lock_rounded,
        tone: NovynAlertTone.warning,
      );
      return;
    }

    final secret = TextEditingController();
    final question = TextEditingController();
    final answer = TextEditingController();
    final hint = TextEditingController();
    var maxTries = 3;
    var sending = false;

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, refresh) {
            final scheme = Theme.of(dialogContext).colorScheme;
            final dark = Theme.of(dialogContext).brightness == Brightness.dark;
            final ready = secret.text.trim().isNotEmpty &&
                question.text.trim().isNotEmpty &&
                answer.text.trim().isNotEmpty;

            return Dialog(
              backgroundColor: scheme.surface,
              insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
                side: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: .28),
                ),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              Icons.lock_outline_rounded,
                              color: scheme.primary,
                              size: 23,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Lock a message',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.35,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => Navigator.pop(dialogContext),
                            icon: Icon(Icons.close_rounded, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _composerInput(
                        controller: secret,
                        hint: 'Secret message',
                        maxLength: 250,
                        multiline: true,
                        onChanged: (_) => refresh(() {}),
                      ),
                      const SizedBox(height: 10),
                      _composerInput(
                        controller: question,
                        hint: 'Riddle question',
                        maxLength: 160,
                        onChanged: (_) => refresh(() {}),
                      ),
                      const SizedBox(height: 10),
                      _composerInput(
                        controller: answer,
                        hint: 'Answer',
                        maxLength: 80,
                        obscureText: true,
                        onChanged: (_) => refresh(() {}),
                      ),
                      const SizedBox(height: 10),
                      _composerInput(
                        controller: hint,
                        hint: 'Hint (optional)',
                        maxLength: 160,
                        onChanged: (_) => refresh(() {}),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Attempts',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          ChoiceChip(
                            label: const Text('3'),
                            selected: maxTries == 3,
                            onSelected: (_) => refresh(() => maxTries = 3),
                            selectedColor: scheme.primary,
                            backgroundColor: scheme.surfaceContainerLow,
                            checkmarkColor: scheme.onPrimary,
                            labelStyle: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontWeight: FontWeight.w800,
                              color: maxTries == 3 ? scheme.onPrimary : scheme.onSurface,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                              side: BorderSide(
                                color: maxTries == 3 ? scheme.primary : scheme.outlineVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: const Text('5'),
                            selected: maxTries == 5,
                            onSelected: (_) => refresh(() => maxTries = 5),
                            selectedColor: scheme.primary,
                            backgroundColor: scheme.surfaceContainerLow,
                            checkmarkColor: scheme.onPrimary,
                            labelStyle: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontWeight: FontWeight.w800,
                              color: maxTries == 5 ? scheme.onPrimary : scheme.onSurface,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                              side: BorderSide(
                                color: maxTries == 5 ? scheme.primary : scheme.outlineVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 13),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: dark ? .10 : .055),
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.shield_outlined,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                'For fun only. Don’t use this for passwords or private information.',
                                style: TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 11.5,
                                  height: 1.35,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Spacer(),
                          TextButton(
                            onPressed: sending ? null : () => Navigator.pop(dialogContext),
                            child: Text(
                              'Cancel',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontWeight: FontWeight.w800,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: scheme.primary,
                              foregroundColor: scheme.onPrimary,
                              minimumSize: const Size(0, 50),
                              padding: const EdgeInsets.symmetric(horizontal: 19),
                              shape: const StadiumBorder(),
                              elevation: 2,
                            ),
                            onPressed: !ready || sending
                                ? null
                                : () async {
                                    refresh(() => sending = true);
                                    try {
                                      final result = await context.read<SocketService>().sendRiddle(
                                        peerUsername: widget.peer.uid.isNotEmpty
                                            ? widget.peer.uid
                                            : widget.peer.username,
                                        secret: secret.text.trim(),
                                        question: question.text.trim(),
                                        answer: answer.text.trim(),
                                        hint: hint.text.trim().isEmpty ? null : hint.text.trim(),
                                        maxTries: maxTries,
                                        isGroup: widget.isGroup,
                                      );
                                      if (!mounted || !dialogContext.mounted) return;
                                      if (result['ok'] == true) {
                                        Navigator.pop(dialogContext);
                                      } else {
                                        refresh(() => sending = false);
                                        NovynAlert.show(
                                          this.context,
                                          result['message']?.toString() ?? 'Could not send riddle.',
                                          isError: true,
                                          title: 'Could not send riddle',
                                          icon: Icons.lock_rounded,
                                        );
                                      }
                                    } catch (error) {
                                      if (!dialogContext.mounted) return;
                                      refresh(() => sending = false);
                                      NovynAlert.show(
                                        this.context,
                                        error.toString().replaceFirst('Bad state: ', ''),
                                        isError: true,
                                        title: 'Could not send riddle',
                                        icon: Icons.lock_rounded,
                                      );
                                    }
                                  },
                            icon: sending
                                ? const SizedBox(
                                    width: 17,
                                    height: 17,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.lock_rounded, size: 17),
                            label: Text(sending ? 'Sending…' : 'Lock & send'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      secret.dispose();
      question.dispose();
      answer.dispose();
      hint.dispose();
    }
  }

  Future<void> _showCreatePollDialog() async {
    final question = TextEditingController();
    final options = <TextEditingController>[
      TextEditingController(),
      TextEditingController(),
    ];
    var sending = false;

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, refresh) {
            final scheme = Theme.of(dialogContext).colorScheme;
            final cleanQuestion = question.text.trim();
            final cleanOptions = options
                .map((item) => item.text.trim())
                .where((item) => item.isNotEmpty)
                .toList();
            final ready = cleanQuestion.isNotEmpty && cleanOptions.length >= 2;

            return Dialog(
              backgroundColor: scheme.surface,
              insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
                side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .28)),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(Icons.poll_rounded, color: scheme.primary, size: 24),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Create a poll',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.35,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => Navigator.pop(dialogContext),
                            icon: Icon(Icons.close_rounded, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _composerInput(
                        controller: question,
                        hint: 'Question',
                        maxLength: 500,
                        onChanged: (_) => refresh(() {}),
                      ),
                      const SizedBox(height: 10),
                      ...List.generate(options.length, (index) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 9),
                          child: Row(
                            children: [
                              Expanded(
                                child: _composerInput(
                                  controller: options[index],
                                  hint: 'Option ${index + 1}',
                                  maxLength: 200,
                                  showCounter: false,
                                  onChanged: (_) => refresh(() {}),
                                ),
                              ),
                              if (options.length > 2) ...[
                                const SizedBox(width: 4),
                                IconButton(
                                  tooltip: 'Remove option',
                                  onPressed: sending
                                      ? null
                                      : () => refresh(() {
                                            final removed = options.removeAt(index);
                                            removed.dispose();
                                          }),
                                  icon: Icon(Icons.remove_circle_outline_rounded, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ],
                          ),
                        );
                      }),
                      if (options.length < 8)
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: OutlinedButton.icon(
                            onPressed: sending
                                ? null
                                : () => refresh(() => options.add(TextEditingController())),
                            icon: Icon(Icons.add_rounded, color: scheme.primary, size: 20),
                            label: Text(
                              'Add option',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontWeight: FontWeight.w800,
                                color: scheme.primary,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(
                                color: scheme.primary.withValues(alpha: .35),
                                width: 1.3,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const Spacer(),
                          TextButton(
                            onPressed: sending ? null : () => Navigator.pop(dialogContext),
                            child: Text(
                              'Cancel',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontWeight: FontWeight.w800,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: scheme.primary,
                              foregroundColor: scheme.onPrimary,
                              minimumSize: const Size(0, 50),
                              padding: const EdgeInsets.symmetric(horizontal: 19),
                              shape: const StadiumBorder(),
                              elevation: 2,
                            ),
                            onPressed: !ready || sending
                                ? null
                                : () {
                                    final finalQuestion = question.text.trim();
                                    final finalOptions = options
                                        .map((item) => item.text.trim())
                                        .where((item) => item.isNotEmpty)
                                        .toList();
                                    if (finalOptions.toSet().length != finalOptions.length) {
                                      NovynAlert.show(
                                        dialogContext,
                                        'Poll options must be unique.',
                                        isError: true,
                                        title: 'Duplicate options',
                                        icon: Icons.poll_rounded,
                                      );
                                      return;
                                    }
                                    try {
                                      refresh(() => sending = true);
                                      context.read<SocketService>().createPoll(
                                        finalQuestion,
                                        finalOptions,
                                        widget.peer.uid.isNotEmpty
                                            ? widget.peer.uid
                                            : widget.peer.username,
                                        isGroup: widget.isGroup,
                                      );
                                      Navigator.pop(dialogContext);
                                    } catch (error) {
                                      refresh(() => sending = false);
                                      NovynAlert.show(
                                        dialogContext,
                                        error.toString().replaceFirst('Bad state: ', ''),
                                        isError: true,
                                        title: 'Could not send poll',
                                        icon: Icons.poll_rounded,
                                      );
                                    }
                                  },
                            icon: const Icon(Icons.send_rounded, size: 17),
                            label: const Text('Send poll'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      question.dispose();
      for (final option in options) {
        option.dispose();
      }
    }
  }

  Future<void> _showGifPicker({String type = 'gifs'}) async {
    final search = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _GifPickerSheet(
        initialType: type,
        onSelect: (item) async {
          Navigator.pop(sheetContext);
          final url = item['url']?.toString() ?? '';
          if (url.isEmpty) return;
          await context.read<SocketService>().sendMessage(
                '',
                widget.peer.uid.isNotEmpty
                    ? widget.peer.uid
                    : widget.peer.username,
                attachment: {
                  'url': url,
                  'name': item['title']?.toString().isNotEmpty == true
                      ? item['title'].toString()
                      : 'GIF',
                  'mime': 'image/gif',
                  'kind': 'image',
                },
                replyToId: _replyingTo?.id?.toString(),
                replyToText: _replyingTo?.text?.toString(),
                replyToSender:
                    _replyingTo?.isFromMe == true ? 'You' : widget.peer.name,
                isGroup: widget.isGroup,
              );
          if (mounted) setState(() => _replyingTo = null);
        },
      ),
    );
    search.dispose();
  }

  Future<void> _startVoiceNote() async {
    if (_isRecordingVoice || _uploadingAttachment) return;
    if (_retryAttachment != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Retry or discard the paused upload first.'),
        ),
      );
      return;
    }
    try {
      final allowed = await _voiceRecorderInstance.hasPermission();
      if (!allowed) {
        if (mounted) {
          NovynAlert.show(context,
              'Microphone permission is required to record voice notes.',
              isError: true,
              title: 'Microphone permission needed',
              icon: Icons.mic_off_rounded,
              tone: NovynAlertTone.warning);
        }
        return;
      }
      final directory = await getTemporaryDirectory();
      final path =
          '${directory.path}/novyn_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _voiceRecorderInstance.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 44100,
        ),
        path: path,
      );
      if (!mounted) {
        await _voiceRecorderInstance.stop();
        return;
      }
      HapticService.vibrate(NovynHapticType.medium,
          category: HapticCategory.chat);
      _socketService.startVoiceActivity(
        widget.peer.uid.isNotEmpty ? widget.peer.uid : widget.peer.username,
        isGroup: widget.isGroup,
      );
      setState(() {
        _isRecordingVoice = true;
        _voiceSeconds = 0;
        _voiceRecordingPath = path;
      });
      _syncTypingAnimation();
      _voiceTimer?.cancel();
      _voiceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _isRecordingVoice) {
          setState(() => _voiceSeconds++);
        }
      });
    } catch (error) {
      if (mounted) {
        NovynAlert.show(context, 'Could not start recording: $error',
            isError: true,
            title: 'Recording failed',
            icon: Icons.mic_off_rounded);
      }
    }
  }

  Future<void> _stopVoiceNote() async {
    if (!_isRecordingVoice) return;
    _voiceTimer?.cancel();
    _voiceTimer = null;
    final duration = _voiceSeconds < 1 ? 1 : _voiceSeconds;
    final path = _voiceRecordingPath;
    setState(() {
      _isRecordingVoice = false;
      _uploadingAttachment = true;
      _uploadProgress = 0;
      _uploadProgressListenable.value = 0;
      _cancelUploadRequested = false;
      _canCancelAttachmentUpload = true;
    });
    _socketService.stopVoiceActivity();
    _syncTypingAnimation();
    try {
      final recordedPath = await _voiceRecorderInstance.stop();
      final filePath = recordedPath ?? path;
      if (filePath == null) throw StateError('Voice recording was not saved.');
      final file = File(filePath);
      if (!await file.exists())
        throw StateError('Voice recording file was not found.');
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw StateError('Voice recording is empty.');
      if (widget.isGroup && bytes.length > 6 * 1024 * 1024) {
        throw StateError('Group voice notes must be smaller than 6 MB.');
      }
      final recipient = widget.peer.uid.isNotEmpty
          ? widget.peer.uid
          : widget.peer.username;
      var uploadBytes = Uint8List.fromList(bytes);
      final encryptionMetadata = <String, dynamic>{};
      final voiceEndpoint = widget.isGroup;
      if (!widget.isGroup) {
        final prepared = await context.read<SocketService>()
            .prepareEncryptedAttachment(bytes, recipient);
        uploadBytes = prepared['bytes'] as Uint8List;
        encryptionMetadata.addAll(
          Map<String, dynamic>.from(prepared['metadata'] as Map),
        );
      }
      // The encrypted voice buffer is not mutated after this point; reuse it
      // instead of allocating another full-size copy on the UI isolate.
      final retryBytes = uploadBytes;
      final retryMetadata = Map<String, dynamic>.from(encryptionMetadata);
      final retryReplyId = _replyingTo?.id?.toString();
      final retryReplyText = _replyingTo?.text?.toString();
      final retryReplySender =
          _replyingTo?.isFromMe == true ? 'You' : widget.peer.name;
      await _persistPendingAttachmentUpload(
        bytes: retryBytes,
        filename: 'voice_note.m4a',
        mime: 'audio/mp4',
        size: bytes.length,
        recipient: recipient,
        kind: 'audio',
        encryptionMetadata: retryMetadata,
        displayName: 'Voice message',
        attachmentExtra: {'duration': duration},
        voiceEndpoint: voiceEndpoint,
        replyToId: retryReplyId,
        replyToText: retryReplyText,
        replyToSender: retryReplySender,
      );
      await file.delete();
      _retryAttachment = () => _uploadAndSendPreparedAttachment(
            retryBytes,
            'voice_note.m4a',
            'audio/mp4',
            bytes.length,
            recipient,
            'audio',
            retryMetadata,
            displayName: 'Voice message',
            attachmentExtra: {'duration': duration},
            voiceEndpoint: voiceEndpoint,
            replyToId: retryReplyId,
            replyToText: retryReplyText,
            replyToSender: retryReplySender,
          );
      await _retryAttachment!();
      _retryAttachment = null;
      if (mounted) {
        setState(() => _replyingTo = null);
        _scrollToBottom(force: true);
      }
    } catch (error) {
      if (mounted) {
        if (error is UploadCancelledException) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Voice upload paused. Tap Retry to continue.')),
          );
        } else NovynAlert.show(
            context,
            error is StateError
                ? error.message.toString()
                : 'Could not send voice note.',
            isError: true,
            title: 'Voice message not sent',
            icon: Icons.mic_off_rounded);
      }
    } finally {
      if (mounted) {
        setState(() {
          _uploadingAttachment = false;
          _uploadProgress = 0;
          _uploadProgressListenable.value = 0;
          _voiceRecordingPath = null;
        });
      }
    }
  }

  Future<void> _cancelVoiceNote() async {
    if (!_isRecordingVoice) return;
    _voiceTimer?.cancel();
    _voiceTimer = null;
    _socketService.stopVoiceActivity();
    final path = _voiceRecordingPath;
    try {
      await _voiceRecorderInstance.stop();
    } catch (_) {
      // Recorder may already have stopped during a lifecycle transition.
    }
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Temporary-file cleanup must not block returning to the composer.
      }
    }
    if (!mounted) return;
    HapticService.vibrate(NovynHapticType.light, category: HapticCategory.chat);
    setState(() {
      _isRecordingVoice = false;
      _voiceSeconds = 0;
      _voiceRecordingPath = null;
    });
    _syncTypingAnimation();
  }

  String _formatVoiceDuration(int seconds) {
    final minutes = (seconds ~/ 60).toString();
    final remaining = (seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$remaining';
  }

  void _startCall(String type) {
    HapticService.vibrate(NovynHapticType.medium,
        category: HapticCategory.chat);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen(
          peer: widget.peer,
          callType: type,
        ),
      ),
    );
  }

  Future<void> _showPinnedMessages() async {
    final pinned = context
        .read<SocketService>()
        .messages
        .where((message) =>
            message.pinnedAt != null && message.pinnedAt!.isNotEmpty)
        .toList()
        .reversed
        .toList();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, refreshPinned) => SafeArea(
          child: Container(
            height: MediaQuery.of(sheetContext).size.height * .62,
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
            decoration: BoxDecoration(
              color: Theme.of(sheetContext).colorScheme.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: .4),
                        borderRadius: BorderRadius.circular(4))),
                const SizedBox(height: 14),
                Row(children: [
                  const Expanded(
                      child: Text('Pinned messages',
                          style: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 17,
                              fontWeight: FontWeight.w700))),
                  IconButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close_rounded)),
                ]),
                Expanded(
                  child: pinned.isEmpty
                      ? const Center(child: Text('No pinned messages yet'))
                      : ListView.separated(
                          itemCount: pinned.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final message = pinned[index];
                            final preview = message.text.trim().isNotEmpty
                                ? message.text
                                : (message.attachment?['name']?.toString() ??
                                    'Attachment');
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                backgroundColor: Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: .10),
                                child: Icon(Icons.push_pin_rounded,
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    size: 19),
                              ),
                              title: Text(preview,
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                '${message.isFromMe ? 'You' : (widget.isGroup ? message.senderId : widget.peer.name)} · ${message.createdAt.toLocal().toString().substring(0, 16)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: IconButton(
                                tooltip: 'Unpin message',
                                icon: const Icon(Icons.push_pin_outlined),
                                onPressed: () {
                                  try {
                                    context.read<SocketService>().unpinMessage(
                                          message.id,
                                          widget.peer.uid.isNotEmpty
                                              ? widget.peer.uid
                                              : widget.peer.username,
                                          isGroup: widget.isGroup,
                                        );
                                    refreshPinned(() => pinned.removeAt(index));
                                  } catch (error) {
                                    NovynAlert.show(
                                        context,
                                        error is StateError
                                            ? error.message
                                            : 'Could not unpin message.',
                                        isError: true,
                                        title: 'Could not unpin message',
                                        icon: Icons.push_pin_rounded);
                                  }
                                },
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<bool> _downloadAttachment(
    BuildContext context,
    String url,
    String name, {
    Message? message,
    Map? attachment,
  }) async {
    try {
      final file = message != null && attachment != null
          ? File(await ChatAttachmentLoader.prepareFile(context, attachment, message))
          : await ApiService.downloadMedia(url, name);
      final mime = attachment?['mime']?.toString() ?? _mimeForFile(name);
      final kind = mime.startsWith('image/')
          ? 'image'
          : mime.startsWith('video/')
              ? 'video'
              : mime.startsWith('audio/')
                  ? 'audio'
                  : 'file';
      final saved = await MediaStorageService.exportToDevice(
        file,
        kind,
        filename: name,
        mimeType: mime,
      );
      if (!context.mounted || !saved) return false;
      if (message != null) {
        await MediaStorageService.markAttachmentDownloaded(
          messageId: message.id,
          url: url,
          localPath: file.path,
        );
      }
      NovynAlert.show(
        context,
        Platform.isAndroid
            ? 'Saved to Internal storage/Download/Novyn/${kind == 'image' ? 'Images' : kind == 'video' ? 'Videos' : kind == 'audio' ? 'Audio' : 'Files'}.'
            : (kind == 'image' || kind == 'video'
                ? 'Saved to your Gallery and Novyn Downloads.'
                : 'Saved using the system Files picker.'),
        title: 'Saved',
        icon: Icons.download_done_rounded,
        tone: NovynAlertTone.success,
      );
      if (mounted) setState(() {});
      return true;
    } catch (error) {
      if (!context.mounted) return false;
      NovynAlert.show(
        context, 'Download failed: $error',
        isError: true, title: 'Download failed', icon: Icons.download_rounded,
      );
      return false;
    }
  }

  Future<void> _showSharedMedia() async {
    final messages = context
        .read<SocketService>()
        .messages
        .where((message) => message.attachment is Map)
        .toList()
        .reversed
        .toList();

    bool isMediaMessage(Message message) {
      final attachment = message.attachment as Map;
      final mime = attachment['mime']?.toString().toLowerCase() ?? '';
      return attachment['kind'] == 'image' ||
          attachment['kind'] == 'video' ||
          mime.startsWith('image/') ||
          mime.startsWith('video/');
    }

    bool isDocumentMessage(Message message) {
      final attachment = message.attachment as Map;
      final mime = attachment['mime']?.toString().toLowerCase() ?? '';
      return attachment['kind'] == 'file' &&
          !mime.startsWith('audio/') &&
          !mime.startsWith('image/') &&
          !mime.startsWith('video/');
    }

    bool isVoiceMessage(Message message) {
      final attachment = message.attachment as Map;
      final mime = attachment['mime']?.toString().toLowerCase() ?? '';
      return attachment['kind'] == 'audio' || mime.startsWith('audio/');
    }

    // Filter the conversation once. Re-scanning a long history every time a
    // tab, search query, or thumbnail changes was adding avoidable UI work.
    final mediaItems = messages.where(isMediaMessage).toList(growable: false);
    final documentItems =
        messages.where(isDocumentMessage).toList(growable: false);
    final voiceItems = messages.where(isVoiceMessage).toList(growable: false);

    var activeTab = 0;
    var searchQuery = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(builder: (context, refresh) {
        final media = mediaItems;
        final docs = documentItems
            .where((message) => (message.attachment as Map)['name']
                ?.toString()
                .toLowerCase()
                .contains(searchQuery) ?? false)
            .toList(growable: false);
        final voice = voiceItems;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final gridCacheWidth = math.max(
          1,
          ((MediaQuery.sizeOf(context).width - 32 - 16) / 3 * dpr).round(),
        ).toInt();
        final fullscreenCacheWidth = math.min(
          4096,
          (MediaQuery.sizeOf(context).width * dpr * 2).round(),
        ).toInt();
        final activeItems = activeTab == 0
            ? media
            : activeTab == 1
                ? docs
                : voice;
        return Container(
          height: MediaQuery.of(context).size.height * 0.76,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
          decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24))),
          child: Column(children: [
            Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(4))),
            const SizedBox(height: 14),
            Row(children: [
              const Expanded(
                  child: Text('Shared media & files',
                      style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 17,
                          fontWeight: FontWeight.w700))),
              IconButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  icon: Icon(Icons.close_rounded))
            ]),
            Row(children: [
              _sharedMediaTab('Media', media.length, 0, activeTab,
                  (v) => refresh(() => activeTab = v)),
              const SizedBox(width: 7),
              _sharedMediaTab('Documents', docs.length, 1, activeTab,
                  (v) => refresh(() => activeTab = v)),
              const SizedBox(width: 7),
              _sharedMediaTab('Voice', voice.length, 2, activeTab,
                  (v) => refresh(() => activeTab = v)),
            ]),
            if (activeTab == 1) ...[
              const SizedBox(height: 10),
              TextField(
                  onChanged: (value) =>
                      refresh(() => searchQuery = value.toLowerCase()),
                  decoration: InputDecoration(
                      hintText: 'Search files',
                      prefixIcon: Icon(Icons.search_rounded),
                      filled: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none))),
            ],
            const SizedBox(height: 10),
            Expanded(
              child: activeItems.isEmpty
                  ? const Center(child: Text('Nothing shared here yet'))
                  : activeTab == 0
                      ? GridView.builder(
                          key: const PageStorageKey<String>(
                              'novyn-shared-media-grid'),
                          itemCount: activeItems.length,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  crossAxisSpacing: 8,
                                  mainAxisSpacing: 8),
                          itemBuilder: (context, index) {
                            final message = activeItems[index];
                            final attachment = message.attachment as Map;
                            final url = attachment['url']?.toString() ?? '';
                            final mime = attachment['mime']?.toString().toLowerCase() ?? '';
                            final encrypted = attachment['encrypted'] == true;
                            final imageFuture = encrypted && mime.startsWith('image/')
                                ? ChatAttachmentLoader.loadBytes(context, attachment, message)
                                : null;
                            return InkWell(
                              onTap: () async {
                                if (encrypted) {
                                  if (mime.startsWith('image/')) {
                                    try {
                                      final bytes = await ChatAttachmentLoader.loadBytes(context, attachment, message);
                                      if (!context.mounted) return;
                                      showDialog<void>(
                                        context: context,
                                        barrierColor: Colors.black,
                                        builder: (viewerContext) => Dialog.fullscreen(
                                          backgroundColor: Colors.black,
                                          child: InteractiveViewer(
                                            minScale: .75,
                                            maxScale: 4,
                                            child: Image.memory(
                                              bytes,
                                              cacheWidth: fullscreenCacheWidth,
                                              fit: BoxFit.contain,
                                              gaplessPlayback: true,
                                              filterQuality: FilterQuality.medium,
                                            ),
                                          ),
                                        ),
                                      );
                                    } catch (error) {
                                      if (context.mounted) NovynToast.show(context, 'Could not decrypt this image: $error', isError: true);
                                    }
                                  } else {
                                    await _downloadAttachment(context, url, attachment['name']?.toString() ?? 'Attachment', message: message, attachment: attachment);
                                  }
                                  return;
                                }
                                if (mime.startsWith('image/')) {
                                  showDialog<void>(
                                    context: context,
                                    barrierColor: Colors.black,
                                    builder: (viewerContext) => Dialog.fullscreen(
                                      backgroundColor: Colors.black,
                                      child: InteractiveViewer(
                                        minScale: .75,
                                        maxScale: 4,
                                        child: Image.network(
                                          url,
                                          headers: ApiService.imageHeaders,
                                          cacheWidth: fullscreenCacheWidth,
                                          fit: BoxFit.contain,
                                          gaplessPlayback: true,
                                          filterQuality: FilterQuality.medium,
                                        ),
                                      ),
                                    ),
                                  );
                                } else {
                                  launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                                }
                              },
                              child: RepaintBoundary(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: mime.startsWith('image/')
                                      ? encrypted
                                          ? FutureBuilder<Uint8List>(
                                              future: imageFuture,
                                              builder: (_, snapshot) => snapshot.hasData
                                                  ? Image.memory(
                                                      snapshot.data!,
                                                      cacheWidth: gridCacheWidth,
                                                      fit: BoxFit.cover,
                                                      gaplessPlayback: true,
                                                      filterQuality: FilterQuality.low,
                                                    )
                                                  : ColoredBox(
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .surfaceContainerHighest,
                                                      child: Center(
                                                        child: snapshot.hasError
                                                            ? const Icon(Icons.lock_outline_rounded)
                                                            : const Icon(Icons.image_outlined),
                                                      ),
                                                    ),
                                            )
                                          : Image.network(
                                              url,
                                              headers: ApiService.imageHeaders,
                                              cacheWidth: gridCacheWidth,
                                              fit: BoxFit.cover,
                                              gaplessPlayback: true,
                                              filterQuality: FilterQuality.low,
                                              frameBuilder: (_, child, frame, syncLoaded) =>
                                                  syncLoaded || frame != null
                                                      ? child
                                                      : ColoredBox(
                                                          color: Theme.of(context)
                                                              .colorScheme
                                                              .surfaceContainerHighest,
                                                        ),
                                              errorBuilder: (_, __, ___) => const Center(
                                                child: Icon(Icons.broken_image_outlined),
                                              ),
                                            )
                                      : Container(
                                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                          child: const Center(child: Icon(Icons.play_circle_outline_rounded, size: 30)),
                                        ),
                                ),
                              ),
                            );
                          },
                        )
                      : ListView.separated(
                          itemCount: activeItems.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final message = activeItems[index];
                            final attachment = message.attachment as Map;
                            final url = attachment['url']?.toString() ?? '';
                            final name = attachment['name']?.toString() ?? 'Attachment';
                            final isVoice = activeTab == 2;
                            return ListTile(
                              leading: Icon(isVoice ? Icons.mic_none_rounded : Icons.insert_drive_file_outlined),
                              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(isVoice ? 'Voice message' : name.split('.').last.toUpperCase()),
                              trailing: const Icon(Icons.download_rounded, size: 18),
                              onTap: () {
                                if (attachment['encrypted'] == true) {
                                  _downloadAttachment(context, url, name, message: message, attachment: attachment);
                                } else {
                                  launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                                }
                              },
                            );
                          },
                        ),
            ),
          ]),
        );
      }),
    );
  }

  Widget _sharedMediaTab(String label, int count, int index, int active,
      ValueChanged<int> onSelected) {
    final selected = active == index;
    return Expanded(
        child: OutlinedButton(
            onPressed: () => onSelected(index),
            style: OutlinedButton.styleFrom(
                backgroundColor: selected
                    ? Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.08)
                    : null,
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                padding:
                    const EdgeInsets.symmetric(horizontal: 4, vertical: 10)),
            child: Text('$label $count',
                style:
                    TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 11))));
  }

  BoxDecoration _wallpaperDecoration(String wallpaper) {
    final value = wallpaper.trim();
    final defaultBg = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF0B0B17)
        : const Color(0xFFF7F6FF);
    if (value.isEmpty) return BoxDecoration(color: defaultBg);
    if (_isDinoChatTheme(value)) {
      return const BoxDecoration(color: _dinoChatCanvas);
    }
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return BoxDecoration(
          image: DecorationImage(
              image: NetworkImage(value), fit: BoxFit.cover, opacity: 0.13));
    }
    if (value.startsWith('#') && value.length == 7) {
      final color = Color(int.parse('FF' + value.substring(1), radix: 16));
      return BoxDecoration(color: color);
    }
    return BoxDecoration(color: defaultBg);
  }

  Future<void> _showWallpaperPicker() async {
    const presets = <Map<String, String>>[
      {'name': 'Default', 'value': ''},
      {'name': 'Dino', 'value': _dinoChatThemeValue},
    ];

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          top: false,
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * .78,
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: .6)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: .35),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child:
                          Icon(Icons.wallpaper_rounded, color: scheme.primary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Chat themes',
                              style: Theme.of(sheetContext)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800)),
                          Text('Choose the look and feel of this conversation',
                              style: Theme.of(sheetContext)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text('CHAT THEMES',
                    style: Theme.of(sheetContext)
                        .textTheme
                        .labelSmall
                        ?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2)),
                const SizedBox(height: 12),
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    itemCount: presets.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 14,
                      childAspectRatio: 1.12,
                    ),
                    itemBuilder: (context, index) {
                      final preset = presets[index];
                      final value = preset['value']!;
                      final selected =
                          context.watch<SocketService>().chatWallpaper == value;
                      final isDino = _isDinoChatTheme(value);
                      final color = isDino
                          ? _dinoChatCanvas
                          : value.isEmpty
                              ? (Theme.of(context).brightness == Brightness.dark
                                  ? const Color(0xFF0B0B17)
                                  : const Color(0xFFF7F6FF))
                              : Color(int.parse(
                                  'FF${value.substring(1)}',
                                  radix: 16,
                                ));
                      final foreground = isDino
                          ? _dinoChatInk
                          : color.computeLuminance() < .35
                              ? Colors.white
                              : const Color(0xFF29243D);
                      final optionAccent =
                          isDino ? _dinoChatAccent : scheme.primary;
                      return InkWell(
                        onTap: () {
                          context.read<SocketService>().setChatWallpaper(
                                value,
                                widget.peer.uid.isNotEmpty
                                    ? widget.peer.uid
                                    : widget.peer.username,
                                isGroup: widget.isGroup,
                              );
                          Navigator.pop(sheetContext);
                        },
                        borderRadius: BorderRadius.circular(16),
                        child: Column(
                          children: [
                            Expanded(
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                width: double.infinity,
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: color,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: selected
                                        ? optionAccent
                                        : scheme.outlineVariant,
                                    width: selected ? 2.2 : 1,
                                  ),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(9),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (isDino)
                                        SvgPicture.asset(
                                          'assets/images/chat_theme_dino.svg',
                                          fit: BoxFit.cover,
                                        ),
                                      Align(
                                        alignment: Alignment.topLeft,
                                        child: Container(
                                          width: 35,
                                          height: 13,
                                          decoration: BoxDecoration(
                                            color: isDino
                                                ? _dinoIncomingBubble
                                                : foreground.withValues(alpha: .12),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                        ),
                                      ),
                                      Align(
                                        alignment: Alignment.centerLeft,
                                        child: Container(
                                          width: 43,
                                          height: 17,
                                          decoration: BoxDecoration(
                                            color: isDino
                                                ? _dinoIncomingBubble
                                                : foreground.withValues(alpha: .16),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                        ),
                                      ),
                                      Align(
                                        alignment: Alignment.bottomRight,
                                        child: Container(
                                          width: 42,
                                          height: 17,
                                          decoration: BoxDecoration(
                                            color: isDino
                                                ? _dinoOutgoingBubble
                                                : optionAccent.withValues(alpha: .78),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                        ),
                                      ),
                                      if (selected)
                                        Align(
                                          alignment: Alignment.topRight,
                                          child: Container(
                                            width: 19,
                                            height: 19,
                                            decoration: BoxDecoration(
                                              color: optionAccent,
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(
                                              Icons.check_rounded,
                                              color: Colors.white,
                                              size: 15,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(preset['name']!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(sheetContext)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                        fontWeight: selected
                                            ? FontWeight.w800
                                            : FontWeight.w600,
                                        color: selected
                                            ? optionAccent
                                            : scheme.onSurface)),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _uploadingAttachment
                        ? null
                        : () async {
                            final picked = await _imagePicker.pickImage(
                              source: ImageSource.gallery,
                              imageQuality: 82,
                            );
                            if (picked == null || !sheetContext.mounted) return;
                            if (mounted)
                              setState(() => _uploadingAttachment = true);
                            try {
                              final bytes = await picked.readAsBytes();
                              final url = await ApiService.uploadMedia(
                                bytes,
                                picked.name,
                                _mimeForFile(picked.name),
                              );
                              if (url == null)
                                throw StateError('Theme image upload failed.');
                              if (!mounted || !sheetContext.mounted) return;
                              context.read<SocketService>().setChatWallpaper(
                                    url,
                                    widget.peer.uid.isNotEmpty
                                        ? widget.peer.uid
                                        : widget.peer.username,
                                  );
                              Navigator.pop(sheetContext);
                            } catch (error) {
                              if (mounted) {
                                NovynAlert.show(
                                    context,
                                    error is StateError
                                        ? error.message.toString()
                                        : 'Could not upload this image. Please try again.',
                                    isError: true,
                                    title: 'Theme image upload failed',
                                    icon: Icons.wallpaper_rounded);
                              }
                            } finally {
                              if (mounted)
                                setState(() => _uploadingAttachment = false);
                            }
                          },
                    icon: _uploadingAttachment
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(Icons.photo_library_outlined),
                    label: Text(_uploadingAttachment
                        ? 'Uploading wallpaper…'
                        : 'Choose from gallery'),
                  ),
                ),
                const SizedBox(height: 4),
                Center(
                  child: Text('Theme is saved for this conversation.',
                      style: Theme.of(sheetContext)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showGroupInfo() async {
    HapticService.vibrate(NovynHapticType.light, category: HapticCategory.chat);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupInfoScreen(
          groupId: widget.peer.uid,
          fallbackName: widget.peer.name,
          onSharedMedia: () {
            Navigator.pop(context);
            _showSharedMedia();
          },
          onPinnedMessages: () {
            Navigator.pop(context);
            _showPinnedMessages();
          },
          onWallpaper: () {
            Navigator.pop(context);
            _showWallpaperPicker();
          },
          onLeft: () {
            if (mounted) Navigator.pop(context);
          },
        ),
      ),
    );
  }

  Future<void> _loadPeerMutePreference() async {
    final preferences = await SharedPreferences.getInstance();
    final key = 'novyn_mute_${_mutePreferenceId.toLowerCase()}';
    await preferences.reload();
    var muted = preferences.getBool(key) ?? false;
    try {
      final remote = await _socketService.fetchAccountSettings();
      final settings = remote['settings'];
      if (remote['ok'] == true && settings is Map && settings['mutedChats'] is List) {
        final ids = (settings['mutedChats'] as List)
            .map((value) => value.toString().trim().toLowerCase())
            .toSet();
        muted = ids.contains(_mutePreferenceId.toLowerCase());
        await preferences.setBool(key, muted);
      }
    } catch (_) {
      // Offline: retain the last local mute state and retry on the next open.
    }
    if (mounted) setState(() => _peerMuted = muted);
  }

  Future<void> _toggleMute() async {
    final preferences = await SharedPreferences.getInstance();
    final key = 'novyn_mute_${_mutePreferenceId.toLowerCase()}';
    final nextMuted = !(preferences.getBool(key) ?? _peerMuted);
    await _setPeerMuted(nextMuted);
  }

  Future<void> _setPeerMuted(bool muted) async {
    final key = 'novyn_mute_${_mutePreferenceId.toLowerCase()}';
    final preferences = await SharedPreferences.getInstance();
    try {
      final result = await _socketService.setMute(
        _mutePreferenceId,
        muted: muted,
        isGroup: widget.isGroup,
      );
      if (result['ok'] != true) {
        throw StateError(result['message']?.toString() ??
            'The server did not confirm this mute change.');
      }
      await preferences.setBool(key, muted);
      if (!mounted) return;
      setState(() => _peerMuted = muted);
      NovynToast.show(
        context,
        muted
            ? 'Notifications muted for this chat'
            : 'Notifications unmuted for this chat',
      );
    } catch (error) {
      if (!mounted) return;
      context.showNovynAlert(
        SnackBar(content: Text('Could not update mute status: $error')),
      );
    }
  }

  bool _isPeerBlocked() {
    String normalize(String value) =>
        value.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();
    final peer = normalize(widget.peer.username);
    return peer.isNotEmpty &&
        _socketService.blockedUsers.any((name) => normalize(name) == peer);
  }

  Future<void> _toggleBlock({bool closeProfileOnSuccess = false}) async {
    final blocked = _isPeerBlocked();
    late final Map<String, dynamic> result;
    try {
      result = await _socketService.setBlockedUser(
        widget.peer.username,
        blocked: !blocked,
      );
    } catch (_) {
      if (!mounted) return;
      NovynAlert.show(
        context,
        'Could not update block status. Check your connection and try again.',
        isError: true,
      );
      return;
    }
    if (!mounted) return;
    if (result['ok'] == true) {
      NovynAlert.showEvent(
        context,
        blocked
            ? NovynAlertEvent.userUnblocked(widget.peer.name)
            : NovynAlertEvent.userBlocked(widget.peer.name),
      );
      if (closeProfileOnSuccess) Navigator.pop(context);
    } else {
      NovynAlert.show(
        context,
        result['message']?.toString() ?? 'Could not update block status',
        isError: true,
      );
    }
  }

  Future<void> _clearChatHistory() async {
    final socket = context.read<SocketService>();
    final oldMessages = List.of(socket.messages);
    socket.clearChat(widget.peer.username);
    for (final message in oldMessages) {
      await HybridDbService.deleteMessage(message.id);
    }
    await HybridDbService.setLastSync(widget.peer.username, DateTime.now());
    if (mounted) {
      NovynAlert.showEvent(context, NovynAlertEvent.chatCleared);
    }
  }

  Future<void> _confirmToggleBlock() async {
    final blocked = _isPeerBlocked();
    final action = blocked ? 'Unblock' : 'Block';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('$action ${widget.peer.name}?'),
        content: Text(
          blocked
              ? 'This contact will be able to message and call you again.'
              : 'This contact will no longer be able to message or call you.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: blocked
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.error,
            ),
            child: Text(action),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _toggleBlock();
  }

  Future<void> _confirmClearChat() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear chat history?'),
        content: Text(
          'This clears the conversation with ${widget.peer.name} from this device and cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Clear chat'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _clearChatHistory();
  }

  Future<void> _exportChat() async {
    final format = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Export chat',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                context.read<SocketService>().activeChatCaptureProtected
                    ? 'Stealth Mode is on for this contact. Only your messages will be included.'
                    : 'Choose a format to save this conversation.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('HTML file'),
                subtitle: const Text('Formatted chat transcript'),
                onTap: () => Navigator.pop(sheetContext, 'html'),
              ),
              ListTile(
                leading: const Icon(Icons.text_snippet_outlined),
                title: const Text('Text file (.txt)'),
                subtitle: const Text('Simple readable plain text'),
                onTap: () => Navigator.pop(sheetContext, 'txt'),
              ),
            ],
          ),
        ),
      ),
    );
    if (format == null || !mounted) return;

    // If the other participant has Stealth Mode enabled, only export
    // messages authored by the current user. Their messages stay private.
    final socket = context.read<SocketService>();
    final messages = socket.messages
        .where((message) =>
            !socket.activeChatCaptureProtected || message.isFromMe)
        .toList();
    final title = 'Novyn chat with ${widget.peer.name}';
    final plainLines = messages.map((message) {
      final sender = message.isFromMe
          ? 'You'
          : (widget.isGroup ? message.senderId : widget.peer.name);
      final stamp = message.createdAt.toLocal().toString().substring(0, 16);
      final body = message.text.trim().isNotEmpty ? message.text : '[Attachment]';
      return '[$stamp] $sender: $body';
    }).join('\n');

    String escapeHtml(String value) => value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');

    final htmlMessages = messages.map((message) {
      final sender = message.isFromMe ? 'You' : widget.peer.name;
      final stamp = message.createdAt.toLocal().toString().substring(0, 16);
      final body = message.text.trim().isNotEmpty ? message.text : '[Attachment]';
      return '<article class="message ${message.isFromMe ? 'mine' : ''}"><span class="meta">${escapeHtml(sender)} · ${escapeHtml(stamp)}</span>${escapeHtml(body)}</article>';
    }).join('\\n');

    final content = format == 'html'
        ? '''<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(title)}</title>
<style>
*{box-sizing:border-box}body{margin:0;padding:24px;background:#f4f0ff;color:#211d43;font:15px Arial,sans-serif}
main{max-width:760px;margin:0 auto;background:#fff;border:1px solid #e8e1fa;border-radius:20px;overflow:hidden}
header{padding:24px;background:linear-gradient(120deg,#d5ccfa,#eeeaff)}
h1{margin:0 0 6px;font-size:22px}header p{margin:0;color:#625b82}
section{padding:18px}.message{padding:13px 15px;margin:0 0 10px;border-radius:14px;background:#f7f5fc;white-space:pre-wrap;overflow-wrap:anywhere}
.message.mine{background:#eeeaff}.meta{display:block;margin-bottom:5px;color:#716b8b;font-size:12px}
</style></head><body><main><header><h1>${escapeHtml(title)}</h1>
<p>@${escapeHtml(widget.peer.username)} · Exported from Novyn</p></header><section>
${htmlMessages}
</section></main></body></html>'''
        : 'Novyn chat with ${widget.peer.name} (@${widget.peer.username})\nExported: ${DateTime.now().toLocal()}\n\n$plainLines';

    try {
      final directory = await getTemporaryDirectory();
      final safeName =
          widget.peer.username.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final extension = format == 'html' ? 'html' : 'txt';
      final file = File('${directory.path}/novyn_chat_$safeName.$extension');
      await file.writeAsString(content, flush: true);
      await Share.shareXFiles(
        [
          XFile(
            file.path,
            mimeType: format == 'html' ? 'text/html' : 'text/plain',
          ),
        ],
        text: title,
        subject: title,
      );
    } catch (error) {
      if (mounted) {
        NovynAlert.show(
          context,
          'Could not export chat: $error',
          isError: true,
          title: 'Chat export failed',
          icon: Icons.ios_share_rounded,
        );
      }
    }
  }

  Future<void> _showContactInfo() async {
    if (widget.isGroup) {
      await _showGroupInfo();
      return;
    }
    HapticService.vibrate(NovynHapticType.light, category: HapticCategory.chat);
    final socket = context.read<SocketService>();
    // The chat route keeps the peer model it was opened with. If that peer
    // changes their username while this chat remains mounted, the socket
    // updates BackendContacts but this widget's original model is immutable.
    // Resolve the latest contact by its stable pre-rename uid before opening
    // Profile Info, otherwise the sheet shows the stale username.
    var profilePeer = widget.peer;
    for (final candidate in [...socket.contacts.friends, ...socket.contacts.discovered]) {
      if (candidate.uid == widget.peer.uid ||
          candidate.username.toLowerCase() == widget.peer.username.toLowerCase()) {
        profilePeer = candidate;
        break;
      }
    }
    final profileUsername = profilePeer.username;
    final mutePrefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final muteKey = 'novyn_mute_${profileUsername.toLowerCase()}';
    final initiallyMuted = mutePrefs.getBool(muteKey) ?? false;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileInfoScreen(
          user: profilePeer,
          initiallyMuted: initiallyMuted,
          loadBuddyStats: () => socket.fetchBuddyStats(profileUsername),
          onDisappearingMessagesChanged: (enabled) => socket.setDisappearingMessages(profileUsername, enabled),
          onVoiceCall: () {
            Navigator.pop(context);
            _startCall('voice');
          },
          onVideoCall: () {
            Navigator.pop(context);
            _startCall('video');
          },
          onSharedMedia: () {
            Navigator.pop(context);
            _showSharedMedia();
          },
          onPinnedMessages: () {
            Navigator.pop(context);
            _showPinnedMessages();
          },
          onWallpaper: () {
            Navigator.pop(context);
            _showWallpaperPicker();
          },
          initiallyBlocked: _isPeerBlocked(),
          onMute: () => _toggleMute(),
          onBlock: () => _toggleBlock(closeProfileOnSuccess: true),
          onClearChat: _clearChatHistory,
          onRemoveFriend: () async {
            socket.removeFriend(profileUsername);
            await HybridDbService.deleteChat(profileUsername);
            for (final message in socket.messages) {
              await HybridDbService.deleteMessage(message.id);
            }
            if (mounted) {
              Navigator.pop(context);
              Navigator.pop(context);
            }
          },
          onExportChat: _exportChat,
        ),
      ),
    );
  }

  bool _isNavigableChatMedia(Message candidate) {
    final attachment = candidate.attachment;
    if (attachment == null) return false;
    final kind = attachment['kind']?.toString().toLowerCase() ?? '';
    final mime = attachment['mime']?.toString().toLowerCase() ?? '';
    final name = attachment['name']?.toString().toLowerCase() ?? '';
    final url = attachment['url']?.toString().toLowerCase() ?? '';
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return kind == 'image' ||
        kind == 'video' ||
        mime.startsWith('image/') ||
        mime.startsWith('video/') ||
        const <String>[
          '.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic',
          '.mp4', '.mov', '.webm', '.m4v',
        ].any((extension) => name.endsWith(extension) || path.endsWith(extension));
  }

  List<Message> _currentChatMediaMessages() {
    final items = _socketService.messages
        .where(_isNavigableChatMedia)
        .toList(growable: true);
    items.sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    return items;
  }

  Future<List<Message>> _loadOlderMediaForViewer() async {
    final initialCount = _currentChatMediaMessages().length;
    for (var page = 0; page < 8 && _hasMore && mounted; page++) {
      final beforeCount = _socketService.messages.length;
      await _loadOlderMessages();
      if (!mounted) break;
      final updated = _currentChatMediaMessages();
      if (updated.length > initialCount) return updated;
      if (_socketService.messages.length <= beforeCount && !_hasMore) break;
    }
    return _currentChatMediaMessages();
  }

  Future<void> _openChatMedia(Message selectedMessage) async {
    final mediaItems = _currentChatMediaMessages();
    if (!mediaItems.any((item) => item.id == selectedMessage.id)) {
      mediaItems.add(selectedMessage);
      mediaItems.sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      });
    }
    final initialIndex =
        mediaItems.indexWhere((item) => item.id == selectedMessage.id);
    if (initialIndex < 0 || !mounted) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ChatMediaViewerScreen(
          messages: mediaItems,
          initialIndex: initialIndex,
          senderName: widget.isGroup
              ? selectedMessage.senderId
              : widget.peer.name,
          loadImageBytes: (media) {
            final mediaAttachment = media.attachment ?? <String, dynamic>{};
            return ChatAttachmentLoader.loadBytes(
              context,
              mediaAttachment,
              media,
            );
          },
          loadVideoFile: (media) async {
            final mediaAttachment = media.attachment ?? <String, dynamic>{};
            final preparedPath = await ChatAttachmentLoader.prepareFile(
              context,
              mediaAttachment,
              media,
            );
            return File(preparedPath);
          },
          onDownload: (media) async {
            final mediaAttachment = media.attachment ?? <String, dynamic>{};
            final mediaUrl = mediaAttachment['url']?.toString() ?? '';
            final mediaName =
                mediaAttachment['name']?.toString() ?? 'Attachment';
            await _downloadAttachment(
              context,
              mediaUrl,
              mediaName,
              message: media,
              attachment: mediaAttachment,
            );
          },
          loadOlderMessages: _loadOlderMediaForViewer,
          onReply: _startReply,
          onForward: _showForwardDialog,
          onFavorite: (media) {
            final username = (_myUid ?? '').trim();
            if (username.isEmpty) return;
            final recipient = widget.peer.uid.isNotEmpty
                ? widget.peer.uid
                : widget.peer.username;
            final socket = context.read<SocketService>();
            if (media.reactions[username] == '❤️') {
              socket.removeReaction(media.id, recipient);
            } else {
              socket.addReaction(media.id, '❤️', recipient);
            }
          },
        ),
      ),
    );
  }

}

// ── Message Bubble ─────────────────────────────────────────────────────────
class _AttachmentDownloadButton extends StatefulWidget {
  const _AttachmentDownloadButton({
    required this.messageId,
    required this.url,
    required this.onDownload,
    this.backgroundColor,
    this.iconColor,
  });

  final String messageId;
  final String url;
  final Future<bool> Function() onDownload;
  final Color? backgroundColor;
  final Color? iconColor;

  @override
  State<_AttachmentDownloadButton> createState() =>
      _AttachmentDownloadButtonState();
}

class _AttachmentDownloadButtonState
    extends State<_AttachmentDownloadButton> {
  late Future<bool> _downloadedFuture;
  bool _downloading = false;
  bool _downloaded = false;

  @override
  void initState() {
    super.initState();
    MediaStorageService.downloadStateRevision.addListener(
      _handleDownloadStateChanged,
    );
    _loadDownloadState();
  }

  void _handleDownloadStateChanged() {
    _loadDownloadState();
  }

  void _loadDownloadState() {
    _downloadedFuture = MediaStorageService.isAttachmentDownloaded(
      widget.messageId,
      widget.url,
    );
    _downloadedFuture.then((value) {
      if (mounted && value != _downloaded) {
        setState(() => _downloaded = value);
      }
    });
  }

  @override
  void dispose() {
    MediaStorageService.downloadStateRevision.removeListener(
      _handleDownloadStateChanged,
    );
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _AttachmentDownloadButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messageId != widget.messageId || oldWidget.url != widget.url) {
      _downloaded = false;
      _loadDownloadState();
    }
  }

  Future<void> _download() async {
    if (_downloading || _downloaded) return;
    setState(() => _downloading = true);
    try {
      final success = await widget.onDownload();
      if (mounted && success) setState(() => _downloaded = true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Widget _icon() {
    final color = widget.iconColor ?? Theme.of(context).colorScheme.primary;
    if (_downloading) {
      return SizedBox(
        width: 19,
        height: 19,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: color,
        ),
      );
    }
    return Icon(
      _downloaded ? Icons.download_done_rounded : Icons.download_rounded,
      color: color,
      size: 21,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.backgroundColor == null) {
      return IconButton(
        tooltip: _downloaded ? 'Downloaded' : 'Download attachment',
        onPressed: _downloading || _downloaded ? null : _download,
        icon: _icon(),
      );
    }
    return Material(
      color: widget.backgroundColor!,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _downloading || _downloaded ? null : _download,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(child: _icon()),
        ),
      ),
    );
  }
}

/// Defers image network/decryption work until the message list has been
/// idle briefly. This keeps image decode and encrypted attachment reads from
/// competing with touch-driven scroll frames. Once requested, the image stays
/// loaded when the user scrolls past it again.
class _DeferredChatImage extends StatefulWidget {
  const _DeferredChatImage({
    super.key,
    required this.scrollController,
    required this.imageBuilder,
    required this.placeholder,
  });

  final ScrollController scrollController;
  final WidgetBuilder imageBuilder;
  final Widget placeholder;

  @override
  State<_DeferredChatImage> createState() => _DeferredChatImageState();
}

class _DeferredChatImageState extends State<_DeferredChatImage> {
  ScrollPosition? _position;
  Timer? _loadTimer;
  bool _shouldLoadImage = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachScrollPosition();
  }

  @override
  void didUpdateWidget(covariant _DeferredChatImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      _attachScrollPosition();
    }
  }

  void _attachScrollPosition() {
    final nextPosition = widget.scrollController.hasClients
        ? widget.scrollController.position
        : null;
    if (!identical(nextPosition, _position)) {
      _position?.isScrollingNotifier.removeListener(_handleScrollChanged);
      _position = nextPosition;
      _position?.isScrollingNotifier.addListener(_handleScrollChanged);
    }
    _scheduleImageLoadWhenIdle();
  }

  void _handleScrollChanged() {
    if (_position?.isScrollingNotifier.value == true) {
      _loadTimer?.cancel();
      _loadTimer = null;
    } else {
      _scheduleImageLoadWhenIdle();
    }
  }

  void _scheduleImageLoadWhenIdle() {
    _loadTimer?.cancel();
    if (_shouldLoadImage || _position?.isScrollingNotifier.value == true) {
      return;
    }
    _loadTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted || _position?.isScrollingNotifier.value == true) return;
      setState(() => _shouldLoadImage = true);
    });
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _position?.isScrollingNotifier.removeListener(_handleScrollChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _shouldLoadImage ? widget.imageBuilder(context) : widget.placeholder;
  }
}

/// Defers network thumbnail decoding until chat scrolling settles.
///
/// Video messages stay a fixed-size lightweight placeholder while the user is
/// moving through the conversation. The thumbnail is requested once scrolling
/// has been idle briefly, so image decode/texture upload does not compete with
/// the scroll frames. Once loaded, the image remains mounted during later
/// scrolls to avoid placeholder/image flicker.
class _DeferredChatVideoThumbnail extends StatefulWidget {
  const _DeferredChatVideoThumbnail({
    super.key,
    required this.url,
    required this.scrollController,
    required this.headers,
    required this.cacheWidth,
    required this.cacheHeight,
  });

  final String url;
  final ScrollController scrollController;
  final Map<String, String> headers;
  final int cacheWidth;
  final int cacheHeight;

  @override
  State<_DeferredChatVideoThumbnail> createState() =>
      _DeferredChatVideoThumbnailState();
}

class _DeferredChatVideoThumbnailState
    extends State<_DeferredChatVideoThumbnail> {
  ScrollPosition? _position;
  Timer? _loadTimer;
  bool _shouldLoadImage = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachScrollPosition();
  }

  @override
  void didUpdateWidget(covariant _DeferredChatVideoThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _loadTimer?.cancel();
      _shouldLoadImage = false;
    }
    if (oldWidget.scrollController != widget.scrollController) {
      _attachScrollPosition();
    } else if (oldWidget.url != widget.url) {
      _scheduleImageLoadWhenIdle();
    }
  }

  void _attachScrollPosition() {
    final nextPosition = widget.scrollController.hasClients
        ? widget.scrollController.position
        : null;
    if (!identical(nextPosition, _position)) {
      _position?.isScrollingNotifier.removeListener(_handleScrollChanged);
      _position = nextPosition;
      _position?.isScrollingNotifier.addListener(_handleScrollChanged);
    }
    _scheduleImageLoadWhenIdle();
  }

  void _handleScrollChanged() {
    if (_position?.isScrollingNotifier.value == true) {
      _loadTimer?.cancel();
      _loadTimer = null;
    } else {
      _scheduleImageLoadWhenIdle();
    }
  }

  void _scheduleImageLoadWhenIdle() {
    _loadTimer?.cancel();
    if (_shouldLoadImage || _position?.isScrollingNotifier.value == true) {
      return;
    }
    _loadTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted || _position?.isScrollingNotifier.value == true) return;
      setState(() => _shouldLoadImage = true);
    });
  }

  Widget _placeholder() => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF454078), Color(0xFF211D43)],
          ),
        ),
        child: Center(
          child: Icon(Icons.videocam_rounded,
              color: Colors.white70, size: 48),
        ),
      );

  @override
  void dispose() {
    _loadTimer?.cancel();
    _position?.isScrollingNotifier.removeListener(_handleScrollChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_shouldLoadImage) return _placeholder();
    final placeholder = _placeholder();
    return Image.network(
      widget.url,
      headers: widget.headers,
      width: 236,
      height: 188,
      cacheWidth: widget.cacheWidth,
      cacheHeight: widget.cacheHeight,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
          wasSynchronouslyLoaded || frame != null ? child : placeholder,
      errorBuilder: (_, __, ___) => placeholder,
    );
  }
}

class _MessageBubble extends StatelessWidget {
  String? _extractFirstUrl(String text) => extractFirstChatUrl(text);

  bool _shouldShowMessageCaption(dynamic message) {
    const placeholders = <String>{
      '[file]',
      '[audio]',
      '[voice]',
      '[voice message]',
      '[video]',
      '[image]',
      '[media]',
    };
    final text = message.text?.toString() ?? '';
    if (text.trim().isEmpty) return false;
    if (message.attachment is! Map) return true;
    return !placeholders.contains(text.trim().toLowerCase());
  }

  Widget _buildLinkPreview(BuildContext context, String url) =>
      RichLinkPreviewCard(
        url: url,
        maxWidth: 245,
        imageHeight: 112,
        margin: const EdgeInsets.only(top: 8),
      );

  final dynamic message;
  final ScrollController scrollController;
  final bool showAvatar;
  final bool showMeta;
  final UserModel peer;
  final bool isGroup;
  final String messageStatus;
  final String myUid;
  final List<String> quickEmojis;
  final bool useDinoTheme;
  final ValueChanged<dynamic>? onReply;
  final ValueChanged<dynamic>? onForward;
  final ValueChanged<Message>? onOpenMedia;
  final ValueChanged<Message>? onSave;

  const _MessageBubble({
    super.key,
    required this.message,
    required this.scrollController,
    required this.showAvatar,
    this.showMeta = true,
    required this.peer,
    this.isGroup = false,
    this.messageStatus = 'sent',
    this.myUid = '',
    this.quickEmojis = defaultQuickReactionEmojis,
    this.useDinoTheme = false,
    this.onReply,
    this.onForward,
    this.onOpenMedia,
    this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final isMe = message.isFromMe as bool;
    final time = _formatTime(
        message.createdAt, context.read<SettingsService>().timeFormat);
    final reactions = Map<String, String>.from(message.reactions ?? {});
    final labelScale = context.select<SettingsService, double>(
      (settings) => settings.chatLabelSize,
    );
    final messageTextScale = context.select<SettingsService, double>(
      (settings) => settings.messageTextSize,
    );
    final linkPreviewsEnabled = context.select<SettingsService, bool>(
      (settings) => settings.chatLinkPreviews,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: showMeta ? 8 : 3),
      child: Row(
        mainAxisAlignment:
            isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isMe) ...[
            if (showAvatar)
              UserAvatar(
                name: isGroup ? message.senderId.toString() : peer.name,
                photoUrl: isGroup ? '' : peer.photoUrl,
                radius: 14,
              )
            else
              const SizedBox(width: 28),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Column(
              crossAxisAlignment:
                  isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                if (isGroup && !isMe)
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 3),
                    child: Text(
                      message.senderId.toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 10 * labelScale,
                        fontWeight: FontWeight.w700,
                        color: useDinoTheme
                            ? _dinoChatAccent
                            : Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                // ── Bubble with long-press ──────────────────────────────
                GestureDetector(
                  // Double-tap a bubble to apply the familiar quick ❤️ reaction.
                  // Long-press opens the floating message actions and reaction popup.
                  onDoubleTap: () => _toggleReaction(context, '❤️'),
                  onLongPressStart: (details) {
                    final touchAnchor = Rect.fromCenter(
                      center: details.globalPosition,
                      width: 240,
                      height: 72,
                    );
                    _showReactionPicker(context, touchAnchor);
                  },
                  child: Container(
                                        padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.78,
                    ),
                    decoration: BoxDecoration(
                      // Dino uses its own fixed palette; Default follows the
                      // selected app accent exactly as before.
                      gradient: isMe && !useDinoTheme
                          ? LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Theme.of(context).colorScheme.primary,
                                Color.lerp(
                                  Theme.of(context).colorScheme.primary,
                                  Colors.black,
                                  0.11,
                                )!,
                              ],
                            )
                          : null,
                      color: useDinoTheme
                          ? (isMe ? _dinoOutgoingBubble : _dinoIncomingBubble)
                          : isMe
                              ? null
                              : (Theme.of(context).brightness == Brightness.dark
                                  ? const Color(0xFF1D1C2A)
                                  : Colors.white),
                      border: useDinoTheme
                          ? Border.all(
                              color: isMe
                                  ? const Color(0xFFC7DDB2)
                                  : const Color(0xFFE2EBDD),
                            )
                          : isMe
                              ? null
                              : Border.all(
                                  color: Theme.of(context).brightness ==
                                          Brightness.dark
                                      ? const Color(0x18BEB8FF)
                                      : const Color(0x166D5DFC),
                                ),
                      // Match the asymmetric, soft chat balloons in the supplied reference.
                      // Outgoing bubbles taper at the lower-right; incoming at
                      // the lower-left. Keep the opposite corners fully rounded.
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(20),
                        topRight: const Radius.circular(20),
                        bottomLeft: Radius.circular(isMe ? 20 : 6),
                        bottomRight: Radius.circular(isMe ? 6 : 20),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isMe ? 0.07 : 0.02,
                          ),
                          blurRadius: isMe ? 4 : 3,
                          offset: Offset(0, isMe ? 2 : 1),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Reply quote
                        if (message.replyToText != null &&
                            message.replyToText != '🔒 Encrypted message') ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            margin: const EdgeInsets.only(bottom: 7),
                            decoration: BoxDecoration(
                              color: useDinoTheme
                                  ? _dinoOutgoingBubble.withValues(alpha: .52)
                                  : isMe
                                      ? Colors.white.withValues(alpha: 0.15)
                                      : Theme.of(context)
                                          .colorScheme
                                          .primary
                                          .withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(14),
                              border: Border(
                                left: BorderSide(
                                  color: useDinoTheme
                                      ? _dinoChatAccent
                                      : isMe
                                          ? Colors.white.withValues(alpha: 0.6)
                                          : Theme.of(context).colorScheme.primary,
                                  width: 3,
                                ),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  message.replyToSender ?? '',
                                  style: TextStyle(
                                    fontFamily: 'PlusJakartaSans',
                                    fontSize: 11 *
                                        labelScale,
                                    fontWeight: FontWeight.w700,
                                    color: useDinoTheme
                                        ? _dinoChatAccent
                                        : isMe
                                            ? Colors.white.withValues(alpha: 0.9)
                                            : Theme.of(context).colorScheme.primary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  message.replyToText ?? '',
                                  style: TextStyle(
                                    fontFamily: 'PlusJakartaSans',
                                    fontSize: 12 *
                                        labelScale,
                                    color: useDinoTheme
                                        ? _dinoChatInk.withValues(alpha: .76)
                                        : isMe
                                            ? Colors.white.withValues(alpha: 0.7)
                                            : const Color(0xFF64748B),
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                        if ((message.pinnedAt?.toString().isNotEmpty ?? false))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.push_pin_rounded, size: 11),
                                SizedBox(width: 4),
                                Text('Pinned message',
                                    style: TextStyle(
                                        fontFamily: 'PlusJakartaSans',
                                        fontSize: 10 *
                                            labelScale,
                                        fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                        if (message.game is Map &&
                            !( !isGroup &&
                               (message.game as Map)['state']?.toString() == 'in_progress' &&
                               (message.game as Map)['lastMoveBy'] == null)) ...[
                          GameMessageCard(
                            messageId: message.id.toString(),
                            game:
                                Map<String, dynamic>.from(message.game as Map),
                            currentUsername: myUid,
                            peerUsername:
                                peer.uid.isNotEmpty ? peer.uid : peer.username,
                            isGroup: isGroup,
                          ),
                          const SizedBox(height: 6),
                        ],
                        if (message.riddle is Map) ...[
                          RiddleMessageCard(
                            messageId: message.id.toString(),
                            fromUsername: isGroup
                                ? (peer.uid.isNotEmpty
                                    ? peer.uid
                                    : peer.username)
                                : message.senderId.toString(),
                            riddle: Map<String, dynamic>.from(
                                message.riddle as Map),
                            isMe: isMe,
                            isGroup: isGroup,
                          ),
                          const SizedBox(height: 6),
                        ],
                        if (message.poll is Map) ...[
                          _buildPollCard(context, message.poll as Map),
                          const SizedBox(height: 6),
                        ],
                        if (message.attachment is Map &&
                            message.attachment['url'] != null) ...[
                          _buildAttachmentPreview(
                              context, message.attachment as Map, message: message),
                          const SizedBox(height: 6),
                        ],
                        if (_shouldShowMessageCaption(message))
                          ChatLinkText(
                            text: novynEmojiText(message.text as String),
                            style: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 15 *
                                  messageTextScale,
                              height: 1.35,
                              color: useDinoTheme
                                  ? _dinoChatInk
                                  : isMe
                                      ? Colors.white
                                      : Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        if (linkPreviewsEnabled &&
                            _extractFirstUrl(message.text as String) != null)
                          _buildLinkPreview(context,
                              _extractFirstUrl(message.text as String)!),
                        if (message.edited == true)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              'edited',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 10 *
                                    labelScale,
                                fontStyle: FontStyle.italic,
                                color: useDinoTheme
                                    ? _dinoChatMeta
                                    : isMe
                                        ? Colors.white.withValues(alpha: 0.5)
                                        : const Color(0xFF94A3B8),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                // ── Reactions row ───────────────────────────────────────
                if (reactions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: _ReactionsRow(
                      reactions: reactions,
                      myUid: myUid,
                      onTap: (emoji) => _toggleReaction(context, emoji),
                    ),
                  ),

                // ── Time + tick ─────────────────────────────────────────
                if (showMeta) ...[
                  const SizedBox(height: 3),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (message.edited == true)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Text(
                            'edited',
                            style: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 10 *
                                  labelScale,
                              fontStyle: FontStyle.italic,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                        ),
                      if (!isMe || messageStatus == 'failed')
                        Text(
                          time,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 10 * labelScale,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      if (isMe) ...[
                        const SizedBox(width: 3),
                        _buildTick(
                          context,
                          message,
                          useDinoTheme: useDinoTheme,
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (isMe) const SizedBox(width: 4),
        ],
      ),
    );
  }

  void _showReactionPicker(BuildContext context, Rect bubbleRect) {
    HapticService.vibrate(
      NovynHapticType.medium,
      category: HapticCategory.chat,
    );

    final emojis = quickEmojis.isEmpty
        ? defaultQuickReactionEmojis
        : quickEmojis;
    final isMine = message.isFromMe as bool;
    final canCopy = message.text.toString().trim().isNotEmpty &&
        message.text.toString() != '🔒 Encrypted message';
    final socket = context.read<SocketService>();
    final messageId = message.id.toString();
    final status = socket.messageStatusFor(messageId);
    final deliveredAt = socket.messageDeliveredAtFor(messageId);
    final seenAt = socket.messageSeenAtFor(messageId);
    final timeFormat = context.read<SettingsService>().timeFormat;
    final sentAt = message.createdAt as DateTime;
    final isPinned = message.pinnedAt?.toString().isNotEmpty ?? false;
    final canEdit = isMine && !messageId.startsWith('tmp_') && !message.isEncrypted;
    final scheme = Theme.of(context).colorScheme;

    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss message options',
      barrierColor: Colors.black.withValues(alpha: .42),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final media = MediaQuery.of(dialogContext);
        final screen = media.size;
        final insets = media.padding;
        final popupWidth = math.min(304.0, screen.width - 32).toDouble();

        final actions = <Widget>[
          _ActionItem(
            icon: Icons.reply_rounded,
            label: 'Reply',
            color: scheme.onSurfaceVariant,
            onTap: () {
              Navigator.of(dialogContext).pop();
              onReply?.call(message);
            },
          ),
          if (canCopy)
            _ActionItem(
              icon: Icons.copy_rounded,
              label: 'Copy text',
              color: scheme.onSurfaceVariant,
              onTap: () async {
                await Clipboard.setData(
                  ClipboardData(text: message.text.toString()),
                );
                if (!dialogContext.mounted) return;
                Navigator.of(dialogContext).pop();
                NovynAlert.showEvent(context, NovynAlertEvent.textCopied);
              },
            ),
          _ActionItem(
            icon: Icons.forward_rounded,
            label: 'Forward',
            color: scheme.onSurfaceVariant,
            onTap: () {
              Navigator.of(dialogContext).pop();
              onForward?.call(message);
            },
          ),
          _ActionItem(
            icon: Icons.bookmark_add_outlined,
            label: 'Save',
            color: scheme.onSurfaceVariant,
            onTap: () {
              Navigator.of(dialogContext).pop();
              onSave?.call(message);
            },
          ),
          _ActionItem(
            icon: Icons.push_pin_outlined,
            label: isPinned ? 'Unpin' : 'Pin',
            color: scheme.onSurfaceVariant,
            onTap: () {
              Navigator.of(dialogContext).pop();
              if (isPinned) {
                socket.unpinMessage(
                  messageId,
                  peer.uid.isNotEmpty ? peer.uid : peer.username,
                );
                NovynAlert.show(
                  context,
                  'Removed from the top of this chat.',
                  title: 'Message unpinned',
                  icon: Icons.push_pin_outlined,
                  tone: NovynAlertTone.neutral,
                );
              } else {
                socket.pinMessage(
                  messageId,
                  peer.uid.isNotEmpty ? peer.uid : peer.username,
                );
                NovynAlert.showEvent(
                  context,
                  NovynAlertEvent.messagePinned,
                );
              }
            },
          ),
          if (canEdit)
            _ActionItem(
              icon: Icons.edit_outlined,
              label: 'Edit',
              color: scheme.onSurfaceVariant,
              onTap: () {
                Navigator.of(dialogContext).pop();
                _showEditDialog(context);
              },
            ),
          _ActionItem(
            icon: Icons.delete_outline_rounded,
            label: 'Delete',
            color: const Color(0xFFE53935),
            onTap: () {
              Navigator.of(dialogContext).pop();
              _deleteMessage(context, forEveryone: isMine);
            },
          ),
        ];

        final statusHeight = isMine ? 88.0 : 0.0;
        final estimatedMenuHeight =
            statusHeight + actions.length * 58.0 + math.max(0, actions.length - 1);
        final availableHeight =
            math.max(240.0, screen.height - insets.top - insets.bottom - 24);
        final maxMenuHeight = math.min(
          estimatedMenuHeight,
          math.min(availableHeight, screen.height * .70),
        ).toDouble();
        final belowTop = bubbleRect.bottom + 12;
        final fitsBelow =
            screen.height - insets.bottom - belowTop >= maxMenuHeight + 8;
        final menuTop = (fitsBelow
                ? belowTop
                : math.max(insets.top + 12, bubbleRect.top - maxMenuHeight - 12))
            .toDouble();
        final reactionTop = (fitsBelow
                ? math.max(insets.top + 12, bubbleRect.top - 66)
                : math.max(insets.top + 12, menuTop - 64))
            .toDouble();
        final maxLeft = math.max(16.0, screen.width - popupWidth - 16.0);
        final desiredLeft =
            isMine ? bubbleRect.right - popupWidth : bubbleRect.left;
        final popupLeft = desiredLeft.clamp(16.0, maxLeft).toDouble();

        Widget statusCell(
          String statusKey,
          String label,
          DateTime? timestamp, {
          bool active = true,
        }) {
          return Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Opacity(
                  opacity: active ? 1 : .38,
                  child: MessageStatusIndicator(
                    status: statusKey,
                    color: scheme.onSurfaceVariant,
                    size: 22,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  timestamp == null
                      ? (active ? 'Recorded' : '—')
                      : _formatTime(timestamp, timeFormat),
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
        }

        final statusPanel = Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(8, 13, 8, 12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(24),
            ),
          ),
          child: Row(
            children: [
              statusCell('sent', 'Sent', sentAt),
              statusCell(
                'delivered',
                'Delivered',
                deliveredAt,
                active: status == 'delivered' || status == 'seen',
              ),
              statusCell(
                'seen',
                'Seen',
                seenAt,
                active: status == 'seen',
              ),
            ],
          ),
        );

        return Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(dialogContext).pop(),
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                left: popupLeft,
                top: reactionTop,
                width: popupWidth,
                child: Material(
                  color: scheme.surface,
                  elevation: 16,
                  shadowColor: Colors.black.withValues(alpha: .24),
                  borderRadius: BorderRadius.circular(40),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    child: Row(
                      children: emojis.map((emoji) {
                        return Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(32),
                            onTap: () {
                              Navigator.of(dialogContext).pop();
                              _toggleReaction(context, emoji);
                            },
                            child: SizedBox(
                              height: 42,
                              child: Center(
                                child: Text(
                                  novynCustomEmojis[emoji] ?? emoji,
                                  style: const TextStyle(fontSize: 24),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: popupLeft,
                top: menuTop,
                width: popupWidth,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxMenuHeight),
                  child: Material(
                    color: scheme.surface,
                    elevation: 18,
                    shadowColor: Colors.black.withValues(alpha: .28),
                    borderRadius: BorderRadius.circular(25),
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isMine) statusPanel,
                          for (var index = 0; index < actions.length; index++) ...[
                            actions[index],
                            if (index < actions.length - 1)
                              Divider(
                                height: 1,
                                thickness: 1,
                                color: scheme.outlineVariant
                                    .withValues(alpha: .42),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: .96, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  Widget _buildPollCard(BuildContext context, Map poll) {
    final rawOptions = poll['options'];
    final options =
        rawOptions is List ? rawOptions.whereType<Map>().toList() : <Map>[];
    final scheme = Theme.of(context).colorScheme;
    final totalVotes = options.fold<int>(0, (sum, option) {
      final votes = option['votes'];
      return sum + (votes is List ? votes.length : 0);
    });
    return Container(
      width: 270,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.poll_rounded, size: 17),
              const SizedBox(width: 7),
              Text('POLL',
                  style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize:
                          10 * context.watch<SettingsService>().chatLabelSize,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1)),
              const Spacer(),
              Text('$totalVotes votes',
                  style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize:
                          10 * context.watch<SettingsService>().chatLabelSize,
                      color: scheme.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            poll['question']?.toString() ?? 'Poll',
            style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 14,
                fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          ...options.map((option) {
            final votes = option['votes'] is List
                ? List<String>.from(option['votes'].map((v) => v.toString()))
                : <String>[];
            final count = votes.length;
            final selected =
                votes.any((vote) => vote.toLowerCase() == myUid.toLowerCase());
            final ratio = totalVotes == 0 ? 0.0 : count / totalVotes;
            return Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: InkWell(
                onTap: () => context.read<SocketService>().votePoll(
                      message.id.toString(),
                      option['id']?.toString() ?? '',
                      peer.uid.isNotEmpty ? peer.uid : peer.username,
                      isGroup: isGroup,
                    ),
                borderRadius: BorderRadius.circular(9),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                        color:
                            selected ? scheme.primary : scheme.outlineVariant),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                              child: Text(option['text']?.toString() ?? '',
                                  style: TextStyle(
                                      fontFamily: 'PlusJakartaSans',
                                      fontSize: 12 *
                                          context
                                              .watch<SettingsService>()
                                              .chatLabelSize,
                                      fontWeight: FontWeight.w600))),
                          Text('$count',
                              style: TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 11 *
                                      context
                                          .watch<SettingsService>()
                                          .chatLabelSize,
                                  color: Color(0xFF94A3B8))),
                          if (selected)
                            const Padding(
                                padding: EdgeInsets.only(left: 5),
                                child: Icon(Icons.check_circle, size: 14)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: LinearProgressIndicator(
                          value: ratio,
                          minHeight: 4,
                          backgroundColor: scheme.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const Text('Tap an option to vote or change your vote',
              style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 9,
                  color: Color(0xFF94A3B8))),
        ],
      ),
    );
  }

  Future<bool> _downloadAttachment(
    BuildContext context,
    String url,
    String name, {
    Message? message,
    Map? attachment,
  }) async {
    try {
      final file = message != null && attachment != null
          ? File(await ChatAttachmentLoader.prepareFile(context, attachment, message))
          : await ApiService.downloadMedia(url, name);
      final mime = attachment?['mime']?.toString() ?? _mimeForFile(name);
      final kind = mime.startsWith('image/')
          ? 'image'
          : mime.startsWith('video/')
              ? 'video'
              : mime.startsWith('audio/')
                  ? 'audio'
                  : 'file';
      final saved = await MediaStorageService.exportToDevice(file, kind);
      if (!context.mounted || !saved) return false;
      if (message != null) {
        await MediaStorageService.markAttachmentDownloaded(
          messageId: message.id,
          url: url,
          localPath: file.path,
        );
      }
      NovynAlert.show(
        context,
        kind == 'image' || kind == 'video'
            ? 'Saved to your Gallery and Novyn Downloads.'
            : 'Saved using the system Files picker.',
        title: 'Saved',
        icon: Icons.download_done_rounded,
        tone: NovynAlertTone.success,
      );
      return true;
    } catch (error) {
      if (!context.mounted) return false;
      NovynAlert.show(
        context,
        'Download failed: $error',
        isError: true,
        title: 'Download failed',
        icon: Icons.download_rounded,
      );
      return false;
    }
  }

  Widget _buildAttachmentPreview(BuildContext context, Map attachment, {Message? message}) {
    final url = attachment['url']?.toString() ?? '';
    final name = attachment['name']?.toString().trim().isNotEmpty == true
        ? attachment['name'].toString().trim()
        : 'Attachment';
    final encrypted = attachment['encrypted'] == true && message != null;
    final rawKind = attachment['kind']?.toString().toLowerCase() ?? '';
    final mime = attachment['mime']?.toString().toLowerCase() ?? '';
    final mediaPath = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    final fileHint = name.toLowerCase();
    final sizeBytes = (attachment['size'] as num?)?.toInt();
    final durationSeconds = (attachment['duration'] as num?)?.toInt();
    final isImage = rawKind == 'image' ||
        mime.startsWith('image/') ||
        const ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic'].any(
            (extension) =>
                mediaPath.endsWith(extension) || fileHint.endsWith(extension));
    final isVideo = rawKind == 'video' ||
        mime.startsWith('video/') ||
        const ['.mp4', '.mov', '.webm', '.m4v'].any((extension) =>
            mediaPath.endsWith(extension) || fileHint.endsWith(extension));
    final isAudio = rawKind == 'audio' || mime.startsWith('audio/') ||
        const ['.mp3', '.m4a', '.aac', '.wav', '.ogg', '.flac'].any(
          (extension) =>
              mediaPath.endsWith(extension) || fileHint.endsWith(extension),
        );
    final isOutgoing = message?.isFromMe == true;

    String formatSize(int? bytes) {
      if (bytes == null || bytes <= 0) return '';
      if (bytes < 1024) return '$bytes B';
      if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }

    if (isAudio && url.isNotEmpty) {
      return ChatAudioMessageBubble(
        url: url,
        isOutgoing: isOutgoing,
        durationSeconds: durationSeconds,
        sizeBytes: sizeBytes,
        requiresLocalSource: encrypted,
        findLocalSource: () =>
            ChatAttachmentLoader.findPreparedFile(attachment, message!),
        prepareLocalSource: () =>
            ChatAttachmentLoader.prepareFile(context, attachment, message!),
      );
    }

    if ((isImage || isVideo) && url.isNotEmpty) {
      final scheme = Theme.of(context).colorScheme;
      final mediaDpr = MediaQuery.devicePixelRatioOf(context);
      // Full-screen photos are decoded close to display resolution instead
      // of decoding an arbitrarily large original into the chat UI isolate.
      final fullscreenImageCacheWidth = math.min(
        4096,
        (MediaQuery.sizeOf(context).width * mediaDpr * 2).round(),
      ).toInt();
      // Do not download/decrypt an entire encrypted video just to render its
      // thumbnail. Video bytes are loaded only after the user opens the clip.
      final thumbnailUrl = attachment['thumbnailUrl']?.toString() ??
          attachment['thumbnail']?.toString() ??
          '';

      Widget imageContent({
        required double? width,
        required double? height,
        required BoxFit fit,
      }) {
        if (!encrypted) {
          return Image.network(
            url,
            headers: ApiService.imageHeaders,
            width: width,
            height: height,
            cacheWidth: width == null
                ? fullscreenImageCacheWidth
                : (width * mediaDpr).round(),
            cacheHeight: height == null
                ? null
                : (height * mediaDpr).round(),
            fit: fit,
            gaplessPlayback: true,
            filterQuality: width == null
                ? FilterQuality.medium
                : FilterQuality.low,
            errorBuilder: (_, __, ___) => SizedBox(
              width: width,
              height: height,
              child: const Center(child: Icon(Icons.broken_image_outlined)),
            ),
          );
        }
        final imageFuture =
            ChatAttachmentLoader.loadBytes(context, attachment, message!);
        return FutureBuilder<Uint8List>(
          future: imageFuture,
          builder: (context, snapshot) {
            if (snapshot.hasData) {
              return Image.memory(
                snapshot.data!,
                width: width,
                height: height,
                cacheWidth: width == null
                    ? fullscreenImageCacheWidth
                    : (width * mediaDpr).round(),
                cacheHeight: height == null
                    ? null
                    : (height * mediaDpr).round(),
                fit: fit,
                gaplessPlayback: true,
                filterQuality: width == null
                    ? FilterQuality.medium
                    : FilterQuality.low,
                errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined),
              );
            }
            return SizedBox(
              width: width,
              height: height,
              child: Center(
                child: snapshot.hasError
                    ? const Icon(Icons.lock_outline_rounded)
                    : const CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          },
        );
      }

      Future<void> openMedia() async {
        final current = message;
        if (current is Message) onOpenMedia?.call(current);
      }

      Widget mediaFrame;
      if (isImage) {
        mediaFrame = _DeferredChatImage(
          key: ValueKey<String>(
            'chat-image:${message?.id ?? ''}:$url:${attachment['iv'] ?? ''}',
          ),
          scrollController: scrollController,
          imageBuilder: (_) =>
              imageContent(width: 236, height: 188, fit: BoxFit.cover),
          placeholder: SizedBox(
            width: 236,
            height: 188,
            child: DecoratedBox(
              decoration: BoxDecoration(color: scheme.surfaceContainerLow),
              child: Center(
                child: Icon(
                  Icons.image_outlined,
                  color: scheme.onSurfaceVariant.withValues(alpha: .55),
                  size: 28,
                ),
              ),
            ),
          ),
        );
      } else {
        mediaFrame = SizedBox(
          width: 236,
          height: 188,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (thumbnailUrl.isNotEmpty)
                _DeferredChatVideoThumbnail(
                  key: ValueKey<String>('video-thumbnail:$thumbnailUrl'),
                  url: thumbnailUrl,
                  scrollController: scrollController,
                  headers: ApiService.imageHeaders,
                  // Cap decode dimensions so unusually high-density devices do
                  // not decode a larger bitmap than this compact preview needs.
                  cacheWidth: (236 * mediaDpr).round().clamp(1, 640).toInt(),
                  cacheHeight: (188 * mediaDpr).round().clamp(1, 512).toInt(),
                )
              else
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF454078), Color(0xFF211D43)],
                    ),
                  ),
                  child: Center(
                    child: Icon(Icons.videocam_rounded, color: Colors.white70, size: 48),
                  ),
                ),
              ColoredBox(color: Colors.black.withValues(alpha: .20)),
              Center(
                child: Container(
                  width: 54,
                  height: 54,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.play_arrow_rounded, color: scheme.primary, size: 34),
                ),
              ),
              Positioned(
                left: 12,
                bottom: 10,
                child: Row(
                  children: [
                    const Icon(Icons.videocam_rounded, color: Colors.white, size: 15),
                    const SizedBox(width: 5),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 175),
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }

      return Container(
        width: 244,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: isOutgoing ? scheme.primary : scheme.surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: isOutgoing
                ? scheme.primary
                : scheme.outlineVariant.withValues(alpha: .4),
            width: isOutgoing ? 2 : 1,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(17),
          child: Material(
            color: isOutgoing
                ? scheme.primary.withValues(alpha: .16)
                : scheme.surfaceContainerLow,
            child: InkWell(
              onTap: openMedia,
              child: Stack(
                children: [
                  RepaintBoundary(child: mediaFrame),
                  if (isImage && isOutgoing)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Colors.white.withValues(alpha: .15),
                              width: 1,
                            ),
                            borderRadius: BorderRadius.circular(17),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final extension = name.contains('.')
        ? name.split('.').last.toUpperCase()
        : (mime.split('/').last.toUpperCase() == 'OCTET-STREAM'
            ? 'FILE'
            : mime.split('/').last.toUpperCase());
    final fileType = extension == 'PDF' ? 'PDF' : extension;
    final subtitle = [
      fileType,
      if (formatSize(sizeBytes).isNotEmpty) formatSize(sizeBytes),
    ].join(' · ');
    final scheme = Theme.of(context).colorScheme;
    final fileIcon = switch (extension) {
      'PDF' => Icons.picture_as_pdf_rounded,
      'DOC' || 'DOCX' || 'TXT' => Icons.description_rounded,
      'XLS' || 'XLSX' || 'CSV' => Icons.table_chart_rounded,
      'ZIP' || 'RAR' || '7Z' => Icons.folder_zip_rounded,
      _ => Icons.insert_drive_file_rounded,
    };

    Future<void> openDocument() async {
      if (url.isEmpty) return;
      if (encrypted) {
        await _downloadAttachment(
          context, url, name, message: message, attachment: attachment,
        );
        return;
      }
      final uri = Uri.tryParse(url);
      if (uri == null) return;
      try {
        final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (!opened && context.mounted) {
          NovynToast.show(context, 'No app could open this attachment.', isError: true);
        }
      } catch (_) {
        if (context.mounted) {
          NovynToast.show(context, 'Could not open this attachment.', isError: true);
        }
      }
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: isOutgoing ? scheme.primary : scheme.surface,
          borderRadius: BorderRadius.circular(22).copyWith(
            bottomRight: isOutgoing ? const Radius.circular(8) : const Radius.circular(22),
            bottomLeft: isOutgoing ? const Radius.circular(22) : const Radius.circular(8),
          ),
          border: isOutgoing
              ? Border.all(color: scheme.primary.withValues(alpha: .35), width: 1)
              : null,
        ),
        child: Material(
          color: isOutgoing
              ? Colors.white.withValues(alpha: .16)
              : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(17),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
            child: Row(
              children: [
                InkWell(
                  onTap: openDocument,
                  borderRadius: BorderRadius.circular(15),
                  child: Container(
                    width: 46,
                    height: 48,
                    decoration: BoxDecoration(
                      color: isOutgoing ? Colors.white : scheme.primary,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          fileIcon,
                          size: 23,
                          color: isOutgoing ? scheme.primary : Colors.white,
                        ),
                        Text(
                          fileType.length > 5 ? 'FILE' : fileType,
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            color: isOutgoing ? scheme.primary : Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: openDocument,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isOutgoing ? Colors.white : scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: isOutgoing
                                ? Colors.white.withValues(alpha: .78)
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                if (isOutgoing)
                  Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: openDocument,
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(
                          Icons.check_rounded,
                          color: scheme.primary,
                          size: 21,
                        ),
                      ),
                    ),
                  )
                else
                  _AttachmentDownloadButton(
                    messageId: message?.id?.toString() ?? '',
                    url: url,
                    backgroundColor: scheme.primary,
                    iconColor: Colors.white,
                    onDownload: () => _downloadAttachment(
                      context, url, name,
                      message: message, attachment: attachment,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showEditDialog(BuildContext context) {
    final ctrl = TextEditingController(text: message.text as String);
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Edit message',
            style: TextStyle(
                fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w700)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 4,
          minLines: 1,
          decoration: InputDecoration(
            filled: true,
            fillColor: Theme.of(context).colorScheme.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              final newText = ctrl.text.trim();
              if (newText.isNotEmpty && newText != message.text) {
                context.read<SocketService>().editMessage(
                      message.id as String,
                      newText,
                      peer.uid,
                    );
              }
              Navigator.pop(context);
            },
            child: Text('Save',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteMessage(BuildContext context,
      {required bool forEveryone}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(forEveryone ? 'Delete for everyone?' : 'Delete for me?'),
        content: Text(forEveryone
            ? 'This message will be removed for everyone in this chat.'
            : 'This message will be removed only from your chat.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style:
                TextButton.styleFrom(foregroundColor: const Color(0xFFEF4444)),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    context.read<SocketService>().deleteMessage(
          message.id as String,
          peer.uid.isNotEmpty ? peer.uid : peer.username,
          forEveryone: forEveryone,
        );
  }

  void _toggleReaction(BuildContext context, String emoji) {
    final socket = context.read<SocketService>();
    final reactions = Map<String, String>.from(message.reactions ?? {});
    final reactionGlyph = novynCustomEmojis[emoji] ?? emoji;
    final currentEmoji = reactions[myUid];

    if (currentEmoji == reactionGlyph) {
      // Remove reaction
      socket.removeReaction(message.id as String, peer.uid);
    } else {
      // Add/change reaction
      socket.addReaction(message.id as String, reactionGlyph, peer.uid);
    }
  }

  String _formatTime(DateTime dt, String timeFormat) {
    final local = dt.toLocal();
    final minute = local.minute.toString().padLeft(2, '0');
    if (timeFormat == '24h') {
      return '${local.hour.toString().padLeft(2, '0')}:$minute';
    }
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final period = local.hour < 12 ? 'AM' : 'PM';
    return '$hour:$minute $period';
  }

  Widget _buildTick(
    BuildContext context,
    dynamic message, {
    bool useDinoTheme = false,
  }) {
    final status = messageStatus.toLowerCase();
    final muted = useDinoTheme ? _dinoChatMeta : const Color(0xFF625C83);
    if (status == 'failed') {
      final reason = context
          .read<SocketService>()
          .messageFailureReasonFor(message.id.toString());
      return Tooltip(
        message: reason == null || reason.isEmpty
            ? 'Message failed. Tap to retry.'
            : '$reason Tap to retry.',
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            final socket = context.read<SocketService>();
            unawaited(socket
                .retryPendingMessage(
                  message.id.toString(),
                  isGroup: isGroup,
                )
                .catchError((Object error) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Could not retry message: $error')),
              );
            }));
          },
          child: const Padding(
            padding: EdgeInsets.all(3),
            child: Icon(
              Icons.refresh_rounded,
              color: Color(0xFFD71935),
              size: 17,
            ),
          ),
        ),
      );
    }

    final socket = context.read<SocketService>();
    final label = switch (status) {
      'sending' => 'Sending',
      'delivered' => 'Delivered',
      'seen' => 'Seen',
      _ => 'Sent',
    };
    final seenAt = status == 'seen'
        ? socket.messageSeenAtFor(message.id.toString())
        : null;
    final timeFormat = context.read<SettingsService>().timeFormat;
    final displayLabel = seenAt == null
        ? label
        : 'Seen ${_formatTime(seenAt, timeFormat)}';

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        MessageStatusIndicator(
          status: status,
          color: muted,
          size: 15,
        ),
        const SizedBox(width: 4),
        Text(
          displayLabel,
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 10,
            fontStyle: FontStyle.italic,
            fontWeight: FontWeight.w500,
            color: muted,
          ),
        ),
      ],
    );
  }
}

// ── Contact Info Sheet ─────────────────────────────────────────────────────

// ── Action tile ────────────────────────────────────────────────────────────
class _ActionTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: iconColor, size: 20),
            ),
            const SizedBox(width: 16),
            Text(
              label,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: Color(0xFF1A1D2E),
              ),
            ),
            const Spacer(),
            Icon(Icons.chevron_right_rounded,
                color: Color(0xFFCBD5E1), size: 20),
          ],
        ),
      ),
    );
  }
}

class _GifPickerSheet extends StatefulWidget {
  final String initialType;
  final ValueChanged<Map<String, dynamic>> onSelect;
  const _GifPickerSheet({required this.initialType, required this.onSelect});

  @override
  State<_GifPickerSheet> createState() => _GifPickerSheetState();
}

class _GifPickerSheetState extends State<_GifPickerSheet> {
  final TextEditingController _search = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String _type = 'gifs';
  String _category = '';
  int _nextOffset = 0;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    if (append) {
      setState(() => _loadingMore = true);
    } else {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final result = await ApiService.getGiphy(
      query: _search.text.trim().isNotEmpty ? _search.text.trim() : _category,
      type: _type,
      offset: append ? _nextOffset : 0,
    );
    if (!mounted) return;
    final raw = result['items'];
    final incoming = raw is List
        ? raw
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    setState(() {
      if (append) {
        _items = [..._items, ...incoming];
      } else {
        _items = incoming;
      }
      _nextOffset = (result['nextOffset'] as num?)?.toInt() ?? _items.length;
      _error = result['error']?.toString();
      _loading = false;
      _loadingMore = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: MediaQuery.of(context).size.height * 0.84,
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .55)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .12),
            blurRadius: 24,
            offset: const Offset(0, -5),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: .32),
                  borderRadius: BorderRadius.circular(4))),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.gif_box_rounded,
                    size: 21, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('GIFs & Stickers',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  Text('Find the perfect reaction',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              )),
              IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded,
                      color: scheme.onSurfaceVariant)),
            ],
          ),
          TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) {
              _category = '';
              _load();
            },
            decoration: InputDecoration(
              hintText: 'Search on GIPHY',
              prefixIcon: Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                onPressed: () {
                  _search.clear();
                  _category = '';
                  _load();
                },
                icon: Icon(Icons.close_rounded, size: 18),
              ),
              filled: true,
              fillColor: scheme.surfaceContainerLow,
              contentPadding: const EdgeInsets.symmetric(vertical: 15),
              prefixIconColor: scheme.primary,
              hintStyle: TextStyle(color: scheme.onSurfaceVariant),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: .6)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: .6)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: scheme.primary, width: 1.4),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _gifTypeTab('GIFs', 'gifs')),
              const SizedBox(width: 8),
              Expanded(child: _gifTypeTab('Stickers', 'stickers')),
            ],
          ),
          if (_search.text.isEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final category in const [
                    'Trending',
                    'Reaction',
                    'Funny',
                    'Love',
                    'Thumbs up',
                    'Party'
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: ChoiceChip(
                        label: Text(category),
                        selected: _category.toLowerCase() ==
                            (category == 'Trending'
                                ? ''
                                : category.toLowerCase()),
                        onSelected: (_) {
                          _category = category == 'Trending'
                              ? ''
                              : category.toLowerCase();
                          _search.clear();
                          _load();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!, textAlign: TextAlign.center))
                    : _items.isEmpty
                        ? const Center(
                            child: Text('No results. Try another search.'))
                        : GridView.builder(
                            itemCount: _items.length,
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 8,
                              childAspectRatio: 1.05,
                            ),
                            itemBuilder: (context, index) {
                              final item = _items[index];
                              final preview = item['previewUrl']?.toString() ??
                                  item['url']?.toString() ??
                                  '';
                              return InkWell(
                                onTap: () => widget.onSelect(item),
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: scheme.outlineVariant
                                            .withValues(alpha: .45)),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Image.network(
                                    preview,
                                    fit: _type == 'stickers'
                                        ? BoxFit.contain
                                        : BoxFit.cover,
                                    loadingBuilder:
                                        (context, child, progress) =>
                                            progress == null
                                                ? child
                                                : Center(
                                                    child: SizedBox(
                                                      width: 20,
                                                      height: 20,
                                                      child:
                                                          CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        value: progress
                                                                    .expectedTotalBytes ==
                                                                null
                                                            ? null
                                                            : progress
                                                                    .cumulativeBytesLoaded /
                                                                progress
                                                                    .expectedTotalBytes!,
                                                      ),
                                                    ),
                                                  ),
                                    errorBuilder: (_, __, ___) => Center(
                                      child: Icon(Icons.broken_image_outlined,
                                          color: scheme.onSurfaceVariant),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
          ),
          if (!_loading && _error == null && _items.isNotEmpty)
            TextButton(
              onPressed: _loadingMore ? null : () => _load(append: true),
              child: Text(_loadingMore ? 'Loading…' : 'Load more'),
            ),
          Text('Powered by GIPHY',
              style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 10 * context.watch<SettingsService>().chatLabelSize,
                  color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _gifTypeTab(String label, String type) {
    final selected = _type == type;
    return OutlinedButton(
      onPressed: () {
        setState(() {
          _type = type;
          _category = '';
        });
        _load();
      },
      style: OutlinedButton.styleFrom(
        backgroundColor:
            selected ? Theme.of(context).colorScheme.primaryContainer : null,
        foregroundColor: selected
            ? Theme.of(context).colorScheme.onPrimaryContainer
            : Theme.of(context).colorScheme.onSurface,
      ),
      child: Text(label),
    );
  }
}

// ── Attachment Button with PDF-reference share sheet ───────────────────────
class _AttachmentButton extends StatelessWidget {
  final ValueChanged<String> onSelected;
  final Color? iconColor;

  const _AttachmentButton({required this.onSelected, this.iconColor});

  static const _mainItems = <_MenuItem>[
    _MenuItem(icon: Icons.camera_alt_outlined, label: 'Camera', action: 'camera'),
    _MenuItem(icon: Icons.attach_file_rounded, label: 'Files', action: 'document'),
    _MenuItem(icon: Icons.gif_box_outlined, label: 'GIFs & Stickers', action: 'gifs'),
  ];



  Future<void> _show(BuildContext context) async {
    HapticService.vibrate(
      NovynHapticType.light,
      category: HapticCategory.chat,
    );
    final action = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close attachments',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (dialogContext, _, __) => _AttachmentPopover(
        onSelected: (value) => Navigator.of(dialogContext).pop(value),
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curve = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final fade = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOut,
          reverseCurve: Curves.easeIn,
        );
        return FadeTransition(
          opacity: fade,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, .07),
              end: Offset.zero,
            ).animate(curve),
            child: ScaleTransition(
              scale: Tween<double>(begin: .93, end: 1).animate(curve),
              alignment: Alignment.bottomLeft,
              child: child,
            ),
          ),
        );
      },
    );
    if (action != null && action != 'more' && action != 'back') {
      onSelected(action);
    }
  }

  @override
  Widget build(BuildContext context) {
    final foreground = iconColor ?? Theme.of(context).colorScheme.primary;
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => _show(context),
        child: SizedBox(
          width: 52,
          height: 50,
          child: Icon(Icons.grid_view_rounded, size: 26, color: foreground),
        ),
      ),
    );
  }
}

class _AttachmentPopover extends StatefulWidget {
  const _AttachmentPopover({required this.onSelected});

  final ValueChanged<String> onSelected;

  @override
  State<_AttachmentPopover> createState() => _AttachmentPopoverState();
}

class _AttachmentPopoverState extends State<_AttachmentPopover> {
  bool _showMore = false;

  static const _comingSoon = <_MenuItem>[
    _MenuItem(icon: Icons.person_outline_rounded, label: 'Contact', action: 'contact', enabled: false),
    _MenuItem(icon: Icons.timer_outlined, label: 'Disappearing', action: 'disappearing', enabled: false),
    _MenuItem(icon: Icons.schedule_rounded, label: 'Schedule', action: 'schedule', enabled: false),
    _MenuItem(icon: Icons.sports_esports_outlined, label: 'Game invite', action: 'games', enabled: false),
  ];

  static const _moreComingSoon = <_MenuItem>[
    _MenuItem(icon: Icons.quiz_outlined, label: 'Quiz', action: 'quiz', enabled: false),
    _MenuItem(icon: Icons.gesture_rounded, label: 'Doodle', action: 'doodle', enabled: false),
    _MenuItem(icon: Icons.music_note_rounded, label: 'Music', action: 'music', enabled: false),
    _MenuItem(icon: Icons.notifications_none_rounded, label: 'Reminder', action: 'reminder', enabled: false),
    _MenuItem(icon: Icons.location_on_outlined, label: 'Location', action: 'location', enabled: false),
  ];

  Widget _activeTile(BuildContext context, _MenuItem item, Color accent,
      Color foreground, {required double iconSize, required double tileHeight}) {
    return InkWell(
      borderRadius: BorderRadius.circular(17),
      onTap: () {
        HapticService.vibrate(
          NovynHapticType.selection,
          category: HapticCategory.chat,
        );
        widget.onSelected(item.action);
      },
      child: Container(
        constraints: BoxConstraints(minHeight: tileHeight),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .085),
          borderRadius: BorderRadius.circular(17),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: iconSize,
              height: iconSize,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .13),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(item.icon, size: 22, color: accent),
            ),
            const SizedBox(height: 6),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _soonTile(BuildContext context, _MenuItem item, Color accent,
      Color foreground, Color muted) {
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest
            .withValues(alpha: .48),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: [
          Icon(item.icon, size: 17, color: muted),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: foreground,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(
              'Soon',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 9,
                height: 1,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final accent = colors.primary;
    final foreground = colors.onSurface;
    final muted = colors.onSurfaceVariant;
    final width = math.min(media.size.width - 20, 318.0).toDouble();
    final bottomInset = media.viewInsets.bottom + media.padding.bottom;
    final activeItems = _showMore
        ? const <_MenuItem>[
            _MenuItem(icon: Icons.poll_outlined, label: 'Poll', action: 'poll'),
            _MenuItem(icon: Icons.help_outline_rounded, label: 'Riddle', action: 'riddle'),
          ]
        : _AttachmentButton._mainItems;
    final soonItems = _showMore ? _moreComingSoon : _comingSoon;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            left: 10,
            bottom: bottomInset + 78,
            width: width,
            child: Material(
              color: colors.surface,
              elevation: 16,
              shadowColor: Colors.black.withValues(alpha: .16),
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 34,
                        height: 4,
                        decoration: BoxDecoration(
                          color: muted.withValues(alpha: .28),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        if (_showMore)
                          InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => setState(() => _showMore = false),
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: Icon(Icons.arrow_back_rounded,
                                  size: 19, color: accent),
                            ),
                          ),
                        Text(
                          _showMore ? 'More tools' : 'Share',
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: foreground,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 9),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: activeItems.length,
                      gridDelegate:
                          SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: _showMore ? 2 : 3,
                        crossAxisSpacing: 7,
                        mainAxisSpacing: 7,
                        mainAxisExtent: _showMore ? 76 : 82,
                      ),
                      itemBuilder: (context, index) => _activeTile(
                        context,
                        activeItems[index],
                        accent,
                        foreground,
                        iconSize: 42,
                        tileHeight: _showMore ? 76 : 82,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'COMING SOON',
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 9.5,
                        letterSpacing: .8,
                        fontWeight: FontWeight.w800,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 7),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: soonItems.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: 7,
                        mainAxisSpacing: 7,
                        mainAxisExtent: 48,
                      ),
                      itemBuilder: (context, index) => _soonTile(
                        context,
                        soonItems[index],
                        accent,
                        foreground,
                        muted,
                      ),
                    ),
                    if (!_showMore) ...[
                      const SizedBox(height: 9),
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          HapticService.vibrate(
                            NovynHapticType.selection,
                            category: HapticCategory.chat,
                          );
                          setState(() => _showMore = true);
                        },
                        child: Container(
                          height: 43,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: .075),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.grid_view_rounded,
                                  size: 18, color: accent),
                              const SizedBox(width: 9),
                              Text(
                                'More tools',
                                style: TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: foreground,
                                ),
                              ),
                              const Spacer(),
                              Icon(Icons.chevron_right_rounded,
                                  size: 19, color: muted),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuItem {
  final IconData icon;
  final String label;
  final String action;
  final bool enabled;

  const _MenuItem({
    required this.icon,
    required this.label,
    required this.action,
    this.enabled = true,
  });
}

// ── Spark Icon Painter ─────────────────────────────────────────────────────
// Draws a 4-pointed star (spark) that morphs into an X when progress = 1
class _SparkIconPainter extends CustomPainter {
  final double progress; // 0 = spark, 1 = X
  final Color color;

  _SparkIconPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..strokeCap = StrokeCap.round;

    canvas.save();
    canvas.translate(cx, cy);

    // Rotate from 0° (spark) to 45° (X shape)
    canvas.rotate(progress * (3.14159 / 4));

    // Draw 4-pointed star
    // Each arm: thin at base, pointed at tip
    final armLength = size.width * 0.32;
    final armWidth = size.width * 0.065 + (progress * size.width * 0.04);

    for (int i = 0; i < 4; i++) {
      canvas.save();
      canvas.rotate(i * 3.14159 / 2);

      final path = Path()
        ..moveTo(-armWidth, 0)
        ..lineTo(0, -armLength)
        ..lineTo(armWidth, 0)
        ..lineTo(0, armWidth * 0.4)
        ..close();

      canvas.drawPath(path, paint);
      canvas.restore();
    }

    // Center dot
    canvas.drawCircle(
      Offset.zero,
      size.width * 0.07,
      paint,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SparkIconPainter old) =>
      old.progress != progress || old.color != color;
}

// ── Reactions Row ──────────────────────────────────────────────────────────
class _ReactionsRow extends StatelessWidget {
  final Map<String, String> reactions;
  final String myUid;
  final ValueChanged<String> onTap;

  const _ReactionsRow({
    required this.reactions,
    required this.myUid,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Group by emoji → count
    final counts = <String, int>{};
    for (final emoji in reactions.values) {
      counts[emoji] = (counts[emoji] ?? 0) + 1;
    }

    return Wrap(
      spacing: 4,
      children: counts.entries.map((e) {
        final isMine = reactions[myUid] == e.key;
        return GestureDetector(
          onTap: () => onTap(e.key),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: isMine
                  ? Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.15)
                  : Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isMine
                    ? Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.4)
                    : Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.1),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 4,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(e.key, style: TextStyle(fontSize: 14)),
                if (e.value > 1) ...[
                  const SizedBox(width: 3),
                  Text(
                    '${e.value}',
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: isMine
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}

// ── Swipe to reply ─────────────────────────────────────────────────────────
class _SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onSwipe;
  const _SwipeToReply({required this.child, required this.onSwipe});

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  double _drag = 0;
  bool _triggered = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragUpdate: (d) {
        if (d.delta.dx > 0) {
          setState(() => _drag = (_drag + d.delta.dx).clamp(0, 60));
          if (_drag >= 50 && !_triggered) {
            _triggered = true;
            HapticService.vibrate(NovynHapticType.light,
                category: HapticCategory.chat);
            widget.onSwipe();
          }
        }
      },
      onHorizontalDragEnd: (_) {
        setState(() {
          _drag = 0;
          _triggered = false;
        });
      },
      child: Stack(
        children: [
          // Reply icon that appears as you swipe
          Positioned(
            left: 8,
            top: 0,
            bottom: 0,
            child: Opacity(
              opacity: (_drag / 50).clamp(0, 1),
              child: Icon(
                Icons.reply_rounded,
                color: Theme.of(context).colorScheme.primary,
                size: 20,
              ),
            ),
          ),
          Transform.translate(
            offset: Offset(_drag, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

// ── Action Item (for message options sheet) ────────────────────────────────
class _ActionItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ActionItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDanger = color == const Color(0xFFE53935) ||
        color == const Color(0xFFEF4444);
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 58,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Row(
            children: [
              Icon(icon, color: color, size: 23),
              const SizedBox(width: 19),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: isDanger ? color : scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Message Search ─────────────────────────────────────────────────────────
class _MessageSearchDelegate extends SearchDelegate<String> {
  final UserModel peer;

  _MessageSearchDelegate({required this.peer});

  @override
  String get searchFieldLabel => 'Search messages...';

  @override
  ThemeData appBarTheme(BuildContext context) {
    return Theme.of(context).copyWith(
      scaffoldBackgroundColor: Theme.of(context).colorScheme.surface,
      canvasColor: Theme.of(context).colorScheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: Theme.of(context).colorScheme.surface,
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme:
            IconThemeData(color: Theme.of(context).colorScheme.onSurface),
      ),
      textTheme: Theme.of(context).textTheme,
      inputDecorationTheme: InputDecorationTheme(
        border: InputBorder.none,
        hintStyle:
            TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }

  @override
  List<Widget> buildActions(BuildContext context) {
    return [
      if (query.isNotEmpty)
        IconButton(
          icon: Icon(Icons.clear_rounded),
          onPressed: () => query = '',
        ),
    ];
  }

  @override
  Widget buildLeading(BuildContext context) {
    return IconButton(
      icon: Icon(Icons.arrow_back_rounded),
      onPressed: () => close(context, ''),
    );
  }

  @override
  Widget buildResults(BuildContext context) => _buildSearchResults(context);

  @override
  Widget buildSuggestions(BuildContext context) => _buildSearchResults(context);

  Widget _buildSearchResults(BuildContext context) {
    if (query.trim().isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_rounded,
                size: 48,
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.2)),
            const SizedBox(height: 12),
            Text(
              'Type to search messages',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      );
    }

    // Search through socket service messages
    final socket = context.read<SocketService>();
    final results = socket.messages
        .where((m) => m.text.toLowerCase().contains(query.toLowerCase()))
        .toList()
        .reversed
        .toList();

    if (results.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_off_rounded,
                size: 48,
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.2)),
            const SizedBox(height: 12),
            Text(
              'No messages found for "$query"',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: results.length,
      itemBuilder: (context, i) {
        final msg = results[i];
        final isMe = msg.isFromMe;
        final time = _formatSearchTime(msg.createdAt);

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              UserAvatar(
                name: isMe ? 'You' : peer.name,
                photoUrl: isMe ? '' : peer.photoUrl,
                radius: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          isMe ? 'You' : peer.name,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          time,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 11,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    _HighlightedText(
                      text: msg.text,
                      highlight: query,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatSearchTime(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inDays == 0) {
      final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
      final m = dt.minute.toString().padLeft(2, '0');
      return '$h:${m} ${dt.hour < 12 ? 'AM' : 'PM'}';
    }
    return '${dt.day}/${dt.month}';
  }
}

// ── Highlighted text widget ────────────────────────────────────────────────
class _HighlightedText extends StatelessWidget {
  final String text;
  final String highlight;

  const _HighlightedText({required this.text, required this.highlight});

  @override
  Widget build(BuildContext context) {
    if (highlight.isEmpty) {
      return Text(text,
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 13,
            color:
                Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
          ));
    }

    final spans = <TextSpan>[];
    final lower = text.toLowerCase();
    final lowerHighlight = highlight.toLowerCase();
    int start = 0;

    while (true) {
      final idx = lower.indexOf(lowerHighlight, start);
      if (idx == -1) {
        spans.add(TextSpan(text: text.substring(start)));
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: text.substring(start, idx)));
      }
      spans.add(TextSpan(
        text: text.substring(idx, idx + highlight.length),
        style: TextStyle(
          backgroundColor: Theme.of(context).colorScheme.primary,
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ));
      start = idx + highlight.length;
    }

    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontFamily: 'PlusJakartaSans',
          fontSize: 13,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
        ),
        children: spans,
      ),
    );
  }
}

// ── Header square button (web-style) ─────────────────────────────────────────
/// Header icon button: 44px tap target, same look as before.
class _ChatHeaderButton extends StatelessWidget {
  const _ChatHeaderButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.color,
    this.iconSize = 21,
    this.size = 44,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color? color;
  final double iconSize;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(child: Icon(icon, size: iconSize, color: color ?? scheme.primary)),
        ),
      ),
    );
  }
}

/// Animated popover anchored under the ⋮ button.
/// Pops a String value: info | search | shared | mute | mute-on | mute-off |
/// wallpaper | export | clear | block
class _ChatMenuPopover extends StatelessWidget {
  const _ChatMenuPopover({
    required this.anchor,
    required this.isGroup,
    required this.peerName,
    required this.photoUrl,
    required this.muted,
    required this.blocked,
  });

  final Rect anchor;
  final bool isGroup;
  final String peerName;
  final String photoUrl;
  final bool muted;
  final bool blocked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final width = math.min(media.size.width - 24, 286.0).toDouble();
    final top = anchor.bottom + 6;
    final maxHeight = math.max(
      150.0,
      media.size.height - top - media.padding.bottom - 12,
    ).toDouble();

    void select(String value) => Navigator.of(context).pop(value);

    Widget shortcut({
      required IconData icon,
      required String label,
      required String value,
      required Color tint,
    }) {
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () => select(value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 18, color: tint),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget dangerAction(String label, IconData icon, String value) {
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => select(value),
          child: Container(
            height: 38,
            decoration: BoxDecoration(
              color: scheme.error.withValues(alpha: .055),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: scheme.error.withValues(alpha: .18),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 15, color: scheme.error),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: 0,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).pop(),
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          top: top,
          right: 10,
          width: width,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Material(
              color: scheme.surface,
              elevation: 14,
              shadowColor: Colors.black.withValues(alpha: .24),
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 9),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => select('info'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 3, vertical: 3),
                        child: Row(
                          children: [
                            UserAvatar(
                              name: peerName,
                              photoUrl: photoUrl,
                              radius: 20,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    peerName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: 'PlusJakartaSans',
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isGroup ? 'Group info' : 'View profile',
                                    style: TextStyle(
                                      fontFamily: 'PlusJakartaSans',
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded,
                                size: 19, color: scheme.onSurfaceVariant),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        shortcut(
                          icon: Icons.search_rounded,
                          label: 'Search',
                          value: 'search',
                          tint: const Color(0xFF3984D6),
                        ),
                        shortcut(
                          icon: Icons.photo_library_outlined,
                          label: 'Media',
                          value: 'shared',
                          tint: const Color(0xFF26976D),
                        ),
                        shortcut(
                          icon: Icons.palette_outlined,
                          label: 'Themes',
                          value: 'wallpaper',
                          tint: const Color(0xFF8065D9),
                        ),
                        shortcut(
                          icon: Icons.ios_share_rounded,
                          label: 'Export',
                          value: 'export',
                          tint: const Color(0xFFC18A34),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    if (!isGroup)
                      InkWell(
                        borderRadius: BorderRadius.circular(13),
                        onTap: () => select('mute'),
                        child: Container(
                          height: 43,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest
                                .withValues(alpha: .48),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                muted
                                    ? Icons.notifications_active_outlined
                                    : Icons.notifications_off_outlined,
                                size: 18,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Mute notifications',
                                      style: TextStyle(
                                        fontFamily: 'PlusJakartaSans',
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                    Text(
                                      muted ? 'Muted' : 'Notifications on',
                                      style: TextStyle(
                                        fontFamily: 'PlusJakartaSans',
                                        fontSize: 9.5,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch.adaptive(
                                value: muted,
                                activeTrackColor: scheme.primary,
                                onChanged: (value) =>
                                    select(value ? 'mute-on' : 'mute-off'),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (!isGroup) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          dangerAction(
                            'Clear chat',
                            Icons.delete_outline_rounded,
                            'clear',
                          ),
                          const SizedBox(width: 7),
                          dangerAction(
                            blocked ? 'Unblock' : 'Block',
                            blocked ? Icons.lock_open_rounded : Icons.block_rounded,
                            'block',
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ChatEmptyRingsPainter extends CustomPainter {
  const _ChatEmptyRingsPainter({required this.ring});
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) * .43;
    final paint = Paint()
      ..color = ring
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8;
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _ChatEmptyRingsPainter oldDelegate) =>
      oldDelegate.ring != ring;
}
