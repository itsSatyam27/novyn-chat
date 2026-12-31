import 'dart:async';
import 'dart:convert';
import '../../widgets/novyn_alert.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/user_model.dart';
import '../../services/auth_service.dart';
import '../../services/friend_service.dart';
import '../../services/settings_service.dart';
import '../../services/socket_service.dart';
import '../../services/hybrid_db_service.dart';
import '../../services/notification_service.dart';
import '../../services/notification_inbox_service.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/novyn_empty_state.dart';
import '../../widgets/novyn_page_route.dart';
import '../../theme/novyn_theme.dart';
import '../../widgets/novyn_ui.dart';
import '../../models/chat_preview.dart';
import 'chat_detail_screen.dart';
import 'message_requests_screen.dart';
import '../people/create_group_screen.dart';
import '../people/people_screen.dart';
import '../people/discover_screen.dart';
import '../people/received_friend_requests_screen.dart';
import '../security/app_lock_screen.dart';
import 'starred_messages_screen.dart';
import '../../widgets/chat_overflow_menu.dart';
import '../../widgets/novyn_header_actions.dart';
import '../../widgets/novyn_main_tab_header.dart';
import '../../widgets/message_status_indicator.dart';
import 'package:share_plus/share_plus.dart';
import 'package:novyn/services/haptic_service.dart';
import '../../utils/presence_utils.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({
    super.key,
    this.onOpenSettings,
    this.initialChatFilter = 'all',
    this.useSharedHeader = false,
  });

  final VoidCallback? onOpenSettings;
  final String initialChatFilter;
  final bool useSharedHeader;

  // Public statics for real-time updates from SocketService
  static int totalUnread = 0;
  static List<ChatPreview>? cachedChats;
  static String? cachedChatsOwner;

  static void resetAccountCache() {
    totalUnread = 0;
    cachedChats = null;
    cachedChatsOwner = null;
  }

  @override
  State<ChatsScreen> createState() => ChatsScreenState();
}

class ChatsScreenState extends State<ChatsScreen> with WidgetsBindingObserver {
  static const _newChatFabIdleDelay = Duration(seconds: 5);
  Timer? _newChatFabTimer;
  bool _showNewChatFab = true;
  bool _newChatActionsExpanded = false;
  bool? _homeTabIsActive;
  List<ChatPreview> _chats = [];
  List<ChatPreview> _filtered = [];
  bool _loading = true;
  bool _isSearchVisible = false;
  Set<String> _pinnedChatUsernames = <String>{};
  Set<String> _hiddenChatUsernames = <String>{};
  Set<String> _archivedChatUsernames = <String>{};
  Set<String> _lockedChatUsernames = <String>{};
  final Set<String> _mutedChatIds = <String>{};
  bool _showingArchivedChats = false;
  bool _showingLockedChats = false;
  bool _selectionMode = false;
  final Set<String> _selectedChatIds = <String>{};
  String? _hiddenChatsOwner;
  bool _pinPreferencesLoaded = false;
  String? _pinPreferencesOwner;
  String _search = '';
  String _chatFilter = 'all';
  final FocusNode _searchFocusNode = FocusNode();
  final TextEditingController _searchController = TextEditingController();
  final GlobalKey _headerMoreButtonKey = GlobalKey();
  final Object _searchTapRegionGroup = Object();
  AuthService? _authService;
  String? _observedUsername;
  int _loadGeneration = 0;
  List<ChatPreview> _lastSocketConversations = const [];
  String? _lastSocketSnapshotOwner;
  bool _topChatsPreloadStarted = false;
  bool _hiddenChatSyncInFlight = false;
  Future<void>? _hiddenPreferencesLoadFuture;
  String? _hiddenPreferencesLoadOwner;
  bool _hasPendingHiddenChatChanges = false;

  // Static cache moved to ChatsScreen widget class

  @override
  void initState() {
    super.initState();
    _chatFilter = widget.initialChatFilter == 'groups'
        ? 'groups'
        : 'all';
    WidgetsBinding.instance.addObserver(this);
    // Observe auth transitions so a screen created before session restoration
    // can hydrate the account's local chats immediately after login.
    _authService = context.read<AuthService>();
    _observedUsername =
        _authService!.user?.username.trim().toLowerCase();
    _authService!.addListener(_handleAuthChanged);
    final initialUsername = _observedUsername;
    if (initialUsername != null && initialUsername.isNotEmpty) {
      unawaited(NotificationInboxService.instance.activate(initialUsername));
    }
    if (initialUsername != null && initialUsername.isNotEmpty) {
      _loadPinnedChatPreferences(initialUsername);
      _loadArchiveAndLockPreferences(initialUsername);
    }

    // Never hydrate from a previous signed-in account's in-memory previews.
    final owner = _observedUsername;
    if (owner == null || ChatsScreen.cachedChatsOwner != owner) {
      ChatsScreen.resetAccountCache();
    }
    // Load the local deletion tombstones before exposing cached rows. This is
    // a local preferences read only; the server snapshot still refreshes later.
    if (ChatsScreen.cachedChats != null && owner != null &&
        ChatsScreen.cachedChatsOwner == owner) {
      _restoreCachedChatsAfterHiddenPreferences(owner);
    } else {
      _loadChats(restorePersistedSnapshot: true);
    }

    // Listen for authenticated server snapshots and real-time changes.
    // The initial cache load above already runs once; avoid a second competing
    // load during the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final socket = context.read<SocketService>();
      socket.addListener(_handleSocketUpdate);
      // The socket may have authenticated before this screen attached.
      _handleSocketUpdate();
    });
  }

  Future<void> _restoreCachedChatsAfterHiddenPreferences(String username) async {
    await _loadHiddenChatPreferences(username);
    if (!mounted ||
        context.read<AuthService>().user?.username.trim().toLowerCase() != username) {
      return;
    }

    // A completed socket snapshot is newer than the in-memory preview cache.
    // Prefer it before painting cached rows so old avatars/presence/receipts
    // cannot flash for a frame when returning to the Chats tab.
    final socket = context.read<SocketService>();
    if (_hasCurrentServerSnapshot(socket, username)) {
      _loadGeneration++;
      _applyServerConversations(username, socket.conversations);
      return;
    }

    final cached = ChatsScreen.cachedChats;
    if (cached != null && ChatsScreen.cachedChatsOwner == username) {
      final previews = _withPinnedPreferences(List<ChatPreview>.from(cached));
      setState(() {
        _chats = previews;
        _loading = false;
      });
      _applyFilters();
    }
    await _loadChats(silent: true);
  }

  void _handleAuthChanged() {
    if (!mounted) return;
    final username =
        context.read<AuthService>().user?.username.trim().toLowerCase();
    if (username == _observedUsername) return;
    _observedUsername = username;
    if (username != null && username.isNotEmpty) {
      unawaited(NotificationInboxService.instance.activate(username));
    }
    _loadGeneration++;
    _lastSocketConversations = const [];
    _lastSocketSnapshotOwner = null;
    _topChatsPreloadStarted = false;

    if (username == null || username.isEmpty) {
      ChatsScreen.resetAccountCache();
      setState(() {
        _pinnedChatUsernames = <String>{};
        _hiddenChatUsernames = <String>{};
        _archivedChatUsernames = <String>{};
        _lockedChatUsernames = <String>{};
        _showingArchivedChats = false;
        _showingLockedChats = false;
        _selectionMode = false;
        _selectedChatIds.clear();
        _hiddenChatsOwner = null;
        _pinPreferencesLoaded = false;
        _pinPreferencesOwner = null;
        _chats = [];
        _filtered = [];
        _loading = false;
      });
      return;
    }

    setState(() {
      _pinnedChatUsernames = <String>{};
      _hiddenChatUsernames = <String>{};
      _archivedChatUsernames = <String>{};
      _lockedChatUsernames = <String>{};
      _showingArchivedChats = false;
      _showingLockedChats = false;
      _selectionMode = false;
      _selectedChatIds.clear();
      _hiddenChatsOwner = null;
      _pinPreferencesLoaded = false;
      _pinPreferencesOwner = null;
      _chats = [];
      _filtered = [];
      _loading = true;
    });
    _loadPinnedChatPreferences(username);
    _loadArchiveAndLockPreferences(username);
    // Restore this account's persisted snapshot immediately; the authenticated
    // friend_list event will replace it with fresh server state.
    _loadChats(restorePersistedSnapshot: true);
  }

  String _pinnedPreferenceKey(String username) =>
      'novyn_pinned_${username.trim().toLowerCase()}';

  Future<void> _loadPinnedChatPreferences(String username) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_pinnedPreferenceKey(username)) ?? [];
      if (!mounted ||
          context.read<AuthService>().user?.username.trim().toLowerCase() !=
              username.trim().toLowerCase()) {
        return;
      }

      setState(() {
        _pinnedChatUsernames = stored
            .map((value) => value.trim().toLowerCase())
            .where((value) => value.isNotEmpty)
            .take(5)
            .toSet();
        _pinPreferencesLoaded = true;
        _pinPreferencesOwner = username.trim().toLowerCase();
        _chats = _withPinnedPreferences(_chats);
      });
      ChatsScreen.cachedChats = List<ChatPreview>.from(_chats);
      ChatsScreen.cachedChatsOwner = username.trim().toLowerCase();
      _applyFilters();
    } catch (error) {
      debugPrint('Could not load pinned chats: $error');
    }
  }

  String _archivedChatsPreferenceKey(String username) =>
      'novyn_archived_${username.trim().toLowerCase()}';

  String _lockedChatsPreferenceKey(String username) =>
      'novyn_locked_chats_${username.trim().toLowerCase()}';

  Future<void> _loadArchiveAndLockPreferences(String username) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final archived = (prefs.getStringList(_archivedChatsPreferenceKey(username)) ?? [])
          .map((value) => value.trim().toLowerCase()).where((value) => value.isNotEmpty).toSet();
      final locked = (prefs.getStringList(_lockedChatsPreferenceKey(username)) ?? [])
          .map((value) => value.trim().toLowerCase()).where((value) => value.isNotEmpty).toSet();
      // Resolve legacy overlap deterministically: Archive wins.
      locked.removeAll(archived);
      await prefs.setStringList(_archivedChatsPreferenceKey(username), archived.toList());
      await prefs.setStringList(_lockedChatsPreferenceKey(username), locked.toList());
      if (!mounted || context.read<AuthService>().user?.username.trim().toLowerCase() != username.trim().toLowerCase()) return;
      setState(() {
        _archivedChatUsernames = archived;
        _lockedChatUsernames = locked;
        _chats = _withPinnedPreferences(_chats.map((chat) {
          final peer = chat.peer.username.trim().toLowerCase();
          return locked.contains(peer) && chat.isArchived ? chat.copyWith(isArchived: false) : chat;
        }).toList());
      });
      for (final peer in archived) {
        NotificationService.setChatArchivedForNotifications(peer, true);
      }
      for (final peer in locked) {
        NotificationService.setChatArchivedForNotifications(peer, false);
      }
      ChatsScreen.cachedChats = List<ChatPreview>.from(_chats);
      ChatsScreen.cachedChatsOwner = username.trim().toLowerCase();
      _applyFilters();
    } catch (error) {
      debugPrint('Could not load archived/locked chats: $error');
    }
  }

  Future<void> _toggleArchiveChat(ChatPreview chat) async {
    final account = context.read<AuthService>().user?.username.trim().toLowerCase();
    final peer = chat.peer.username.trim().toLowerCase();
    if (account == null || account.isEmpty || peer.isEmpty) return;
    final nextArchived = Set<String>.from(_archivedChatUsernames);
    final archived = !(nextArchived.contains(peer) || chat.isArchived);
    final nextLocked = Set<String>.from(_lockedChatUsernames);
    if (archived) { nextArchived.add(peer); nextLocked.remove(peer); } else { nextArchived.remove(peer); }
    try {
      final prefs = await SharedPreferences.getInstance();
      final a = await prefs.setStringList(_archivedChatsPreferenceKey(account), nextArchived.toList());
      final l = await prefs.setStringList(_lockedChatsPreferenceKey(account), nextLocked.toList());
      if (!a || !l) throw StateError('Could not save chat privacy preferences.');
      if (!mounted || context.read<AuthService>().user?.username.trim().toLowerCase() != account) return;
      final updated = _chats.map((item) => item.peer.username.trim().toLowerCase() == peer
          ? item.copyWith(isArchived: archived) : item).toList();
      setState(() { _archivedChatUsernames = nextArchived; _lockedChatUsernames = nextLocked; _chats = _withPinnedPreferences(updated); });
      NotificationService.setChatArchivedForNotifications(peer, archived);
      ChatsScreen.cachedChats = List<ChatPreview>.from(_chats);
      ChatsScreen.cachedChatsOwner = account;
      await HybridDbService.saveChat(chat.copyWith(isArchived: archived));
      _applyFilters();
      _showNovynAlert(archived ? 'Chat archived' : 'Chat unarchived');
    } catch (error) { _showNovynAlert('Could not update archive: $error'); }
  }

  Future<void> _toggleLockedChat(ChatPreview chat) async {
    final settings = context.read<SettingsService>();
    if (!settings.appLockEnabled || settings.appLockPin == null ||
        settings.appLockPin!.isEmpty || !settings.secureStorageAvailable) {
      _showNovynAlert('Enable App Lock, set a secure PIN and make sure secure storage is available before locking chats.');
      return;
    }
    final account = context.read<AuthService>().user?.username.trim().toLowerCase();
    final peer = chat.peer.username.trim().toLowerCase();
    if (account == null || account.isEmpty || peer.isEmpty) return;
    final nextLocked = Set<String>.from(_lockedChatUsernames);
    final locked = !nextLocked.contains(peer);
    if (!locked && !_showingLockedChats) { if (!await _requireChatUnlock() || !mounted) return; }
    final nextArchived = Set<String>.from(_archivedChatUsernames);
    if (locked) { nextLocked.add(peer); nextArchived.remove(peer); } else { nextLocked.remove(peer); }
    try {
      final prefs = await SharedPreferences.getInstance();
      final l = await prefs.setStringList(_lockedChatsPreferenceKey(account), nextLocked.toList());
      final a = await prefs.setStringList(_archivedChatsPreferenceKey(account), nextArchived.toList());
      if (!l || !a) throw StateError('Could not save chat privacy preferences.');
      if (!mounted || context.read<AuthService>().user?.username.trim().toLowerCase() != account) return;
      final updated = _chats.map((item) => item.peer.username.trim().toLowerCase() == peer
          ? item.copyWith(isArchived: false) : item).toList();
      setState(() { _lockedChatUsernames = nextLocked; _archivedChatUsernames = nextArchived; _chats = _withPinnedPreferences(updated); });
      NotificationService.setChatArchivedForNotifications(peer, false);
      ChatsScreen.cachedChats = List<ChatPreview>.from(_chats);
      ChatsScreen.cachedChatsOwner = account;
      await HybridDbService.saveChat(chat.copyWith(isArchived: false));
      _applyFilters();
      _showNovynAlert(locked ? 'Chat locked' : 'Chat unlocked');
    } catch (error) { _showNovynAlert('Could not update chat lock: $error'); }
  }

  String _hiddenChatsPreferenceKey(String username) =>
      'novyn_hidden_chats_${username.trim().toLowerCase()}';

  String _hiddenChatChangesPreferenceKey(String username) =>
      'novyn_hidden_chat_changes_${username.trim().toLowerCase()}';

  String _hiddenChatMigrationPreferenceKey(String username) =>
      'novyn_hidden_chat_migrated_${username.trim().toLowerCase()}';

  Future<void> _queueHiddenChatChange(
    String username,
    String peerUsername,
    bool hidden,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _hiddenChatChangesPreferenceKey(username);
    final pending = prefs.getStringList(key) ?? <String>[];
    final normalizedPeer = peerUsername.trim().toLowerCase();
    pending.removeWhere((raw) {
      try {
        final item = jsonDecode(raw);
        return item is Map &&
            item['username']?.toString().toLowerCase() == normalizedPeer;
      } catch (_) {
        return false;
      }
    });
    pending.add(jsonEncode({'username': normalizedPeer, 'hidden': hidden}));
    await prefs.setStringList(key, pending);
    _hasPendingHiddenChatChanges = true;
  }

  Future<void> _syncHiddenChatChangesWithServer(String username) async {
    if (_hiddenChatSyncInFlight) return;
    final socket = context.read<SocketService>();
    if (!socket.isAuthenticated || !socket.hasLoadedConversations ||
        socket.myUsername?.toLowerCase() != username.toLowerCase()) {
      return;
    }

    _hiddenChatSyncInFlight = true;
    try {
      if (_hiddenChatsOwner != username) {
        await _loadHiddenChatPreferences(username);
      }
      final prefs = await SharedPreferences.getInstance();
      final changesKey = _hiddenChatChangesPreferenceKey(username);
      final pending = prefs.getStringList(changesKey) ?? <String>[];
      _hasPendingHiddenChatChanges = pending.isNotEmpty;
      final remaining = <String>[];
      for (final raw in pending) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map) continue;
          final peer = decoded['username']?.toString().trim().toLowerCase() ?? '';
          final hidden = decoded['hidden'] == true;
          if (peer.isEmpty || !(await socket.setChatHidden(peer, hidden))) {
            remaining.add(raw);
          }
        } catch (_) {
          remaining.add(raw);
        }
      }
      await prefs.setStringList(changesKey, remaining);
      _hasPendingHiddenChatChanges = remaining.isNotEmpty;
      if (remaining.isNotEmpty) return;

      // Once queued offline changes have reached the server, its account-level
      // set is authoritative and can hydrate this device (and future devices).
      final remote = socket.hiddenChatUsernames;
      await prefs.setStringList(_hiddenChatsPreferenceKey(username), remote.toList());
      if (!mounted ||
          context.read<AuthService>().user?.username.trim().toLowerCase() != username) {
        return;
      }
      setState(() {
        _hiddenChatUsernames = remote;
        _hiddenChatsOwner = username;
      });
      _applyFilters();
    } catch (error) {
      debugPrint('Could not sync hidden chats: $error');
    } finally {
      _hiddenChatSyncInFlight = false;
    }
  }

  Future<void> _loadHiddenChatPreferences(String username) {
    final normalizedUsername = username.trim().toLowerCase();
    if (_hiddenChatsOwner == normalizedUsername) return Future<void>.value();
    final pending = _hiddenPreferencesLoadFuture;
    if (pending != null && _hiddenPreferencesLoadOwner == normalizedUsername) {
      return pending;
    }

    _hiddenPreferencesLoadOwner = normalizedUsername;
    late final Future<void> tracked;
    tracked = _loadHiddenChatPreferencesInternal(normalizedUsername).whenComplete(() {
      if (identical(_hiddenPreferencesLoadFuture, tracked)) {
        _hiddenPreferencesLoadFuture = null;
        _hiddenPreferencesLoadOwner = null;
      }
    });
    _hiddenPreferencesLoadFuture = tracked;
    return tracked;
  }

  Future<void> _loadHiddenChatPreferencesInternal(String username) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_hiddenChatsPreferenceKey(username)) ?? [];
      if (!mounted ||
          context.read<AuthService>().user?.username.trim().toLowerCase() !=
              username.trim().toLowerCase()) {
        return;
      }
      final normalized = stored
          .map((value) => value.trim().toLowerCase())
          .where((value) => value.isNotEmpty)
          .toSet();
      // Migrate existing device-only deletions once so older installs retain
      // their hidden chats after the account-level cloud state is introduced.
      final migrationKey = _hiddenChatMigrationPreferenceKey(username);
      if (!(prefs.getBool(migrationKey) ?? false)) {
        for (final peer in normalized) {
          await _queueHiddenChatChange(username, peer, true);
        }
        await prefs.setBool(migrationKey, true);
      }
      _hasPendingHiddenChatChanges =
          (prefs.getStringList(_hiddenChatChangesPreferenceKey(username)) ?? [])
              .isNotEmpty;
      if (!mounted ||
          context.read<AuthService>().user?.username.trim().toLowerCase() !=
              username.trim().toLowerCase()) {
        return;
      }
      setState(() {
        _hiddenChatUsernames = normalized;
        _hiddenChatsOwner = username.trim().toLowerCase();
      });
      _applyFilters();
    } catch (error) {
      debugPrint('Could not load hidden chats: $error');
    }
  }

  Future<void> _hideChatLocally(ChatPreview chat) async {
    final username =
        context.read<AuthService>().user?.username.trim().toLowerCase();
    final peerUsername = chat.peer.username.trim().toLowerCase();
    if (username == null || username.isEmpty || peerUsername.isEmpty) {
      _showNovynAlert('Could not delete this chat.');
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final next = Set<String>.from(
        prefs.getStringList(_hiddenChatsPreferenceKey(username)) ??
            _hiddenChatUsernames,
      )..add(peerUsername);
      final saved = await prefs.setStringList(
        _hiddenChatsPreferenceKey(username),
        next.toList(),
      );
      if (!saved) throw StateError('Could not save the deleted chat.');

      // Remove only this device's cached conversation. The server-side
      // friendship and the other person's chat history remain untouched.
      await _queueHiddenChatChange(username, peerUsername, true);
      await HybridDbService.deleteChat(chat.peer.username);
      if (!mounted ||
          context.read<AuthService>().user?.username.trim().toLowerCase() !=
              username) {
        return;
      }

      final updated = _chats
          .where((item) =>
              item.peer.username.trim().toLowerCase() != peerUsername)
          .toList();
      setState(() {
        _hiddenChatUsernames = next;
        _hiddenChatsOwner = username;
        _chats = updated;
      });
      ChatsScreen.cachedChats = List<ChatPreview>.from(updated);
      ChatsScreen.cachedChatsOwner = username;
      ChatsScreen.totalUnread =
          updated.fold(0, (total, item) => total + item.unreadCount);
      _applyFilters();
      unawaited(_syncHiddenChatChangesWithServer(username));
      _showNovynAlert('Chat deleted. Friend is still in your contacts.');
    } catch (error) {
      _showNovynAlert('Could not delete chat: ${error.toString()}');
    }
  }

  Future<void> _unhideChatsWithNewMessages(
    List<ChatPreview> conversations,
  ) async {
    final username =
        context.read<AuthService>().user?.username.trim().toLowerCase();
    if (username == null || username.isEmpty ||
        _hiddenChatsOwner != username || _hiddenChatUsernames.isEmpty) {
      return;
    }
    final previousByPeer = {
      for (final chat in _lastSocketConversations)
        chat.peer.username.trim().toLowerCase(): chat,
    };
    final newlyMessaged = <String>{};
    for (final chat in conversations) {
      final peer = chat.peer.username.trim().toLowerCase();
      final previous = previousByPeer[peer];
      if (_hiddenChatUsernames.contains(peer) && previous != null &&
          chat.lastTime.isAfter(previous.lastTime)) {
        newlyMessaged.add(peer);
      }
    }
    if (newlyMessaged.isEmpty) return;

    final next = Set<String>.from(_hiddenChatUsernames)
      ..removeAll(newlyMessaged);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _hiddenChatsPreferenceKey(username),
        next.toList(),
      );
      for (final peer in newlyMessaged) {
        await _queueHiddenChatChange(username, peer, false);
      }
      if (!mounted ||
          context.read<AuthService>().user?.username.trim().toLowerCase() !=
              username) {
        return;
      }
      setState(() => _hiddenChatUsernames = next);
      _applyFilters();
    } catch (error) {
      debugPrint('Could not restore chat after a new message: $error');
    }
  }

  List<ChatPreview> _withPinnedPreferences(
    List<ChatPreview> chats, {
    Set<String>? pinnedUsernames,
  }) {
    final pins = pinnedUsernames ?? _pinnedChatUsernames;
    final previews = chats
        .map((chat) {
          final peer = chat.peer.username.trim().toLowerCase();
          return chat.copyWith(
            isPinned: pins.contains(peer),
            isArchived: _archivedChatUsernames.contains(peer),
          );
        })
        .toList();
    previews.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.lastTime.compareTo(a.lastTime);
    });
    return previews;
  }

  Future<void> _togglePinChat(ChatPreview chat) async {
    final username =
        context.read<AuthService>().user?.username.trim().toLowerCase();
    final peerUsername = chat.peer.username.trim().toLowerCase();
    if (username == null || username.isEmpty || peerUsername.isEmpty) {
      _showNovynAlert('Could not update this chat pin.');
      return;
    }

    if (!_pinPreferencesLoaded || _pinPreferencesOwner != username) {
      await _loadPinnedChatPreferences(username);
    }
    if (!_pinPreferencesLoaded || _pinPreferencesOwner != username) {
      _showNovynAlert('Pinned chats are still loading. Please try again.');
      return;
    }

    final shouldPin = !_pinnedChatUsernames.contains(peerUsername);
    final next = Set<String>.from(_pinnedChatUsernames);
    if (shouldPin) {
      if (next.length >= 5) {
        _showNovynAlert('You can pin up to 5 chats. Unpin one to add another.');
        return;
      }
      next.add(peerUsername);
    } else {
      next.remove(peerUsername);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final orderedPins = next.toList();
      final saved = await prefs.setStringList(
        _pinnedPreferenceKey(username),
        orderedPins,
      );
      if (!saved) throw StateError('Could not save your pinned chats.');
      if (!mounted ||
          context.read<AuthService>().user?.username.trim().toLowerCase() !=
              username) {
        return;
      }

      final updated = _withPinnedPreferences(
        _chats,
        pinnedUsernames: next,
      );
      setState(() {
        _pinnedChatUsernames = next;
        _chats = updated;
      });
      ChatsScreen.cachedChats = List<ChatPreview>.from(updated);
      ChatsScreen.cachedChatsOwner = username;
      ChatsScreen.totalUnread =
          updated.fold(0, (total, item) => total + item.unreadCount);
      _applyFilters();

      // Keep the local chat databases in step with the account preference.
      final updatedChat = chat.copyWith(isPinned: shouldPin);
      await HybridDbService.saveChat(updatedChat);
      if (!mounted) return;

      HapticService.vibrate(
        NovynHapticType.selection,
        category: HapticCategory.chat,
      );
      _showNovynAlert(
        shouldPin ? '${chat.peer.name} pinned' : '${chat.peer.name} unpinned',
      );
    } catch (error) {
      if (mounted) {
        _showNovynAlert('Could not update pin: ${error.toString()}');
      }
    }
  }

  bool _sameConversationReferences(
    List<ChatPreview> previous,
    List<ChatPreview> next,
  ) {
    if (identical(previous, next)) return true;
    if (previous.length != next.length) return false;
    for (var index = 0; index < previous.length; index++) {
      if (!identical(previous[index], next[index])) return false;
    }
    return true;
  }

  void _handleSocketUpdate() {
    // Keep this mounted Chats route synchronized even while a chat detail
    // page is above it. Presence events are transient; ignoring them while the
    // route is covered leaves stale online indicators and cached avatars when
    // the user returns home. The reconciliation below only runs for actual
    // socket snapshot changes.
    final owner = context
        .read<AuthService>()
        .user
        ?.username
        .trim()
        .toLowerCase();
    if (owner == null || owner.isEmpty) return;
    final socket = context.read<SocketService>();

    // A reconnect can authenticate before its fresh friend-list snapshot is
    // fully parsed/decrypted. Process the hidden-chat tombstones independently
    // of hasLoadedConversations so they can immediately filter the cached UI.
    if (!socket.isAuthenticated ||
        socket.myUsername?.trim().toLowerCase() != owner) {
      return;
    }

    if (_hiddenChatsOwner != owner) {
      unawaited(_loadHiddenChatPreferences(owner).then((_) {
        if (mounted &&
            _hiddenChatsOwner == owner &&
            context.read<AuthService>().user?.username.trim().toLowerCase() ==
                owner) {
          _handleSocketUpdate();
        }
      }));
      return;
    }

    // Apply remote account-level deletions even when the conversation objects
    // themselves are unchanged. A hidden_chats_updated event often changes
    // only this set; returning early on identical conversation references
    // used to leave the deleted row visible until the next friend-list update.
    final remoteHidden = socket.hiddenChatUsernames;
    // Keep local, not-yet-acknowledged changes visible while also applying
    // deletions made on another device. Local pending operations are reconciled
    // with the server immediately after its first conversation snapshot.
    final effectiveHidden = Set<String>.from(remoteHidden);
    if (_hasPendingHiddenChatChanges) {
      effectiveHidden.addAll(_hiddenChatUsernames);
    }
    final hiddenChanged =
        effectiveHidden.length != _hiddenChatUsernames.length ||
        !effectiveHidden.containsAll(_hiddenChatUsernames);
    if (hiddenChanged) {
      _hiddenChatUsernames = effectiveHidden;
      _hiddenChatsOwner = owner;
      _applyFilters();
    }
    if (!_hasPendingHiddenChatChanges) {
      unawaited(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(
          _hiddenChatsPreferenceKey(owner),
          remoteHidden.toList(),
        );
      }());
    }

    // Never treat the previous connection's conversation cache as the new
    // server snapshot. Hidden state above is still applied while this is false.
    if (!socket.hasLoadedConversations) return;

    final conversations = socket.conversations;
    unawaited(
      _unhideChatsWithNewMessages(conversations)
          .then((_) => _syncHiddenChatChangesWithServer(owner)),
    );
    if (_lastSocketSnapshotOwner == owner &&
        _sameConversationReferences(_lastSocketConversations, conversations)) {
      return;
    }
    // A completed server snapshot supersedes any in-flight cache hydration.
    // This prevents an older local read from overwriting fresh conversations.
    _loadGeneration++;
    _applyServerConversations(owner, conversations);
  }

  bool _hasCurrentServerSnapshot(SocketService socket, String username) {
    final owner = username.trim().toLowerCase();
    return owner.isNotEmpty &&
        socket.isAuthenticated &&
        socket.hasLoadedConversations &&
        socket.myUsername?.trim().toLowerCase() == owner;
  }


  String _chatPreviewSnapshotKey(String username) {
    final accountId = context.read<AuthService>().user?.userId.trim() ?? '';
    final owner = accountId.isNotEmpty
        ? accountId
        : username.trim().toLowerCase();
    return 'novyn_chat_preview_snapshot_v1_$owner';
  }

  Map<String, dynamic> _encodeChatPreviewSnapshot(ChatPreview chat) {
    final peer = chat.peer;
    return {
      'chatId': chat.chatId,
      'peerUid': chat.peerUid,
      'peer': {
        'uid': peer.uid,
        'name': peer.name,
        'username': peer.username,
        'email': peer.email,
        'bio': peer.bio,
        'age': peer.age,
        'gender': peer.gender,
        'createdAt': peer.createdAt.toIso8601String(),
        'isOnline': false,
        'lastSeen': peer.lastSeen?.toIso8601String(),
        'status': peer.status,
        'photoUrl': peer.photoUrl,
        'lastSeenVisibility': peer.lastSeenVisibility,
        'profilePhotoVisibility': peer.profilePhotoVisibility,
        'readReceipts': peer.readReceipts,
      },
      'lastMessage': chat.lastMessage,
      'lastTime': chat.lastTime.toIso8601String(),
      'unreadCount': chat.unreadCount,
      'isPinned': chat.isPinned,
      'isArchived': chat.isArchived,
      'isGroup': chat.isGroup,
      'lastMessageId': chat.lastMessageId,
      'lastMessageFrom': chat.lastMessageFrom,
      'lastMessageDeliveredAt':
          chat.lastMessageDeliveredAt?.toIso8601String(),
      'lastMessageSeenAt': chat.lastMessageSeenAt?.toIso8601String(),
    };
  }

  List<ChatPreview> _decodeChatPreviewSnapshot(Object? decoded) {
    if (decoded is! List) {
      throw const FormatException('Invalid chat preview snapshot');
    }

    DateTime? parseDate(Object? value) {
      final raw = value?.toString() ?? '';
      return raw.isEmpty ? null : DateTime.tryParse(raw);
    }

    final previews = <ChatPreview>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final row = Map<String, dynamic>.from(item);
      final peerData = row['peer'] is Map
          ? Map<String, dynamic>.from(row['peer'] as Map)
          : <String, dynamic>{};
      final peerUid = (row['peerUid'] ?? peerData['uid'] ?? '')
          .toString()
          .trim();
      if (peerUid.isEmpty) continue;

      final lastTime = parseDate(row['lastTime']) ?? DateTime(2000);
      final peer = UserModel(
        uid: (peerData['uid'] ?? peerUid).toString(),
        name: (peerData['name'] ?? peerData['username'] ?? peerUid).toString(),
        username: (peerData['username'] ?? peerUid).toString(),
        email: (peerData['email'] ?? '').toString(),
        bio: (peerData['bio'] ?? '').toString(),
        age: peerData['age'] is num ? (peerData['age'] as num).toInt() : null,
        gender: (peerData['gender'] ?? '').toString(),
        createdAt: parseDate(peerData['createdAt']) ?? lastTime,
        // Presence is live-session data; never replay a stale online state.
        isOnline: false,
        lastSeen: parseDate(peerData['lastSeen']),
        status: (peerData['status'] ?? 'Offline').toString(),
        photoUrl: (peerData['photoUrl'] ?? '').toString(),
        lastSeenVisibility:
            (peerData['lastSeenVisibility'] ?? 'everyone').toString(),
        profilePhotoVisibility:
            (peerData['profilePhotoVisibility'] ?? 'everyone').toString(),
        readReceipts: peerData['readReceipts'] is bool
            ? peerData['readReceipts'] as bool
            : true,
      );

      previews.add(ChatPreview(
        chatId: (row['chatId'] ?? '').toString(),
        peerUid: peerUid,
        peer: peer,
        lastMessage: (row['lastMessage'] ?? '').toString(),
        lastTime: lastTime,
        unreadCount:
            row['unreadCount'] is num ? (row['unreadCount'] as num).toInt() : 0,
        isPinned: row['isPinned'] == true,
        isArchived: row['isArchived'] == true,
        isGroup: row['isGroup'] == true,
        lastMessageId: (row['lastMessageId'] ?? '').toString(),
        lastMessageFrom: (row['lastMessageFrom'] ?? '').toString(),
        lastMessageDeliveredAt: parseDate(row['lastMessageDeliveredAt']),
        lastMessageSeenAt: parseDate(row['lastMessageSeenAt']),
      ));
    }
    return previews;
  }

  Future<List<ChatPreview>?> _loadPersistedChatPreviewSnapshot(
    String username,
  ) async {
    try {
      final cacheKey = _chatPreviewSnapshotKey(username);
      final prefs = await SharedPreferences.getInstance();
      final encoded = prefs.getString(cacheKey);
      if (encoded == null) return null;
      return _decodeChatPreviewSnapshot(jsonDecode(encoded));
    } catch (error) {
      debugPrint('Could not restore chat preview snapshot: $error');
      return null;
    }
  }

  Future<void> _persistChatPreviewSnapshot(
    String username,
    List<ChatPreview> chats,
  ) async {
    try {
      final authUser = context.read<AuthService>().user;
      final owner = username.trim().toLowerCase();
      if (authUser == null ||
          authUser.username.trim().toLowerCase() != owner) {
        return;
      }
      final cacheKey = _chatPreviewSnapshotKey(username);
      final snapshot = jsonEncode(
        chats.map(_encodeChatPreviewSnapshot).toList(growable: false),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cacheKey, snapshot);
    } catch (error) {
      debugPrint('Could not save chat preview snapshot: $error');
    }
  }

  void _applyServerConversations(
    String username,
    List<ChatPreview> conversations,
  ) {
    final owner = username.trim().toLowerCase();
    final previews = _withPinnedPreferences(
      List<ChatPreview>.from(conversations),
    );
    _lastSocketConversations = List<ChatPreview>.from(conversations);
    _lastSocketSnapshotOwner = owner;
    ChatsScreen.cachedChats = previews;
    ChatsScreen.cachedChatsOwner = owner;
    ChatsScreen.totalUnread =
        previews.fold(0, (total, chat) => total + chat.unreadCount);
    // Persist even an empty completed snapshot. That lets the next app launch
    // render the real empty state immediately instead of waiting on the socket.
    unawaited(_persistChatPreviewSnapshot(username, previews));

    if (!mounted) return;
    setState(() {
      _chats = previews;
      _loading = false;
    });
    _applyFilters();
  }

  Future<void> _loadChats({
    bool silent = false,
    bool restorePersistedSnapshot = false,
  }) async {
    final generation = silent ? _loadGeneration : ++_loadGeneration;
    final auth = context.read<AuthService>();
    final myUsername = auth.user?.username;
    if (myUsername == null) {
      if (!silent) setState(() => _loading = false);
      return;
    }

    // Resolve local deletion state before reading/rendering cached chat rows.
    // This never waits for network or server authentication.
    if (_hiddenChatsOwner != myUsername.toLowerCase()) {
      await _loadHiddenChatPreferences(myUsername.toLowerCase());
    }
    if (!mounted || generation != _loadGeneration ||
        context.read<AuthService>().user?.username != myUsername) {
      return;
    }

    final socket = context.read<SocketService>();
    // If the authenticated socket already has a complete snapshot, it is the
    // correct first-frame source. Do not briefly paint an older Hive/Drift row
    // and replace it immediately afterwards.
    if (_hasCurrentServerSnapshot(socket, myUsername)) {
      _applyServerConversations(myUsername, socket.conversations);
      return;
    }

    // Restore the last confirmed snapshot only on a cold start/account
    // switch. A returning tab or pull-to-refresh must not replace newer
    // in-memory previews with an older disk snapshot.
    if (restorePersistedSnapshot && !silent) {
      final persistedSnapshot =
          await _loadPersistedChatPreviewSnapshot(myUsername);
      if (!mounted || generation != _loadGeneration ||
          context.read<AuthService>().user?.username != myUsername) {
        return;
      }
      if (persistedSnapshot != null) {
        final previews = _withPinnedPreferences(persistedSnapshot);
        setState(() {
          _chats = previews;
          _loading = false;
        });
        ChatsScreen.cachedChats = List<ChatPreview>.from(previews);
        ChatsScreen.cachedChatsOwner = myUsername.toLowerCase();
        ChatsScreen.totalUnread =
            previews.fold(0, (total, chat) => total + chat.unreadCount);
        _applyFilters();
        // SocketService continues refreshing in the background. Its next
        // authenticated friend_list snapshot will replace this cached preview.
        return;
      }
    }

    // 1. Legacy local DB fallback; seed the fast snapshot for future launches.
    if (!silent) {
      final cachedChats = await HybridDbService.getChats();
      if (!mounted || generation != _loadGeneration ||
          context.read<AuthService>().user?.username != myUsername) {
        return;
      }
      if (cachedChats.isNotEmpty && mounted) {
        final peerUids = cachedChats
            .map((c) => c['peerUid'] as String?)
            .where((uid) => uid != null)
            .cast<String>()
            .toList();
        final cachedUsers = await HybridDbService.getUsers(peerUids);
        if (!mounted || generation != _loadGeneration ||
            context.read<AuthService>().user?.username != myUsername) {
          return;
        }

        final previews = <ChatPreview>[];
        for (final chat in cachedChats) {
          final peerUid = chat['peerUid'] as String?;
          if (peerUid == null) continue;
          final lastTime =
              DateTime.tryParse(chat['lastTime'] ?? '') ?? DateTime(2000);
          // Older app versions stored chat rows without persisting peer
          // profiles. Rebuild a usable row from the username until the server
          // refresh supplies the full display name and avatar.
          final peer = cachedUsers[peerUid] ??
              UserModel(
                uid: peerUid,
                name: peerUid,
                username: peerUid,
                email: '',
                bio: '',
                createdAt: lastTime,
              );
          previews.add(ChatPreview(
            chatId: chat['chatId'] ?? '',
            peerUid: peerUid,
            peer: peer,
            lastMessage: chat['lastMessage'] ?? '',
            lastMessageId: chat['lastMessageId']?.toString() ?? '',
            lastMessageFrom: chat['lastMessageFrom']?.toString() ?? '',
            lastMessageDeliveredAt: DateTime.tryParse(
              chat['lastMessageDeliveredAt']?.toString() ?? '',
            ),
            lastMessageSeenAt: DateTime.tryParse(
              chat['lastMessageSeenAt']?.toString() ?? '',
            ),
            lastTime: lastTime,
            unreadCount: (chat['unreadCount'] as num?)?.toInt() ?? 0,
            isPinned: _pinnedChatUsernames.contains(
              peer.username.trim().toLowerCase(),
            ),
            isArchived: chat['isArchived'] == true,
            isGroup: chat['isGroup'] == true,
          ));
        }
        if (previews.isNotEmpty && mounted) {
          final orderedPreviews = _withPinnedPreferences(previews);
          setState(() {
            _chats = orderedPreviews;
            _loading = false;
          });
          _applyFilters();
          ChatsScreen.cachedChats = orderedPreviews;
          ChatsScreen.cachedChatsOwner = myUsername.toLowerCase();
          ChatsScreen.totalUnread =
              orderedPreviews.fold(0, (s, c) => s + c.unreadCount);
          unawaited(_persistChatPreviewSnapshot(myUsername, orderedPreviews));
        }
      }
    }

    // 2. Use only the authenticated account's completed server snapshot.
    // An unauthenticated/empty socket list must never replace the local cache.
    final hasCurrentServerSnapshot = _hasCurrentServerSnapshot(socket, myUsername);
    final conversations = socket.conversations;

    if (hasCurrentServerSnapshot && mounted) {
      _applyServerConversations(myUsername, conversations);
      return;
    }

    // 3. No authenticated snapshot yet: keep the loading state while
    // Socket.IO resumes and delivers friend_list. An empty local cache is not
    // proof that this account has no conversations; only a completed,
    // authenticated server snapshot can confirm a genuine empty state.

  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isActive = TickerMode.of(context);
    if (_homeTabIsActive == isActive) return;
    _homeTabIsActive = isActive;
    if (isActive && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _showNewChatFab = true;
      _scheduleNewChatFabHide();
    } else {
      _newChatFabTimer?.cancel();
    }
  }

  void _scheduleNewChatFabHide() {
    _newChatFabTimer?.cancel();
    if (_homeTabIsActive != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _newChatFabTimer = Timer(_newChatFabIdleDelay, () {
      if (!mounted || _homeTabIsActive != true) return;
      // Keep the quick-action menu pinned open until the user dismisses it.
      // The five-second idle timer starts again only after it is collapsed.
      if (_newChatActionsExpanded) return;
      if (_showNewChatFab) {
        setState(() => _showNewChatFab = false);
      }
    });
  }

  void _revealNewChatFab() {
    if (_homeTabIsActive != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (!_showNewChatFab && mounted) {
      setState(() => _showNewChatFab = true);
    }
    _scheduleNewChatFabHide();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final username = _observedUsername;
      if (username != null && username.isNotEmpty) {
        unawaited(NotificationInboxService.instance.activate(username));
      }
      _revealNewChatFab();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _newChatFabTimer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _newChatFabTimer?.cancel();
    _authService?.removeListener(_handleAuthChanged);
    try {
      context.read<SocketService>().removeListener(_handleSocketUpdate);
    } catch (_) {}
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<bool> _requireChatUnlock() async {
    final settings = context.read<SettingsService>();
    if (!settings.appLockEnabled ||
        settings.appLockPin == null ||
        settings.appLockPin!.isEmpty ||
        !settings.secureStorageAvailable) {
      _showNovynAlert('Chat Lock needs App Lock enabled, a secure PIN and available secure storage.');
      return false;
    }
    final unlocked = await Navigator.of(context).push<bool>(
      NovynPageRoute<bool>(
        child: AppLockScreen(
          onUnlocked: () => Navigator.of(context).pop(true),
        ),
      ),
    );
    return unlocked == true && mounted;
  }

  Future<void> _showArchivedChats() async {
    _searchController.clear();
    _search = '';
    _searchFocusNode.unfocus();
    setState(() {
      _showingArchivedChats = true;
      _showingLockedChats = false;
      _selectionMode = false;
      _selectedChatIds.clear();
      _isSearchVisible = false;
    });
    _applyFilters();
  }

  Future<void> _showLockedChats() async {
    if (_lockedChatUsernames.isEmpty) {
      _showNovynAlert('No locked chats yet. Lock a conversation from its chat menu.');
      return;
    }
    if (!await _requireChatUnlock() || !mounted) return;
    _searchController.clear();
    _search = '';
    _searchFocusNode.unfocus();
    setState(() {
      _showingLockedChats = true;
      _showingArchivedChats = false;
      _selectionMode = false;
      _selectedChatIds.clear();
      _isSearchVisible = false;
    });
    _applyFilters();
  }

  void _returnToAllChats() {
    setState(() {
      _showingArchivedChats = false;
      _showingLockedChats = false;
      _selectionMode = false;
      _selectedChatIds.clear();
    });
    _applyFilters();
  }

  void _toggleSelectionMode() {
    setState(() {
      _selectionMode = !_selectionMode;
      _selectedChatIds.clear();
      _showingArchivedChats = false;
      _showingLockedChats = false;
    });
    _applyFilters();
  }

  void _toggleChatSelection(ChatPreview chat) {
    setState(() {
      if (!_selectionMode) _selectionMode = true;
      if (!_selectedChatIds.add(chat.chatId)) {
        _selectedChatIds.remove(chat.chatId);
      }
    });
  }

  void _selectAllVisibleChats() {
    setState(() {
      _selectedChatIds
        ..clear()
        ..addAll(_filtered.map((chat) => chat.chatId));
    });
  }

  Future<void> _archiveSelectedChats() async {
    final account = context.read<AuthService>().user?.username.trim().toLowerCase();
    if (account == null || account.isEmpty || _selectedChatIds.isEmpty) return;
    final selected = _chats.where((chat) => _selectedChatIds.contains(chat.chatId)).toList();
    final nextArchived = Set<String>.from(_archivedChatUsernames);
    final nextLocked = Set<String>.from(_lockedChatUsernames);
    for (final chat in selected) { final peer = chat.peer.username.trim().toLowerCase(); nextArchived.add(peer); nextLocked.remove(peer); }
    try {
      final prefs = await SharedPreferences.getInstance();
      final a = await prefs.setStringList(_archivedChatsPreferenceKey(account), nextArchived.toList());
      final l = await prefs.setStringList(_lockedChatsPreferenceKey(account), nextLocked.toList());
      if (!a || !l) throw StateError('Could not save archived chats.');
      if (!mounted || context.read<AuthService>().user?.username.trim().toLowerCase() != account) return;
      final peers = selected.map((chat) => chat.peer.username.trim().toLowerCase()).toSet();
      final updated = _chats.map((chat) => peers.contains(chat.peer.username.trim().toLowerCase())
          ? chat.copyWith(isArchived: true) : chat).toList();
      setState(() { _archivedChatUsernames = nextArchived; _lockedChatUsernames = nextLocked; _chats = _withPinnedPreferences(updated); _selectionMode = false; _selectedChatIds.clear(); });
      for (final peer in peers) { NotificationService.setChatArchivedForNotifications(peer, true); }
      ChatsScreen.cachedChats = List<ChatPreview>.from(_chats);
      ChatsScreen.cachedChatsOwner = account;
      await Future.wait(selected.map((chat) => HybridDbService.saveChat(chat.copyWith(isArchived: true))));
      _applyFilters();
      _showNovynAlert('${selected.length} chat${selected.length == 1 ? '' : 's'} archived');
    } catch (error) { _showNovynAlert('Could not archive selected chats: $error'); }
  }

  Future<void> _markAllChatsRead() async {
    try {
      final result = await context.read<SocketService>().markAllConversationsAsRead();
      if (result['ok'] != true) {
        _showNovynAlert(result['message']?.toString() ?? 'Could not mark chats as read.');
        return;
      }
      if (!mounted) return;
      final updated = _chats
          .map((chat) => chat.copyWith(unreadCount: 0))
          .toList();
      setState(() {
        _chats = updated;
        _filtered = _filtered
            .map((chat) => chat.copyWith(unreadCount: 0))
            .toList();
      });
      ChatsScreen.cachedChats = List<ChatPreview>.from(updated);
      ChatsScreen.totalUnread = 0;
      _showNovynAlert('All chats marked as read');
    } catch (error) {
      _showNovynAlert('Could not mark chats as read: $error');
    }
  }

  Future<void> _inviteFriends() async {
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    final invite = [
      'Join me on Novyn!',
      if (username.isNotEmpty) 'Find me as @$username.',
      'https://chat-novyn.web.app',
    ].join(' ');
    try {
      await Share.share(invite, subject: 'Join me on Novyn');
    } catch (error) {
      _showNovynAlert('Could not open the share sheet: $error');
    }
  }

  Future<void> _openStarredMessages() async {
    await Navigator.of(context).push<void>(
      NovynPageRoute<void>(
        child: StarredMessagesScreen(
          chats: List<ChatPreview>.from(_chats),
          onOpenChat: _openChat,
        ),
      ),
    );
  }

  void _openMessageRequests() {
    Navigator.of(context).push<void>(
      NovynPageRoute<void>(child: const MessageRequestsScreen()),
    );
  }

  void _openCreateGroup() {
    final myUid = context.read<AuthService>().user?.username;
    if (myUid == null || myUid.isEmpty) return;
    Navigator.push(
      context,
      NovynPageRoute<void>(
        child: CreateGroupScreen(myUid: myUid),
      ),
    );
  }

  void _openChat(ChatPreview chat) async {
    await Navigator.of(context).push<void>(
      NovynPageRoute<void>(
        chatPage: true,
        child: ChatDetailScreen(
          peer: chat.peer,
          isGroup: chat.isGroup,
          chatLockAlreadyVerified: _showingLockedChats,
        ),
      ),
    );
    // Socket updates are intentionally ignored while this route is covered.
    // Catch up once after the pop animation has completed and the chat list is
    // visible again, rather than rebuilding it behind the conversation.
    if (mounted) _handleSocketUpdate();
  }

  void _showNovynAlert(String message) {
    if (!mounted) return;
    final lower = message.toLowerCase();
    NovynAlert.show(
      context,
      message,
      isError: lower.startsWith('could not') || lower.contains('still loading'),
      title: lower.contains('pinned') ? 'Chat updated' : null,
      icon: lower.contains('pinned') ? Icons.push_pin_rounded : null,
    );
  }

  void _applyFilters() {
    final settings = context.read<SettingsService>();
    final blockedUids = settings.blockedUids;
    final isDecoy = settings.decoyMode;

    final next = isDecoy
        ? <ChatPreview>[]
        : _chats.where((chat) {
            final peer = chat.peer.username.trim().toLowerCase();
            final isArchived = _archivedChatUsernames.contains(peer) || chat.isArchived;
            final isLocked = _lockedChatUsernames.contains(peer);
            if (_showingArchivedChats) {
              if (!isArchived) return false;
            } else if (_showingLockedChats) {
              if (!isLocked) return false;
            } else if (isArchived || isLocked) {
              return false;
            }
            if (blockedUids.contains(chat.peerUid) ||
                _hiddenChatUsernames.contains(peer)) {
              return false;
            }
            if (_chatFilter == 'unread' && chat.unreadCount <= 0) return false;
            if (_chatFilter == 'groups' && !chat.isGroup) return false;
            if (_search.isEmpty) return true;
            final query = _search.trim().toLowerCase();
            return chat.peer.name.toLowerCase().contains(query) ||
                peer.contains(query);
          }).toList()
      ..sort((a, b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
        return b.lastTime.compareTo(a.lastTime);
      });

    if (!mounted) return;
    setState(() => _filtered = next);
  }

  String get morphFilter => _chatFilter;
  bool get morphSearchVisible => _isSearchVisible;

  void setMorphFilter(String value) {
    if (!mounted || !const {'all', 'unread', 'groups'}.contains(value) ||
        value == _chatFilter) return;
    HapticService.vibrate(
      NovynHapticType.selection,
      category: HapticCategory.chat,
    );
    setState(() => _chatFilter = value);
    _applyFilters();
  }

  void toggleMorphSearch() {
    if (!mounted) return;
    if (_isSearchVisible) {
      _closeSearch();
      return;
    }
    setState(() => _isSearchVisible = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isSearchVisible) _searchFocusNode.requestFocus();
    });
  }

  Future<void> openMorphMore(BuildContext anchorContext) =>
      _showNewActionsMenu(anchorContext);

  void _onSearch(String query) {
    _search = query;
    _applyFilters();
  }

  void _closeSearch() {
    if (!_isSearchVisible &&
        !_searchFocusNode.hasFocus &&
        _search.isEmpty) {
      return;
    }
    _searchFocusNode.unfocus();
    _searchController.clear();
    _search = '';
    if (_isSearchVisible && mounted) {
      setState(() => _isSearchVisible = false);
    }
    _applyFilters();
  }

  void _openFriendRequests() {
    final myUid = context.read<AuthService>().user?.username.trim();
    if (myUid == null || myUid.isEmpty) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ReceivedFriendRequestsScreen(myUid: myUid),
      ),
    );
  }

  void _openDiscoverPeople() {
    setState(() => _newChatActionsExpanded = false);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const DiscoverScreen()),
    );
  }

  void _openBuddyChat(UserModel user) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ChatDetailScreen(peer: user),
      ),
    );
  }

  void _openBuddyPicker({String title = 'New chat'}) {
    if (_newChatActionsExpanded) {
      setState(() => _newChatActionsExpanded = false);
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return FractionallySizedBox(
          heightFactor: .94,
          child: Material(
            color: NovynTheme.pageBg(sheetContext),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(30),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 13, bottom: 8),
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: .35),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                Expanded(
                  child: PeopleScreen(
                    isNewChatSheet: true,
                    sheetTitle: title,
                    onOpenChat: _openBuddyChat,
                    onOpenDiscover: _openDiscoverPeople,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeaderAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    int badgeCount = 0,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 46,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Center(
                  child: NovynIcon(
                    icon,
                    size: 22,
                    color: colors.primary,
                  ),
                ),
                if (badgeCount > 0)
                  Positioned(
                    top: 3,
                    right: 5,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 17,
                        minHeight: 17,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFFE34D73),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: colors.surface,
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        badgeCount > 99 ? '99+' : '$badgeCount',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          height: 1,
                          fontWeight: FontWeight.w600,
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

  Widget _buildNewChatQuickAction({
    required String title,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          HapticService.vibrate(
            NovynHapticType.selection,
            category: HapticCategory.chat,
          );
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 8, 8, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: theme.colorScheme.onSurface,
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 11),
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  shape: BoxShape.circle,
                ),
                child: NovynIcon(icon, color: theme.colorScheme.onPrimary, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Read this above Scaffold: its FAB subtree may receive adjusted
    // MediaQuery insets after Scaffold has consumed the keyboard inset.
    final isDecoy = context.watch<SettingsService>().decoyMode;
    final auth = context.watch<AuthService>();
    final allChats = isDecoy ? <ChatPreview>[] : _filtered;
    final activeChats = allChats;
    final showChatSections = !_selectionMode &&
        !_showingArchivedChats &&
        !_showingLockedChats &&
        _chatFilter == 'all' &&
        _search.trim().isEmpty;
    final pinnedChats = showChatSections
        ? activeChats.where((chat) => chat.isPinned).toList()
        : <ChatPreview>[];
    final regularChats = showChatSections
        ? activeChats.where((chat) => !chat.isPinned).toList()
        : activeChats;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(
        // Let the Chats wallpaper paint behind the status bar. Disable
        // Android's automatic contrast scrim so it stays visually seamless.
        statusBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      ),
      child: WillPopScope(
      onWillPop: () async {
        if (_newChatActionsExpanded) {
          setState(() => _newChatActionsExpanded = false);
          return false;
        }
        if (_selectionMode || _showingArchivedChats || _showingLockedChats) {
          if (_selectionMode) {
            _toggleSelectionMode();
          } else {
            _returnToAllChats();
          }
          return false;
        }
        return true;
      },
      child: Scaffold(
      // MainScreen already resizes this tab above the keyboard. Prevent this
      // nested Scaffold from applying a second keyboard inset to its FAB.
      resizeToAvoidBottomInset: false,
      backgroundColor: Colors.transparent,
      body: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _revealNewChatFab(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const _ChatsAmbientBackground(),
            SafeArea(
              top: !widget.useSharedHeader,
              child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.useSharedHeader)
              NovynMainTabHeader(
              title: _selectionMode
                  ? 'Select chats'
                  : _showingArchivedChats
                      ? 'Archived chats'
                      : _showingLockedChats
                          ? 'Locked chats'
                          : 'Chats',
              leading: _selectionMode || _showingArchivedChats || _showingLockedChats
                  ? IconButton(
                      tooltip: 'Back',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 44,
                      ),
                      onPressed: _selectionMode
                          ? _toggleSelectionMode
                          : _returnToAllChats,
                      icon: const NovynIcon(Icons.arrow_back_rounded),
                    )
                  : null,
              actions: _selectionMode
                  ? IconButton(
                      tooltip: 'Select all',
                      onPressed: _selectAllVisibleChats,
                      icon: const NovynIcon(Icons.select_all_rounded),
                    )
                  : NovynHeaderActions(
                      searchVisible: _isSearchVisible,
                      searchTapRegionGroupId: _searchTapRegionGroup,
                      onSearchTap: () {
                        if (_isSearchVisible) {
                          _closeSearch();
                        } else {
                          setState(() => _isSearchVisible = true);
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && _isSearchVisible) {
                              _searchFocusNode.requestFocus();
                            }
                          });
                        }
                      },
                      trailingAction: Tooltip(
                        message: 'More options',
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () {
                              final anchor = _headerMoreButtonKey.currentContext;
                              if (anchor != null) _showNewActionsMenu(anchor);
                            },
                            child: SizedBox(
                              key: _headerMoreButtonKey,
                              width: 44,
                              height: 42,
                              child: NovynIcon(
                                Icons.more_horiz_rounded,
                                size: 19,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
              avatarAction: _selectionMode || widget.onOpenSettings == null
                  ? null
                  : NovynHeaderAvatarAction(
                      name: auth.user?.displayName ?? 'Settings',
                      photoUrl: auth.user?.photoUrl ?? '',
                      onTap: widget.onOpenSettings!,
                    ),
            ),
            if (!widget.useSharedHeader && !_selectionMode && !_showingArchivedChats && !_showingLockedChats)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 18, 10),
                child: Row(
                  children: [
                    for (final option in const [
                      ('all', 'All'),
                      ('unread', 'Unread'),
                      ('groups', 'Groups'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(22),
                            onTap: () {
                              if (_chatFilter == option.$1) return;
                              HapticService.vibrate(
                                NovynHapticType.selection,
                                category: HapticCategory.chat,
                              );
                              setState(() => _chatFilter = option.$1);
                              _applyFilters();
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOutCubic,
                              height: 40,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              decoration: BoxDecoration(
                                color: _chatFilter == option.$1
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.surface,
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: _chatFilter == option.$1
                                      ? Theme.of(context).colorScheme.primary
                                      : Theme.of(context).colorScheme.outlineVariant
                                          .withValues(alpha: .38),
                                ),
                                boxShadow: _chatFilter == option.$1
                                    ? [
                                        BoxShadow(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary
                                              .withValues(alpha: .13),
                                          blurRadius: 10,
                                          offset: const Offset(0, 3),
                                        ),
                                      ]
                                    : const [],
                              ),
                              child: Text(
                                option.$2,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 13.5,
                                  height: 1.1,
                                  fontWeight: _chatFilter == option.$1
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: _chatFilter == option.$1
                                      ? Theme.of(context).colorScheme.onPrimary
                                      : Theme.of(context).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            AnimatedSize(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeInOutCubic,
              alignment: Alignment.topCenter,
              child: _isSearchVisible
                  ? Padding(
                      padding: EdgeInsets.only(top: widget.useSharedHeader ? MediaQuery.paddingOf(context).top + 312 * (MediaQuery.sizeOf(context).height / 800).clamp(.78, 1.0).toDouble() : 0),
                      child: TapRegion(
                      groupId: _searchTapRegionGroup,
                      onTapOutside: (_) {
                        // Defer until the outside control has handled its tap.
                        // This also prevents the header search button from
                        // reopening search when it is used to close the field.
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && _isSearchVisible) {
                            _closeSearch();
                          }
                        });
                      },
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        builder: (context, opacity, child) =>
                            Opacity(opacity: opacity, child: child),
                        child: _buildSearch(),
                      ),
                    ),
                  )
                  : const SizedBox(width: double.infinity, height: 0),
            ),
            if (_selectionMode) _buildSelectionToolbar(),
            Expanded(
              child: _loading
                  ? Center(child: CircularProgressIndicator(
                      color: Theme.of(context).colorScheme.primary))
                  : RefreshIndicator(
                      color: Theme.of(context).colorScheme.primary,
                      onRefresh: _loadChats,
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (notification.metrics.axis == Axis.vertical) {
                          }
                          if (notification is ScrollStartNotification ||
                              notification is ScrollUpdateNotification ||
                              notification is UserScrollNotification) {
                            _revealNewChatFab();
                            if (_newChatActionsExpanded) {
                              setState(() => _newChatActionsExpanded = false);
                            }
                          }
                          return false;
                        },
                        child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (widget.useSharedHeader && !_isSearchVisible)
                            SliverToBoxAdapter(
                              child: SizedBox(height: MediaQuery.paddingOf(context).top + 312 * (MediaQuery.sizeOf(context).height / 800).clamp(.78, 1.0).toDouble()),
                            ),
                          if (activeChats.isNotEmpty && showChatSections) ...[
                            if (pinnedChats.isNotEmpty) ...[
                              SliverToBoxAdapter(
                                child: _buildSectionLabel('PINNED'),
                              ),
                              _buildChatGroupSliver(pinnedChats),
                            ],
                            if (regularChats.isNotEmpty) ...[
                              SliverToBoxAdapter(
                                child: _buildSectionLabel('ALL CHATS'),
                              ),
                              _buildChatGroupSliver(regularChats),
                            ],
                          ],
                          if (activeChats.isNotEmpty && !showChatSections)
                            _buildChatGroupSliver(activeChats),
                          if (activeChats.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _buildEmpty(),
                            ),
                          // Reserve FAB clearance only when chat rows are present.
                          // The empty state already has its own bottom dock clearance.
                          if (activeChats.isNotEmpty)
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 112),
                            ),
                        ],
                      ),
                      ),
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

  Widget _buildSelectionToolbar() {
    final selectedCount = _selectedChatIds.length;
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.primary.withValues(alpha: .18)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$selectedCount selected',
              style: TextStyle(
                color: colors.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: selectedCount == 0 ? null : _archiveSelectedChats,
            child: const Text('Archive'),
          ),
          TextButton(
            onPressed: _toggleSelectionMode,
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Widget _buildSearch() {
    final theme = Theme.of(context);
    final textColor = theme.colorScheme.onSurfaceVariant;
    final accent = theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: theme.brightness == Brightness.dark
              ? theme.colorScheme.surface
              : Colors.white,
          borderRadius: BorderRadius.circular(25),
        ),
        child: Row(
          children: [
            NovynIcon(Icons.search_rounded, size: 21, color: textColor),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _searchController,
                focusNode: _searchFocusNode,
                onChanged: _onSearch,
                maxLines: 1,
                textAlignVertical: TextAlignVertical.center,
                cursorColor: accent,
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 15,
                  color: theme.colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  filled: false,
                  isDense: true,
                  isCollapsed: true,
                  contentPadding: EdgeInsets.zero,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: 'Search chats ya messages',
                  hintStyle: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 15,
                    color: textColor,
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _searchController,
              builder: (context, value, _) {
                if (value.text.isEmpty) return const SizedBox.shrink();
                return IconButton(
                  tooltip: 'Clear search',
                  constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    _searchController.clear();
                    _onSearch('');
                    _searchFocusNode.requestFocus();
                  },
                  icon: NovynIcon(Icons.close_rounded, size: 18, color: textColor),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStories(List<ChatPreview> pinnedChats) {
    if (pinnedChats.isEmpty) return const SizedBox.shrink();

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...pinnedChats.map((chat) => Padding(
                padding: const EdgeInsets.only(right: 18),
                child: _StoryCard(
                  name: chat.peer.name.split(' ').first,
                  peer: chat.peer,
                  onTap: () => _openChat(chat),
                ),
              )),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(String label, {IconData? icon}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 14, 18, 10),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'PlusJakartaSans',
          fontSize: 12,
          fontWeight: FontWeight.w500,
          letterSpacing: 1.25,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Future<void> _showNewActionsMenu(BuildContext anchorContext) async {
    final action = await _showReferenceMenu(
      anchorContext: anchorContext,
      entries: const [
        _ChatsMenuEntry.action(
          'new_chat',
          'New chat',
          Icons.chat_bubble_outline_rounded,
        ),
        _ChatsMenuEntry.action(
          'new_group',
          'New group',
          Icons.group_add_outlined,
        ),
        _ChatsMenuEntry.action(
          'discover',
          'Discover people',
          Icons.explore_outlined,
        ),
        _ChatsMenuEntry.divider(),
        _ChatsMenuEntry.action(
          'requests',
          'Requests',
          Icons.person_add_alt_1_outlined,
        ),
        _ChatsMenuEntry.action(
          'archived',
          'Archived chats',
          Icons.archive_outlined,
        ),
        _ChatsMenuEntry.action(
          'read_all',
          'Mark all as read',
          Icons.mark_chat_read_outlined,
        ),
      ],
    );

    if (!mounted || action == null) return;
    switch (action) {
      case 'new_chat':
        _openBuddyPicker();
        break;
      case 'new_group':
        _openCreateGroup();
        break;
      case 'discover':
        _openDiscoverPeople();
        break;
      case 'requests':
        _openFriendRequests();
        break;
      case 'archived':
        await _showArchivedChats();
        break;
      case 'read_all':
        await _markAllChatsRead();
        break;
    }
  }

  Future<String?> _showReferenceMenu({
    required BuildContext anchorContext,
    required List<_ChatsMenuEntry> entries,
    ChatPreview? highlightedChat,
    bool highlightedChatIsFavorite = false,
    Map<String, List<_ChatsMenuEntry>> submenus =
        const <String, List<_ChatsMenuEntry>>{},
  }) async {
    final anchorBox = anchorContext.findRenderObject() as RenderBox?;
    if (anchorBox == null || !anchorBox.hasSize) return null;

    final anchorTopLeft = anchorBox.localToGlobal(Offset.zero);
    final anchorRect = anchorTopLeft & anchorBox.size;
    final screenSize = MediaQuery.sizeOf(context);
    final safePadding = MediaQuery.paddingOf(context);
    const menuWidth = 244.0;
    final maxMenuLeft = screenSize.width - menuWidth - 12;
    final preferredLeft = highlightedChat != null
        ? anchorRect.left + 14
        : anchorRect.right - menuWidth;
    final menuLeft = preferredLeft.clamp(12.0, maxMenuLeft).toDouble();
    final colors = Theme.of(context).colorScheme;

    return showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close menu',
      barrierColor: Colors.black.withValues(alpha: .34),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        List<_ChatsMenuEntry> visibleEntries = entries;

        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final preferredHeight = 12.0 +
                visibleEntries.fold<double>(
                  0,
                  (height, entry) =>
                      height + (entry.divider ? 9.0 : 44.0),
                );
            final maxMenuHeight =
                screenSize.height - safePadding.top - safePadding.bottom - 24;
            final menuHeight = preferredHeight > maxMenuHeight
                ? maxMenuHeight
                : preferredHeight;
            final maxMenuTop =
                screenSize.height - safePadding.bottom - menuHeight - 12;

            double menuTop;
            if (highlightedChat != null) {
              final below = anchorRect.bottom + 10;
              menuTop = below + menuHeight <=
                      screenSize.height - safePadding.bottom - 12
                  ? below
                  : anchorRect.top - menuHeight - 10;
              menuTop = menuTop
                  .clamp(safePadding.top + 12, maxMenuTop)
                  .toDouble();
            } else {
              menuTop = (anchorRect.bottom + 8)
                  .clamp(safePadding.top + 8, maxMenuTop)
                  .toDouble();
            }

            final menu = Material(
              color: colors.surface,
              elevation: 16,
              shadowColor: Colors.black.withValues(alpha: .24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: .55),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final entry in visibleEntries)
                        if (entry.divider)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Container(
                              height: 1,
                              margin: const EdgeInsets.symmetric(horizontal: 8),
                              color: colors.outlineVariant.withValues(alpha: .72),
                            ),
                          )
                        else
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(13),
                              onTap: () {
                                final submenu = submenus[entry.value];
                                if (submenu != null) {
                                  setDialogState(() {
                                    visibleEntries = submenu;
                                  });
                                } else if (entry.value == '__menu_back') {
                                  setDialogState(() {
                                    visibleEntries = entries;
                                  });
                                } else {
                                  Navigator.of(dialogContext).pop(entry.value);
                                }
                              },
                              child: SizedBox(
                                height: 44,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  child: Row(
                                    children: [
                                      NovynIcon(
                                        entry.icon,
                                        size: 19,
                                        color: entry.destructive
                                            ? colors.error
                                            : entry.selected
                                                ? colors.primary
                                                : colors.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          entry.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontFamily: 'PlusJakartaSans',
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w500,
                                            color: entry.destructive
                                                ? colors.error
                                                : colors.onSurface,
                                          ),
                                        ),
                                      ),
                                      if (entry.badge != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colors.primary,
                                            borderRadius: BorderRadius.circular(9),
                                          ),
                                          child: Text(
                                            entry.badge!,
                                            style: TextStyle(
                                              color: colors.onPrimary,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      if (entry.chevron)
                                        NovynIcon(
                                          Icons.chevron_right_rounded,
                                          size: 17,
                                          color: colors.onSurfaceVariant,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            );

            return Stack(
              children: [
                if (highlightedChat != null)
                  Positioned.fromRect(
                    rect: anchorRect,
                    child: IgnorePointer(
                      child: Material(
                        color: colors.surface,
                        elevation: 14,
                        borderRadius: BorderRadius.circular(22),
                        clipBehavior: Clip.antiAlias,
                        child: _ChatCard(
                          preview: highlightedChat,
                          onTap: () {},
                          isFavorite: highlightedChatIsFavorite,
                          isSelected: false,
                          selectionMode: false,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: menuLeft,
                  top: menuTop,
                  width: menuWidth,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: menuHeight),
                    child: menu,
                  ),
                ),
              ],
            );
          },
        );
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: .97, end: 1).animate(curved),
            alignment: highlightedChat == null
                ? Alignment.topRight
                : Alignment.topLeft,
            child: child,
          ),
        );
      },
    );
  }

  Future<void> _showChatOptions(
    ChatPreview chat,
    BuildContext tileContext,
  ) async {
    final settings = context.read<SettingsService>();
    final socket = context.read<SocketService>();
    final isFavorite = settings.favoriteChatIds.contains(chat.chatId);
    final isLocked =
        _lockedChatUsernames.contains(chat.peer.username.trim().toLowerCase());
    final muteTarget =
        chat.isGroup ? chat.peerUid : chat.peer.username;
    final isMuted =
        (socket.notificationsMuted?.call(muteTarget) ?? false) ||
            _mutedChatIds.contains(chat.chatId);

    final action = await _showReferenceMenu(
      anchorContext: tileContext,
      highlightedChat: chat,
      highlightedChatIsFavorite: isFavorite,
      entries: [
        _ChatsMenuEntry.action(
          'pin',
          chat.isPinned ? 'Unpin chat' : 'Pin chat',
          chat.isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          selected: chat.isPinned,
        ),
        _ChatsMenuEntry.action(
          'mute',
          isMuted ? 'Unmute' : 'Mute notifications',
          isMuted
              ? Icons.notifications_active_outlined
              : Icons.notifications_off_outlined,
          selected: isMuted,
        ),
        if (chat.unreadCount > 0)
          const _ChatsMenuEntry.action(
            'read',
            'Mark as read',
            Icons.mark_chat_read_outlined,
          ),
        _ChatsMenuEntry.action(
          'archive',
          chat.isArchived ? 'Unarchive chat' : 'Archive',
          chat.isArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
        ),
        const _ChatsMenuEntry.action(
          'more',
          'More',
          Icons.more_horiz_rounded,
          chevron: true,
        ),
        const _ChatsMenuEntry.divider(),
        _ChatsMenuEntry.action(
          'delete',
          chat.isGroup ? 'Exit group' : 'Delete chat',
          chat.isGroup ? Icons.logout_rounded : Icons.delete_outline_rounded,
          destructive: true,
        ),
      ],
      submenus: {
        'more': [
          const _ChatsMenuEntry.action(
            '__menu_back',
            'Back',
            Icons.chevron_left_rounded,
          ),
          _ChatsMenuEntry.action(
            'favorite',
            isFavorite ? 'Remove favorite' : 'Add to favorites',
            isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
            selected: isFavorite,
          ),
          _ChatsMenuEntry.action(
            'lock',
            isLocked ? 'Unlock chat' : 'Lock chat',
            isLocked ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
            selected: isLocked,
          ),
          const _ChatsMenuEntry.divider(),
          if (!chat.isGroup)
            const _ChatsMenuEntry.action(
              'block',
              'Block user',
              Icons.block_outlined,
              destructive: true,
            ),
          const _ChatsMenuEntry.action(
            'clear',
            'Clear chat',
            Icons.cleaning_services_outlined,
            destructive: true,
          ),
        ],
      },
    );

    if (!mounted || action == null) return;
    await _handleChatMenuAction(action, chat);
  }

  Future<void> _handleChatMenuAction(
    String action,
    ChatPreview chat,
  ) async {
    final settings = context.read<SettingsService>();
    final socket = context.read<SocketService>();

    switch (action) {
      case 'pin':
        await _togglePinChat(chat);
        break;
      case 'favorite':
        await settings.toggleFavoriteChat(chat.chatId);
        break;
      case 'mute':
        final peer = chat.isGroup ? chat.peerUid : chat.peer.username;
        final wasMuted =
            (socket.notificationsMuted?.call(peer) ?? false) ||
                _mutedChatIds.contains(chat.chatId);
        try {
          final result = await socket.setMute(
            peer,
            muted: !wasMuted,
            isGroup: chat.isGroup,
          );
          if (result['ok'] != true) {
            _showNovynAlert(
              result['message']?.toString() ?? 'Could not update notifications.',
            );
            break;
          }
          if (!mounted) return;
          setState(() {
            if (wasMuted) {
              _mutedChatIds.remove(chat.chatId);
            } else {
              _mutedChatIds.add(chat.chatId);
            }
          });
          _showNovynAlert(
            wasMuted ? 'Notifications unmuted' : 'Notifications muted',
          );
        } catch (error) {
          _showNovynAlert('Could not update notifications: $error');
        }
        break;
      case 'read':
        try {
          final result = await socket.markConversationAsRead(
            chat.isGroup ? chat.peer.uid : chat.peer.username,
            isGroup: chat.isGroup,
          );
          if (result['ok'] != true) {
            _showNovynAlert(
              result['message']?.toString() ??
                  'Could not mark this chat as read.',
            );
            break;
          }
          final updated = _chats
              .map((item) => item.chatId == chat.chatId
                  ? item.copyWith(unreadCount: 0)
                  : item)
              .toList();
          setState(() {
            _chats = updated;
            _filtered = _filtered
                .map((item) => item.chatId == chat.chatId
                    ? item.copyWith(unreadCount: 0)
                    : item)
                .toList();
          });
          ChatsScreen.cachedChats = List<ChatPreview>.from(updated);
          ChatsScreen.totalUnread = updated.fold(
            0,
            (total, item) => total + item.unreadCount,
          );
          _showNovynAlert('Chat marked as read');
        } catch (error) {
          _showNovynAlert('Could not mark chat as read: $error');
        }
        break;
      case 'archive':
        await _toggleArchiveChat(chat);
        break;
      case 'lock':
        await _toggleLockedChat(chat);
        break;
      case 'clear':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Clear chat?'),
            content: Text('Messages with ${chat.peer.name} will be cleared.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                ),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Clear'),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) {
          try {
            socket.clearChat(chat.peer.username);
            _showNovynAlert('Chat cleared');
            await _loadChats(silent: true);
          } catch (error) {
            _showNovynAlert(error.toString());
          }
        }
        break;
      case 'delete':
        if (chat.isGroup) {
          _showNovynAlert(
            'Exit group is not yet supported in the mobile client.',
          );
          break;
        }
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Delete chat?'),
            content: Text(
              'Remove this conversation from your chat list? ${chat.peer.name} will remain your friend, and new messages will bring the chat back.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                ),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) {
          await _hideChatLocally(chat);
        }
        break;
      case 'block':
        _showNovynAlert(
          'Blocking is managed from Contacts and Security settings.',
        );
        break;
    }
  }

  String _chatIdentity(ChatPreview chat) {
    final chatId = chat.chatId.trim();
    if (chatId.isNotEmpty) return chatId;
    return '${chat.isGroup ? 'group' : 'dm'}:${chat.peerUid.trim()}';
  }

  Widget _buildChatGroupSliver(List<ChatPreview> chats) {
    if (chats.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    final cardColor = NovynTheme.cardBg(context);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final isFirst = index == 0;
            final isLast = index == chats.length - 1;
            final borderRadius = BorderRadius.only(
              topLeft: isFirst ? const Radius.circular(30) : Radius.zero,
              topRight: isFirst ? const Radius.circular(30) : Radius.zero,
              bottomLeft: isLast ? const Radius.circular(30) : Radius.zero,
              bottomRight: isLast ? const Radius.circular(30) : Radius.zero,
            );

            final card = RepaintBoundary(
              key: ValueKey<String>('chat-${_chatIdentity(chats[index])}'),
              child: Material(
                color: cardColor,
                elevation: 0,
                shadowColor: Colors.black.withValues(alpha: .08),
                borderRadius: borderRadius,
                clipBehavior: Clip.antiAlias,
                child: _buildChatCard(chats[index]),
              ),
            );

            return card;
          },
          childCount: chats.length,
          findChildIndexCallback: (key) {
            if (key is! ValueKey<String>) return null;
            final index = chats.indexWhere(
              (chat) => 'chat-${_chatIdentity(chat)}' == key.value,
            );
            return index < 0 ? null : index;
          },
          addAutomaticKeepAlives: false,
          addRepaintBoundaries: false,
        ),
      ),
    );
  }

  Widget _buildChatCard(ChatPreview preview) {
    final selected = _selectedChatIds.contains(preview.chatId);
    return _ChatCard(
      preview: preview,
      isFavorite: context.watch<SettingsService>().favoriteChatIds.contains(preview.chatId),
      isSelected: selected,
      selectionMode: _selectionMode,
      onOptions: _selectionMode ? null : (tileContext) => _showChatOptions(preview, tileContext),
      onTap: () {
        if (_selectionMode) {
          _toggleChatSelection(preview);
        } else {
          _openChat(preview);
        }
      },
    );
  }

  Widget _buildList() {
    return RefreshIndicator(
      color: Theme.of(context).colorScheme.primary,
      onRefresh: _loadChats,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        itemCount: _filtered.length,
        // Keep stateful row descendants attached to the same conversation when
        // filters or fresh snapshots reorder the list.
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final index = _filtered.indexWhere(
            (chat) => 'chat-${_chatIdentity(chat)}' == key.value,
          );
          return index < 0 ? null : index;
        },
        // Performance: Fixed height allows Flutter to skip layout calculations
        itemExtent: 86,
        itemBuilder: (context, i) {
          // Pre-load top chats in background (WhatsApp-style optimization)
          if (i == 0 && !_topChatsPreloadStarted) {
            _topChatsPreloadStarted = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) unawaited(_preloadTopChats());
            });
          }

          return RepaintBoundary(
            key: ValueKey<String>('chat-${_chatIdentity(_filtered[i])}'),
            child: _ChatCard(
              preview: _filtered[i],
              isSelected: _selectedChatIds.contains(_filtered[i].chatId),
              selectionMode: _selectionMode,
              onOptions: _selectionMode ? null : (tileContext) => _showChatOptions(_filtered[i], tileContext),
              onTap: () {
                if (_selectionMode) {
                  _toggleChatSelection(_filtered[i]);
                } else {
                  _openChat(_filtered[i]);
                }
              },
            ),
          );
        },
      ),
    );
  }

  // Pre-load top 3 chats for instant opening (WhatsApp optimization)
  Future<void> _preloadTopChats() async {
    final chatIds = _filtered.take(3).map((chat) => chat.chatId).toList();
    for (final chatId in chatIds) {
      if (!mounted) return;
      await HybridDbService.getMessages(chatId, limit: 20);
    }
  }

  Widget _buildEmpty() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_showingArchivedChats) {
      return const NovynEmptyState(
        icon: Icons.archive_outlined,
        title: 'No archived chats',
        description: 'Chats you archive will appear here.',
      );
    }
    if (_showingLockedChats) {
      return const NovynEmptyState(
        icon: Icons.lock_outline_rounded,
        title: 'No locked chats',
        description: 'Lock a conversation from its chat menu to keep it protected.',
      );
    }
    if (_selectionMode) {
      return const NovynEmptyState(
        icon: Icons.check_box_outlined,
        title: 'No chats to select',
        description: 'There are no conversations in this view.',
      );
    }
    if (_chatFilter == 'unread') {
      return const NovynEmptyState(
        icon: Icons.mark_chat_read_outlined,
        title: 'No unread chats',
        description: 'You are all caught up.',
      );
    }
    if (_chatFilter == 'groups') {
      return const NovynEmptyState(
        icon: Icons.groups_outlined,
        title: 'No group chats',
        description: 'Your group conversations will appear here.',
      );
    }
    if (_search.trim().isNotEmpty) {
      return NovynEmptyState(
        icon: Icons.search_off_rounded,
        title: 'No chats found',
        description: 'No conversations match "${_search.trim()}".',
      );
    }

    final emptyHero = NovynEmptyState(
      illustration: NovynEmptyIllustrations.speechBubblesDots(isDark: isDark),
      title: 'No chats yet',
      description: 'Start a conversation and your chats will appear here',
      buttonLabel: 'Start a chat',
      buttonIcon: Icons.edit_outlined,
      onButtonTap: _openBuddyPicker,
    );
    return emptyHero;
  }


}

class _ChatsAmbientBackground extends StatelessWidget {
  const _ChatsAmbientBackground();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: CustomPaint(
        painter: _ChatsAmbientPainter(
          primary: scheme.primary,
          secondary: scheme.tertiary,
          isDark: isDark,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _ChatsAmbientPainter extends CustomPainter {
  final Color primary;
  final Color secondary;
  final bool isDark;

  const _ChatsAmbientPainter({
    required this.primary,
    required this.secondary,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Crisp, low-opacity accent shapes keep the wallpaper decorative
    // without applying any blur or soft-focus filter.
    void drawBubble({
      required Offset center,
      required double radius,
      required Color color,
      required double opacity,
    }) {
      final paint = Paint()
        ..color = color.withValues(alpha: opacity * .32)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(center, radius, paint);
    }

    final width = size.width;
    final height = size.height;
    drawBubble(
      center: Offset(-width * .13, -height * .10),
      radius: width * .62,
      color: primary,
      opacity: isDark ? .15 : .22,
    );
    drawBubble(
      center: Offset(-width * .04, height * .89),
      radius: width * .48,
      color: primary,
      opacity: isDark ? .12 : .19,
    );
    drawBubble(
      center: Offset(width * 1.02, height * .60),
      radius: width * .30,
      color: secondary,
      opacity: isDark ? .10 : .17,
    );
  }

  @override
  bool shouldRepaint(covariant _ChatsAmbientPainter oldDelegate) =>
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary ||
      oldDelegate.isDark != isDark;
}

class _ChatsMenuEntry {
  final String value;
  final String label;
  final IconData? icon;
  final bool divider;
  final bool destructive;
  final bool selected;
  final bool chevron;
  final String? badge;

  const _ChatsMenuEntry.action(
    this.value,
    this.label,
    this.icon, {
    this.destructive = false,
    this.selected = false,
    this.chevron = false,
    this.badge,
  }) : divider = false;

  const _ChatsMenuEntry.divider()
      : value = '',
        label = '',
        icon = null,
        divider = true,
        destructive = false,
        selected = false,
        chevron = false,
        badge = null;
}

class _ChatSummaryTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color tint;
  final bool selected;
  final VoidCallback onTap;

  const _ChatSummaryTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.selected,
    required this.tint,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final outline = selected ? tint.withValues(alpha: 0.75) : colors.outlineVariant;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? tint.withValues(alpha: 0.10) : NovynTheme.cardBg(context),
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: outline, width: selected ? 1.4 : 1),
          ),
          child: Row(children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: tint.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(10),
              ),
              child: NovynIcon(icon, color: tint, size: 17),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(value, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.05)),
                  const SizedBox(height: 3),
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: NovynText.body(10, color: NovynColors.textMuted)),
                ],
              ),
            ),
            if (selected) NovynIcon(Icons.check_circle_rounded, color: tint, size: 15),
          ]),
        ),
      ),
    );
  }
}


class _ChatCard extends StatelessWidget {
  final ChatPreview preview;
  final VoidCallback onTap;
  final bool isFavorite;
  final bool isSelected;
  final bool selectionMode;
  final ValueChanged<BuildContext>? onOptions;

  const _ChatCard({
    required this.preview,
    required this.onTap,
    this.isFavorite = false,
    this.isSelected = false,
    this.selectionMode = false,
    this.onOptions,
  });

  // Person avatars use the shared A–Z initial palette from UserAvatar.
  // Group tiles keep their own group-colour identity; person initials use
  // the shared A–Z palette inside UserAvatar.
  static const List<Color> _groupAvatarPalette = [
    Color(0xFF6D4CF5),
    Color(0xFFC03F72),
    Color(0xFF287A70),
    Color(0xFFB85A0A),
    Color(0xFF2865E8),
    Color(0xFF8054C9),
  ];

  Color _groupAvatarColor() {
    final value = preview.peer.username.isNotEmpty
        ? preview.peer.username
        : preview.peer.name;
    final index = value.codeUnits.fold<int>(0, (sum, unit) => sum + unit) %
        _groupAvatarPalette.length;
    return _groupAvatarPalette[index];
  }

  Widget _buildAvatar(BuildContext context) {
    final color = _groupAvatarColor();
    final Widget avatar;
    if (!preview.isGroup || preview.peer.photoUrl.isNotEmpty) {
      final displayName = preview.peer.name.trim().isNotEmpty
          ? preview.peer.name.trim()
          : preview.peer.username.trim();
      avatar = UserAvatar(
        key: ValueKey<String>(
          'chat-avatar-${preview.chatId.isNotEmpty ? preview.chatId : preview.peerUid}',
        ),
        name: displayName,
        photoUrl: preview.peer.photoUrl.trim(),
        radius: 26,
        showOnlineIndicator: false,
        isOnline: preview.peer.isOnline,
        presence: preview.peer.status,
      );
    } else {
      avatar = Container(
        width: 52,
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
        ),
        child: const NovynIcon(Icons.groups_rounded, color: Colors.white, size: 27),
      );
    }

    // Chat entry uses a page-level zoom/fade transition; keep this avatar static
    // so a shared-element morph does not compete with the route animation.
    return avatar;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasUnread = preview.unreadCount > 0;
    final typingKey = (preview.isGroup ? preview.peerUid : preview.peer.username)
        .trim()
        .toLowerCase();
    final typingUsers = typingKey.isNotEmpty
        ? context.select<SocketService, String>(
            (service) => service.typingUsersSignature(typingKey),
          )
        : '';
    final isTyping = typingUsers.isNotEmpty;
    final typingNames = isTyping ? typingUsers.split('\u0000') : const <String>[];
    final typingPreview = !preview.isGroup
        ? 'Typing…'
        : typingNames.length == 1
            ? '${typingNames.first} is typing…'
            : typingNames.length == 2
                ? '${typingNames[0]} and ${typingNames[1]} are typing…'
                : '${typingNames.first} and ${typingNames.length - 1} others are typing…';
    final titleColor = colors.onSurface;
    final metaColor = colors.onSurfaceVariant;
    // Auth is restored before the live socket identity is guaranteed. Use the
    // signed-in account for outgoing receipts so cached delivery hearts are
    // present on the first painted frame instead of appearing after connect.
    final currentUsername = context.select<AuthService, String>(
      (service) => service.user?.username.trim().toLowerCase() ?? '',
    );
    final livePresence = context.select<
        SocketService,
        ({bool isOnline, String status})
    >((service) {
      final hasCurrentSnapshot = currentUsername.isNotEmpty &&
          service.isAuthenticated &&
          service.hasLoadedConversations &&
          service.myUsername?.trim().toLowerCase() == currentUsername;
      if (!hasCurrentSnapshot) {
        return (isOnline: false, status: 'offline');
      }
      for (final conversation in service.conversations) {
        if (conversation.chatId == preview.chatId ||
            conversation.peerUid == preview.peerUid) {
          return (
            isOnline: conversation.peer.isOnline,
            status: conversation.peer.status,
          );
        }
      }
      return (isOnline: false, status: 'offline');
    });
    final showOutgoingReceipt = !isTyping &&
        !preview.isGroup &&
        preview.lastMessageId.isNotEmpty &&
        currentUsername.isNotEmpty &&
        preview.lastMessageFrom.trim().toLowerCase() == currentUsername;
    final receiptStatus = preview.lastMessageStatus.isEmpty
        ? 'sent'
        : preview.lastMessageStatus;

    return InkWell(
      onTap: () {
        HapticService.vibrate(
          NovynHapticType.light,
          category: HapticCategory.chat,
        );
        onTap();
      },
      onLongPress: onOptions == null ? null : () => onOptions!(context),
      child: Padding(
        padding: const EdgeInsets.only(left: 10, right: 16, top: 12, bottom: 12),
        child: Row(
          children: [
            if (selectionMode) ...[
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 23,
                height: 23,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: isSelected ? colors.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: isSelected ? colors.primary : colors.outlineVariant,
                    width: 1.5,
                  ),
                ),
                child: isSelected
                    ? NovynIcon(Icons.check_rounded, color: colors.onPrimary, size: 17)
                    : null,
              ),
            ],
            if (!preview.isGroup)
              PresenceIndicatorBar(
                // Persisted preview presence is only last-known state. Keep
                // it neutral until this session has a complete server snapshot.
                isOnline: livePresence.isOnline,
                status: livePresence.status,
                margin: const EdgeInsets.only(right: 10),
              )
            else
              const SizedBox(width: 13.5),
            _buildAvatar(context),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          preview.peer.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 16.5,
                            fontWeight: hasUnread ? FontWeight.w700 : FontWeight.w500,
                            letterSpacing: -.25,
                            color: titleColor,
                          ),
                        ),
                      ),
                      if (preview.isPinned) ...[
                        const SizedBox(width: 5),
                        NovynIcon(
                          Icons.push_pin_rounded,
                          size: 14,
                          color: colors.primary,
                        ),
                      ],
                      if (isFavorite) ...[
                        const SizedBox(width: 5),
                        const NovynIcon(
                          Icons.star_rounded,
                          size: 14,
                          color: Color(0xFFFFB300),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      if (showOutgoingReceipt) ...[
                        MessageStatusIndicator(
                          status: receiptStatus,
                          color: metaColor,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          isTyping
                              ? typingPreview
                              : preview.lastMessage.isEmpty
                                  ? 'Tap to chat'
                                  : preview.lastMessage,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 14,
                            color: isTyping
                                ? colors.primary
                                : hasUnread
                                    ? titleColor
                                    : metaColor,
                            fontWeight: isTyping ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 64,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Show the activity date whenever a real message timestamp
                  // exists, even if an older encrypted/cache row has no preview text.
                  if (preview.lastTime.year > 2000)
                    Text(
                      _formatTime(
                        preview.lastTime,
                        context.watch<SettingsService>().timeFormat,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 12.5,
                        fontWeight: hasUnread ? FontWeight.w500 : FontWeight.w400,
                        color: hasUnread ? colors.primary : metaColor,
                      ),
                    ),
                  if (hasUnread) ...[
                    const SizedBox(height: 7),
                    Container(
                      width: 23,
                      height: 23,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        preview.unreadCount > 99
                            ? '99+'
                            : '${preview.unreadCount}',
                        style: const TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Helper Widgets ──────────────────────────────────────────────────────────

class _HeaderAction extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool active;

  const _HeaderAction(
      {required this.icon, required this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: active
              ? const Color(0xFF00C97A).withValues(alpha: 0.12)
              : onSurface.withValues(alpha: isDark ? 0.06 : 0.04),
          shape: BoxShape.circle,
          border: Border.all(
            color: active
                ? const Color(0xFF00C97A).withValues(alpha: 0.2)
                : onSurface.withValues(alpha: isDark ? 0.08 : 0.06),
          ),
        ),
        child: NovynIcon(
          icon,
          size: 18,
          color: active
              ? const Color(0xFF00C97A)
              : onSurface.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

class _StoryCard extends StatelessWidget {
  final String name;
  final UserModel peer;
  final VoidCallback? onTap;

  const _StoryCard({
    required this.name,
    required this.peer,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final labelColor = Theme.of(context).colorScheme.onSurface;
    return GestureDetector(
      onTap: () {
        HapticService.vibrate(NovynHapticType.light, category: HapticCategory.chat);
        onTap?.call();
      },
      child: SizedBox(
        width: 66,
        child: Column(
          children: [
            UserAvatar(
              name: peer.name,
              photoUrl: peer.photoUrl,
              radius: 27,
              showOnlineIndicator: true,
              isOnline: peer.isOnline,
              presence: peer.status,
            ),
            const SizedBox(height: 7),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: labelColor.withValues(alpha: .88),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatTime(DateTime timestamp, String format) {
  final dt = timestamp.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final messageDay = DateTime(dt.year, dt.month, dt.day);
  final dayDifference = today.difference(messageDay).inDays;

  String clock() {
    final minute = dt.minute.toString().padLeft(2, '0');
    if (format == '24h') {
      return '${dt.hour.toString().padLeft(2, '0')}:$minute';
    }
    final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final period = dt.hour < 12 ? 'AM' : 'PM';
    return '$hour:$minute $period';
  }

  if (dayDifference == 0) return clock();
  if (dayDifference == 1) return 'Yesterday';
  if (dayDifference >= 2 && dayDifference < 7) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[dt.weekday - 1];
  }
  return '${dt.day}/${dt.month}/${dt.year.toString().substring(2)}';
}
