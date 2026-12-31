import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:provider/provider.dart';
import '../theme/novyn_theme.dart';
import 'chats/chats_screen.dart';
import 'calls/calls_screen.dart';
import 'auth/auth_screen.dart';
import 'people/received_friend_requests_screen.dart';
import 'games/home/games_screen.dart';
import 'profile/profile_screen.dart';
import '../services/auth_service.dart';
import '../services/socket_service.dart';
import '../services/notification_service.dart';
import '../services/api_service.dart';
import '../services/friend_service.dart';
import '../widgets/novyn_dock.dart';
import '../widgets/profile_avatar_with_orbit.dart';
import '../widgets/novyn_morph_header.dart';
import '../widgets/novyn_page_route.dart';
import '../services/settings_service.dart';
import '../services/app_update_service.dart';
import '../services/backup_automation_service.dart';
import '../services/profile_deep_link_service.dart';
import '../utils/main_tab_swipe.dart';
import '../services/incoming_share_service.dart';
import '../widgets/share_recipient_picker.dart';
import 'profile/public_profile_screen.dart';
import 'profile/settings/about_novyn_screen.dart';

// Inactive tabs remain mounted without subscribing to the transition
// controller, so they do not trigger rebuilds on every animation frame.
class _NeverNotifyListenable implements Listenable {
  const _NeverNotifyListenable();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

const Listenable _neverNotifyListenable = _NeverNotifyListenable();

class MainScreen extends StatefulWidget {
  const MainScreen({
    super.key,
    this.managePresence = true,
    this.onCallHostExit,
  });
  final bool managePresence;
  final VoidCallback? onCallHostExit;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  int _selectedIndex = 0;
  int _previousSelectedIndex = -1;
  int _tabTransitionDirection = 1;
  late final AnimationController _tabTransitionController;
  late final AnimationController _edgeStretchController;
  double _horizontalDragDistance = 0;
  int? _dockSwipePointer;
  int? _dockSwipeStartTab;
  double _dockSwipeDistance = 0;
  bool _rawDockSwipeConsumed = false;
  AuthService? _authService;
  String? _activeUsername;
  bool _redirectingForInvalidSession = false;
  Timer? _updateCheckTimer;
  DateTime? _lastUpdateCheck;
  StreamSubscription<String>? _profileLinkSubscription;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  bool _networkWasUnavailable = false;
  bool _networkRecoveryInProgress = false;
  bool _forceSocketRecoveryPending = false;
  IncomingShareService? _incomingShareService;
  SettingsService? _shareSettingsService;
  bool _sharePickerVisible = false;
  bool _settingsOpen = false;
  VoidCallback? _settingsLogout;
  final TextEditingController _settingsSearchController = TextEditingController();
  String _settingsSearchQuery = '';
  String _headerChatFilter = 'all';
  final GlobalKey<ChatsScreenState> _chatsScreenKey = GlobalKey<ChatsScreenState>();
  final GlobalKey<GamesScreenState> _gamesScreenKey = GlobalKey<GamesScreenState>();
  final GlobalKey<CallsScreenState> _callsScreenKey = GlobalKey<CallsScreenState>();
  final GlobalKey<ProfileScreenState> _profileScreenKey = GlobalKey<ProfileScreenState>();
  final GlobalKey<ProfileSettingsScreenState> _settingsScreenKey = GlobalKey<ProfileSettingsScreenState>();
  final GlobalKey _morphMoreButtonKey = GlobalKey();
  final ValueNotifier<double> _headerCollapseProgress = ValueNotifier<double>(0);
  final Map<int, double> _tabScrollOffsets = <int, double>{};

  late final List<Widget> _screens;

  @override
  void initState() {
    super.initState();
    _tabTransitionController = AnimationController(
      vsync: this,
      // Keep the transition short and compositor-driven. Flutter schedules
      // frames at the display's active refresh rate (including 90/120 Hz).
      duration: const Duration(milliseconds: 500),
    )..value = 1;
    _edgeStretchController = AnimationController(
      vsync: this,
      lowerBound: 0,
      upperBound: 1,
      value: 0,
      duration: const Duration(milliseconds: 180),
    );
    _tabTransitionController.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          _previousSelectedIndex != -1) {
        setState(() => _previousSelectedIndex = -1);
      }
    });
    _incomingShareService = context.read<IncomingShareService>();
    _incomingShareService!.addListener(_handleIncomingShareChanged);
    _shareSettingsService = context.read<SettingsService>();
    _shareSettingsService!.addListener(_handleShareLockChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showPendingShareIfReady();
    });
    if (widget.managePresence) {
      NotificationService.setSocialNotificationTapHandler((type) {
        if (!mounted) return;
        // Group invitations open Chats. Friend-request alerts now open the
        // dedicated Requests screen from the Chats header.
        _onTabTap(0);
        if (type != 'group_invite') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _openFriendRequests();
          });
        }
      });
      NotificationService.setGroupNotificationTapHandler(() {
        if (mounted) _onTabTap(0);
      });
      NotificationService.setBackupCancelHandler(
        BackupAutomationService.cancelActiveBackup,
      );
      BackupAutomationService.progress.addListener(_handleBackupProgressChanged);
    }
    WidgetsBinding.instance.addObserver(this);
    _connectivitySubscription =
        Connectivity().onConnectivityChanged.listen(_handleConnectivityChanged);
    _profileLinkSubscription = ProfileDeepLinkService.links.listen(_openProfileLink);
    unawaited(ProfileDeepLinkService.initialize().then((_) {
      final pendingLink = ProfileDeepLinkService.takePendingLink();
      if (pendingLink != null) _openProfileLink(pendingLink);
    }));
    NotificationService.setAppUpdateTapHandler(_openAboutNovyn);
    _updateCheckTimer = Timer.periodic(
      AppUpdateService.backgroundCheckFrequency,
      (_) => _runUpdateCheck(force: true),
    );
    // Root navigation: Messages, Games, Calls, and Me. Discover is
    // temporarily removed from the dock.
    _screens = [
      ChatsScreen(key: _chatsScreenKey, useSharedHeader: true),
      GamesScreen(
        key: _gamesScreenKey,
        useSharedHeader: true,
        onMorphMetricsChanged: _refreshMorphHeader,
      ),
      CallsScreen(
        key: _callsScreenKey,
        useSharedHeader: true,
        onMorphMetricsChanged: _refreshMorphHeader,
      ),
      RepaintBoundary(
        child: ProfileScreen(
          key: _profileScreenKey,
          useSharedHeader: true,
          onOpenSettings: _openSettingsInShell,
        ),
      ),
    ];

    // Auth can change without MainScreen being recreated (logout -> login).
    // Reconnect the socket whenever a signed-in identity becomes available.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.managePresence) return;
      _authService = context.read<AuthService>();
      _authService!.addListener(_handleAuthChanged);
      _handleAuthChanged();
    });
  }

  void _handleBackupProgressChanged() {
    final current = BackupAutomationService.progress.value;
    if (current != null) {
      unawaited(NotificationService.showBackupProgress(current));
    }
  }


  void _handleShareLockChanged() {
    if (!mounted || _sharePickerVisible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showPendingShareIfReady();
    });
  }

  void _handleIncomingShareChanged() {
    if (!mounted || _sharePickerVisible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showPendingShareIfReady();
    });
  }

  Future<void> _showPendingShareIfReady() async {
    if (!mounted || _sharePickerVisible) return;
    final auth = _authService ?? context.read<AuthService>();
    if (auth.user?.username.trim().isNotEmpty != true) return;
    final settings = _shareSettingsService ?? context.read<SettingsService>();
    // Never display shared content above the App Lock overlay.
    if (settings.appLockEnabled && settings.isLocked) return;

    final service = _incomingShareService ?? context.read<IncomingShareService>();
    final payload = service.pendingShare;
    if (payload == null) return;

    _sharePickerVisible = true;
    try {
      await showIncomingSharePicker(context, payload);
    } finally {
      if (mounted) {
        await service.clearPendingShare(payload.id);
        _sharePickerVisible = false;
        if (service.pendingShare != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _showPendingShareIfReady();
          });
        }
      }
    }
  }

  void _openProfileLink(String rawLink) {
    final username = ProfileDeepLinkService.usernameFromLink(rawLink);
    if (username == null || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).push<void>(
        NovynPageRoute<void>(
          child: PublicProfileScreen(
            username: username,
            isInvite: ProfileDeepLinkService.isInviteLink(rawLink),
            invitedAt: ProfileDeepLinkService.invitationTimeFromLink(rawLink),
          ),
        ),
      );
    });
  }

  void _openFriendRequests() {
    final username = (_authService ?? context.read<AuthService>())
            .user
            ?.username
            .trim() ??
        '';
    if (username.isEmpty || !mounted) return;
    Navigator.of(context).push<void>(
      NovynPageRoute<void>(
        child: ReceivedFriendRequestsScreen(myUid: username),
      ),
    );
  }

  void _openAboutNovyn(BuildContext hostContext) {
    if (!hostContext.mounted) return;
    unawaited(AppUpdateService.instance.markUpdateNotificationOpened());
    Navigator.of(hostContext).push<void>(
      NovynPageRoute<void>(child: const AboutNovynScreen()),
    );
  }

  Future<void> _runUpdateCheck({bool force = false}) async {
    if (!mounted) return;
    final now = DateTime.now();
    if (!force &&
        _lastUpdateCheck != null &&
        now.difference(_lastUpdateCheck!) < const Duration(minutes: 15)) {
      return;
    }
    _lastUpdateCheck = now;
    try {
      await AppUpdateService.instance.checkForUpdates(notifyIfAvailable: true);
    } catch (error) {
      debugPrint('[NovynUpdates] Foreground check failed: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_runUpdateCheck());
      // Validate/refresh the REST session before reconnecting Socket.IO. The
      // AuthService coalesces this with SessionLifecycleGuard's resume check.
      unawaited(_restoreSessionAndRecover());
    }
  }

  void _handleConnectivityChanged(List<ConnectivityResult> results) {
    final online = results.any((result) => result != ConnectivityResult.none);
    if (!online) {
      _networkWasUnavailable = true;
      return;
    }
    final networkReturned = _networkWasUnavailable;
    _networkWasUnavailable = false;

    // Re-check the daily backup whenever the active transport changes, not
    // only after an offline-to-online transition. The backup service applies
    // the user's Wi-Fi / mobile-data / both policy and its 24-hour guard.
    final auth = _authService ?? context.read<AuthService>();
    final backupUsername = auth.user?.username.trim() ?? '';
    if (backupUsername.isNotEmpty) {
      unawaited(BackupAutomationService.runIfDue(
        username: backupUsername,
        encryption: context.read<SocketService>().encryption,
      ));
    }
    unawaited(_restoreSessionAndRecover(forceSocketReconnect: networkReturned));
  }

  Future<void> _restoreSessionAndRecover({bool forceSocketReconnect = false}) async {
    if (!mounted || !widget.managePresence) return;
    if (_networkRecoveryInProgress) {
      _forceSocketRecoveryPending =
          _forceSocketRecoveryPending || forceSocketReconnect;
      return;
    }
    _networkRecoveryInProgress = true;
    var forceReconnect = forceSocketReconnect;
    try {
      do {
        _forceSocketRecoveryPending = false;
        final auth = _authService ?? context.read<AuthService>();
        // Revalidate/refresh the REST session before rebuilding Socket.IO.
        await auth.restoreSessionOnResume();
        if (!mounted) return;
        final backupUsername = auth.user?.username.trim() ?? '';
        if (backupUsername.isNotEmpty) {
          unawaited(BackupAutomationService.runIfDue(
            username: backupUsername,
            encryption: context.read<SocketService>().encryption,
          ));
        }
        _recoverSocketIfNeeded(forceReconnect: forceReconnect);
        forceReconnect = _forceSocketRecoveryPending;
      } while (mounted && forceReconnect);
    } finally {
      _networkRecoveryInProgress = false;
      if (mounted && _forceSocketRecoveryPending) {
        _forceSocketRecoveryPending = false;
        unawaited(_restoreSessionAndRecover(forceSocketReconnect: true));
      }
    }
  }

  void _recoverSocketIfNeeded({bool forceReconnect = false}) {
    if (!mounted || !widget.managePresence) return;
    final auth = _authService ?? context.read<AuthService>();
    final username = auth.user?.username.trim();
    if (username == null || username.isEmpty) return;

    // Cached identity keeps local data available while offline, but it is not
    // proof of a live backend session. Do not open a socket without an access
    // cookie restored/renewed by AuthService first.
    if (!ApiService.hasAccessSessionCookie) return;

    final socket = context.read<SocketService>();
    final accountId = auth.user?.userId.trim().isNotEmpty == true
        ? auth.user!.userId.trim().toLowerCase()
        : username.toLowerCase();
    final sameAccount =
        socket.myAccountId?.toLowerCase() == accountId &&
        socket.myUsername?.toLowerCase() == username.toLowerCase();
    if (!sameAccount) {
      socket.connect(
        ApiService.baseUrl,
        username,
        accountId: accountId,
      );
      return;
    }

    // Force a replacement only after an actual network transition. For an
    // ordinary resume, let an existing connect/auth handshake finish; calling
    // reconnectWithCurrentSession repeatedly would dispose a healthy in-flight
    // socket handshake and keep the app stuck in "verifying session".
    if (forceReconnect) {
      unawaited(socket.reconnectWithCurrentSession());
    } else if (!socket.isConnected && !socket.isConnecting) {
      socket.connect(
        ApiService.baseUrl,
        username,
        accountId: accountId,
      );
    }
  }

  void _handleAuthChanged() {
    if (!mounted) return;
    final auth = _authService ?? context.read<AuthService>();
    final username = auth.user?.username.trim();
    if (username == null || username.isEmpty) {
      _activeUsername = null;
      if (auth.sessionInvalidated && !_redirectingForInvalidSession) {
        _redirectingForInvalidSession = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final currentAuth = context.read<AuthService>();
          if (!currentAuth.sessionInvalidated || currentAuth.user != null) {
            _redirectingForInvalidSession = false;
            return;
          }
          Navigator.of(context, rootNavigator: true).pushAndRemoveUntil<void>(
            NovynPageRoute<void>(child: const AuthScreen()),
            (route) => false,
          );
        });
      }
      return;
    }
    _redirectingForInvalidSession = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showPendingShareIfReady();
    });
    final socket = context.read<SocketService>();
    final sameAccount =
        _activeUsername?.toLowerCase() == username.toLowerCase();
    if (sameAccount && socket.isConnected && socket.isAuthenticated) {
      context.read<FriendService>().activateAccount(username);
      return;
    }
    // A same-account login can happen while MainScreen remains mounted.
    // Reconnect if its previous socket was disconnected during logout.
    _activeUsername = username;
    auth.setOnline(true);
    // Keep the local account cache available immediately, but do not create a
    // socket handshake until secure cookies have been restored and the REST
    // session check (including any refresh-token rotation) has completed.
    context.read<FriendService>().activateAccount(username);
    socket.onUserStatusChanged = (peerUsername, isOnline) {
      if (!mounted) return;
      context.read<FriendService>().updateCachedStatus(peerUsername, isOnline);
    };
    unawaited(_restoreSessionAndRecover());
    ApiService.ping();

    unawaited(() async {
      await NotificationService.init(context);
      if (!mounted || auth.user?.username.toLowerCase() != username.toLowerCase()) return;
      unawaited(_runUpdateCheck(force: true));
      await NotificationService.saveTokenForUser(username);
    }());

    socket.onCallInvite((data) {
      final callerId =
          data['from']?.toString() ?? data['callerId']?.toString() ?? '';
      if (callerId.isEmpty ||
          callerId.toLowerCase() == username.toLowerCase() ||
          !mounted) {
        return;
      }
      // Foreground calls open the redesigned Flutter call screen directly.
      // Android CallStyle is reserved for background/minimized app states so
      // its full-screen notification cannot overlap the in-app call UI.
      unawaited(
        NotificationService.handleIncomingCallFromSocket(
          Map<String, dynamic>.from(data),
          context,
        ),
      );
    });
  }

  @override
  void dispose() {
    _tabTransitionController.dispose();
    _edgeStretchController.dispose();
    _headerCollapseProgress.dispose();
    _settingsSearchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _profileLinkSubscription?.cancel();
    _incomingShareService?.removeListener(_handleIncomingShareChanged);
    _shareSettingsService?.removeListener(_handleShareLockChanged);
    _connectivitySubscription?.cancel();
    _updateCheckTimer?.cancel();
    NotificationService.setAppUpdateTapHandler(null);
    NotificationService.setSocialNotificationTapHandler(null);
    NotificationService.setGroupNotificationTapHandler(null);
    if (widget.managePresence) {
      BackupAutomationService.progress.removeListener(_handleBackupProgressChanged);
      NotificationService.setBackupCancelHandler(null);
    }
    _authService?.removeListener(_handleAuthChanged);
    if (widget.managePresence && _authService?.user != null) {
      _authService!.setOnline(false);
    }
    try {
      final socket = context.read<SocketService>();
      socket.onCallInviteCallback = null;
      socket.onGroupCallInvitationCallback = null;
      socket.onUserStatusChanged = null;
    } catch (_) {}
    widget.onCallHostExit?.call();
    super.dispose();
  }

  void _setSelectedTab(int index) {
    if (_settingsOpen) _settingsOpen = false;
    if (index == _selectedIndex) {
      if (mounted) setState(() {});
      _syncHeaderCollapseProgress();
      return;
    }
    _edgeStretchController.value = 0;
    _tabTransitionController.duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 500);
    _tabTransitionDirection = index > _selectedIndex ? 1 : -1;
    setState(() {
      _previousSelectedIndex = _selectedIndex;
      _selectedIndex = index;
    });
    _tabTransitionController.forward(from: 0);
    _syncHeaderCollapseProgress();
  }

  void _onTabTap(int index) {
    if (_settingsOpen && index == _selectedIndex) {
      _closeSettingsInShell();
      return;
    }
    _setSelectedTab(index);
  }

  void _returnFromMe() {
    if (_settingsOpen) {
      _closeSettingsInShell();
      return;
    }
    _setSelectedTab(0);
  }

  void _refreshMorphHeader() {
    if (mounted) setState(() {});
  }

  void _setMorphChatFilter(String value) {
    _chatsScreenKey.currentState?.setMorphFilter(value);
    if (_headerChatFilter != value && mounted) {
      setState(() => _headerChatFilter = value);
    }
  }

  void _handleSettingsSearchChanged(String value) {
    if (_settingsSearchQuery != value && mounted) {
      setState(() => _settingsSearchQuery = value);
    }
    _settingsScreenKey.currentState?.setExternalSearch(value);
  }

  void _openSettingsInShell(VoidCallback onLogout) {
    if (!mounted) return;
    _settingsLogout = onLogout;
    _settingsSearchQuery = '';
    _settingsSearchController.clear();
    _settingsOpen = true;
    _tabScrollOffsets[4] = 0;
    _headerCollapseProgress.value = 0;
    setState(() {});
  }

  void _closeSettingsInShell() {
    if (!_settingsOpen) return;
    _settingsSearchController.clear();
    setState(() {
      _settingsSearchQuery = '';
      _settingsOpen = false;
      _settingsLogout = null;
    });
    _syncHeaderCollapseProgress();
  }

  void _syncHeaderCollapseProgress() {
    final pageIndex = _settingsOpen ? 4 : _selectedIndex;
    final verticalScale = (MediaQuery.sizeOf(context).height / 800).clamp(.78, 1.0).toDouble();
    final divisor = switch (pageIndex) {
      4 => 100.0 * verticalScale,
      3 => 145.0 * verticalScale,
      0 => 192.0 * verticalScale,
      _ => 132.0 * verticalScale,
    };
    _headerCollapseProgress.value =
        ((_tabScrollOffsets[pageIndex] ?? 0) / divisor).clamp(0.0, 1.0).toDouble();
  }

  bool _handleMainScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical || notification.depth != 0) {
      return false;
    }
    final pageIndex = _settingsOpen ? 4 : _selectedIndex;
    final offset = math.max(0.0, notification.metrics.pixels).toDouble();
    _tabScrollOffsets[pageIndex] = offset;
    final verticalScale = (MediaQuery.sizeOf(context).height / 800).clamp(.78, 1.0).toDouble();
    final divisor = switch (pageIndex) {
      4 => 100.0 * verticalScale,
      3 => 145.0 * verticalScale,
      0 => 192.0 * verticalScale,
      _ => 132.0 * verticalScale,
    };
    final progress = (offset / divisor).clamp(0.0, 1.0).toDouble();
    if ((_headerCollapseProgress.value - progress).abs() > .001) {
      _headerCollapseProgress.value = progress;
    }
    return false;
  }

  void _toggleMorphSearch() {
    switch (_selectedIndex) {
      case 0:
        _chatsScreenKey.currentState?.toggleMorphSearch();
        break;
      case 1:
        _gamesScreenKey.currentState?.toggleMorphSearch();
        break;
      case 2:
        _callsScreenKey.currentState?.toggleMorphSearch();
        break;
    }
  }

  void _openMorphMore() {
    switch (_selectedIndex) {
      case 0:
        final anchor = _morphMoreButtonKey.currentContext;
        if (anchor != null) _chatsScreenKey.currentState?.openMorphMore(anchor);
        break;
      case 1:
        _gamesScreenKey.currentState?.openMorphMore();
        break;
      case 2:
        _callsScreenKey.currentState?.openMorphMore();
        break;
    }
  }

  Widget _buildMorphHeader(BuildContext context) {
    final page = _settingsOpen
        ? NovynMorphPage.settings
        : switch (_selectedIndex) {
            0 => NovynMorphPage.chats,
            1 => NovynMorphPage.games,
            2 => NovynMorphPage.calls,
            _ => NovynMorphPage.profile,
          };
    final user = context.watch<AuthService>().user;
    final profileName = user?.displayName.trim().isNotEmpty == true
        ? user!.displayName.trim()
        : (user?.username.trim().isNotEmpty == true ? user!.username : 'Profile');
    final profileUsername = user?.username.trim() ?? '';
    final verticalScale = (MediaQuery.sizeOf(context).height / 800).clamp(.78, 1.0).toDouble();
    return ValueListenableBuilder<double>(
      valueListenable: _headerCollapseProgress,
      builder: (context, progress, _) => NovynMorphHeader(
        page: page,
        topInset: MediaQuery.paddingOf(context).top,
        verticalScale: verticalScale,
        collapseProgress: progress,
        moreButtonKey: _morphMoreButtonKey,
        onSearch: _settingsOpen ? null : _toggleMorphSearch,
        onMore: _settingsOpen ? null : _openMorphMore,
        onBack: _closeSettingsInShell,
        filter: _headerChatFilter,
        onFilterChanged: _setMorphChatFilter,
        wins: _gamesScreenKey.currentState?.morphWins ?? '—',
        winRate: _gamesScreenKey.currentState?.morphWinRate ?? '—',
        bestStreak: _gamesScreenKey.currentState?.morphBestStreak ?? '—',
        quickCallCount: _callsScreenKey.currentState?.morphQuickCallCount ?? 0,
        quickCallItems: _callsScreenKey.currentState?.buildMorphQuickCallItems() ?? const <Widget>[],
        onQuickCall: () => _callsScreenKey.currentState?.openMorphQuickCall(),
        onQuickCallEdit: () => _callsScreenKey.currentState?.openMorphQuickCallPicker(),
        profileAvatar: ProfileAvatarWithOrbit(
          photoUrl: user?.photoUrl ?? '',
          displayName: profileName,
          status: user?.presenceMode ?? 'online',
          // Keep the previous 82dp portrait size. The surrounding orbit is
          // rendered separately, so the photo itself stays compact.
          avatarSize: 82 * verticalScale,
          showGlow: false,
          showCometGlow: false,
        ),
        profileName: profileName,
        profileUsername: profileUsername,
        onProfileEdit: () => _profileScreenKey.currentState?.beginMorphEdit(),
        onProfileQr: () => _profileScreenKey.currentState?.showMorphQr(),
        onProfileAvatarTap: () => _profileScreenKey.currentState?.scrollToMorphTop(),
        onProfileSettings: () => _profileScreenKey.currentState?.openMorphSettings(),
        settingsSearchController: _settingsSearchController,
        settingsSearchQuery: _settingsSearchQuery,
        onSettingsSearchChanged: _handleSettingsSearchChanged,
      ),
    );
  }

  void _onMainSwipeStart(DragStartDetails details) {
    _horizontalDragDistance = 0;
    if (_selectedIndex == 0) _edgeStretchController.value = 0;
  }

  void _onMainSwipeUpdate(DragUpdateDetails details) {
    _horizontalDragDistance += details.delta.dx;
    // Chats is the first dock destination. Pulling right has nowhere to go,
    // so stretch this edge in place instead of attempting another tab change.
    if (_selectedIndex == 0 && _horizontalDragDistance > 0) {
      _edgeStretchController.value =
          (_horizontalDragDistance / 300).clamp(0.0, 1.0).toDouble();
    }
  }

  void _onMainSwipeEnd(DragEndDetails details) {
    final distance = _horizontalDragDistance;
    final velocity = details.primaryVelocity ?? 0;
    _horizontalDragDistance = 0;

    // Calls has nested Slidable gestures, so its pointer is handled separately
    // below to avoid a second tab change from the parent GestureDetector.
    if (_rawDockSwipeConsumed) {
      _rawDockSwipeConsumed = false;
      return;
    }
    if (_selectedIndex == 0 && (distance > 0 || velocity > 350)) {
      _edgeStretchController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutBack,
      );
      return;
    }
    // Me is the final dock destination. A left swipe at this edge
    // stays in place; a right swipe returns to Calls.
    if (_selectedIndex == 3 && (distance < 0 || velocity < -350)) {
      _edgeStretchController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutBack,
      );
      return;
    }

    final nextIndex = mainTabIndexAfterHorizontalSwipe(
      currentIndex: _selectedIndex,
      horizontalDistance: distance,
      horizontalVelocity: velocity,
    );
    if (nextIndex != _selectedIndex) _setSelectedTab(nextIndex);
  }

  // Calls contains nested Slidable rows. Track its raw pointer sequence so a
  // horizontal swipe changes tabs once without fighting the row gesture.
  void _onDockPointerDown(PointerDownEvent event) {
    _rawDockSwipeConsumed = false;
    if (_selectedIndex != 2 || _dockSwipePointer != null) {
      _dockSwipePointer = null;
      _dockSwipeStartTab = null;
      _dockSwipeDistance = 0;
      return;
    }

    _dockSwipePointer = event.pointer;
    _dockSwipeStartTab = 2;
    _dockSwipeDistance = 0;
    _edgeStretchController.value = 0;
    _rawDockSwipeConsumed = true;
  }

  void _onDockPointerMove(PointerMoveEvent event) {
    if (event.pointer != _dockSwipePointer) return;
    _dockSwipeDistance += event.delta.dx;
    // Calls has a nested Slidable list, so its raw pointer is used to move
    // both toward Games (right) and Me (left) without gesture conflicts.
  }

  void _onDockPointerUp(PointerEvent event) {
    if (event.pointer != _dockSwipePointer) return;
    final startTab = _dockSwipeStartTab;
    final distance = _dockSwipeDistance;
    _dockSwipePointer = null;
    _dockSwipeStartTab = null;
    _dockSwipeDistance = 0;

    if (startTab == null || distance.abs() < 60 || _selectedIndex != startTab) {
      _edgeStretchController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
      return;
    }

    final nextIndex = mainTabIndexAfterHorizontalSwipe(
      currentIndex: startTab,
      horizontalDistance: distance,
    );
    if (nextIndex != startTab) {
      _setSelectedTab(nextIndex);
    }
  }

  void _onDockPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _dockSwipePointer) return;
    _dockSwipePointer = null;
    _dockSwipeStartTab = null;
    _dockSwipeDistance = 0;
    _rawDockSwipeConsumed = false;
    _edgeStretchController.animateTo(
      0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final socket = context.read<SocketService>();
    // The Scaffold resizes its body above the keyboard. Keep the floating dock
    // out of that resized area while typing instead of letting it ride above it.
    final rootViewInsets = MediaQuery.viewInsetsOf(context);
    final keyboardVisible = rootViewInsets.bottom > 0;
    // Me is a focused destination; keep its content unobstructed by the
    // floating dock. Restore the dock when navigating back to any main tab.
    final dockHidden = keyboardVisible;

    return PopScope(
      // Let Android close the app only from the Chats tab. From every other
      // main tab, the first Back press returns to Chats instead.
      canPop: _selectedIndex == 0 && !_settingsOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || !mounted) return;
        if (_settingsOpen) {
          _closeSettingsInShell();
          return;
        }
        if (_selectedIndex == 3) {
          _returnFromMe();
          return;
        }
        if (_selectedIndex == 0) return;
        _setSelectedTab(0);
      },
      child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Column(
            children: [
              Expanded(
                child: Listener(
                  onPointerDown: _onDockPointerDown,
                  onPointerMove: _onDockPointerMove,
                  onPointerUp: _onDockPointerUp,
                  onPointerCancel: _onDockPointerCancel,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _handleMainScrollNotification,
                    child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragStart: _onMainSwipeStart,
                    onHorizontalDragUpdate: _onMainSwipeUpdate,
                    onHorizontalDragEnd: _onMainSwipeEnd,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Keep every tab mounted, but only the incoming and
                        // outgoing tabs subscribe to animation frame updates.
                        for (final index in <int>[
                          if (_previousSelectedIndex >= 0 &&
                              _previousSelectedIndex != _selectedIndex)
                            _previousSelectedIndex,
                          _selectedIndex,
                          for (var i = 0; i < _screens.length; i++)
                            if (i != _selectedIndex &&
                                i != _previousSelectedIndex)
                              i,
                        ])
                          Positioned.fill(
                            key: ValueKey<String>('main-tab-$index'),
                            child: AnimatedBuilder(
                              animation: (index == _selectedIndex ||
                                      index == _previousSelectedIndex)
                                  ? Listenable.merge([
                                      _tabTransitionController,
                                      _edgeStretchController,
                                    ])
                                  : _neverNotifyListenable,
                              // The screen subtree is not rebuilt on animation
                              // ticks; Flutter only composites this cached layer.
                              child: RepaintBoundary(
                                child: index == 0
                                    ? MediaQuery(
                                        data: MediaQuery.of(context).copyWith(
                                          viewInsets: rootViewInsets,
                                        ),
                                        child: _screens[index],
                                      )
                                    : _screens[index],
                              ),
                              builder: (context, child) {
                                final isSelected = index == _selectedIndex;
                                final isOutgoing =
                                    index == _previousSelectedIndex && !isSelected;
                                final isTransitionTab = isSelected || isOutgoing;
                                final isAnimating =
                                    _previousSelectedIndex >= 0 && isTransitionTab;
                                final transitionProgress = isAnimating
                                    ? _tabTransitionController.value
                                    : 1.0;

                                // Fade the outgoing tab away before fading
                                // the incoming tab in. Keeping the handoff
                                // sequential avoids two full screens blending
                                // over one another on lower-powered devices.
                                const handoff = .28;
                                final outgoingPhase = isAnimating &&
                                    transitionProgress < handoff;
                                final shouldPaint = isSelected
                                    ? !outgoingPhase
                                    : isOutgoing && outgoingPhase;

                                var opacity = 1.0;
                                var scale = 1.0;
                                var horizontalOffset = 0.0;
                                if (isAnimating && shouldPaint) {
                                  if (isOutgoing) {
                                    final outgoingProgress =
                                        (transitionProgress / handoff)
                                            .clamp(0.0, 1.0)
                                            .toDouble();
                                    final eased = Curves.easeOutCubic.transform(
                                      outgoingProgress,
                                    );
                                    opacity = 1.0 - eased;
                                    scale = 1.0 - (.004 * eased);
                                    horizontalOffset =
                                        -_tabTransitionDirection * 48.0 * eased;
                                  } else {
                                    final incomingProgress =
                                        ((transitionProgress - handoff) /
                                                (1.0 - handoff))
                                            .clamp(0.0, 1.0)
                                            .toDouble();
                                    final eased = Curves.easeOutCubic.transform(
                                      incomingProgress,
                                    );
                                    opacity = eased;
                                    scale = .992 + (.008 * eased);
                                    horizontalOffset = _tabTransitionDirection *
                                        48.0 *
                                        (1.0 - eased);
                                  }
                                }

                                return Offstage(
                                  offstage: !shouldPaint,
                                  child: IgnorePointer(
                                    ignoring: !isSelected,
                                    child: ExcludeSemantics(
                                      excluding: !isSelected,
                                      child: TickerMode(
                                        enabled: isSelected,
                                        child: Transform.translate(
                                          offset: Offset(horizontalOffset, 0),
                                          child: Transform.scale(
                                            scale: scale,
                                            alignment: Alignment.center,
                                            child: Opacity(
                                              opacity: opacity,
                                              child: child!,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        if (_settingsOpen)
                          Positioned.fill(
                            child: ProfileSettingsScreen(
                              key: _settingsScreenKey,
                              logoutLabel: 'Log out',
                              onLogout: _settingsLogout ?? () {},
                              shellHeader: true,
                            ),
                          ),
                      ],
                    ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _buildMorphHeader(context),
          ),
          // Floating Bottom Nav. Hide it while the keyboard is open so it
          // never jumps up and competes with the chat composer.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AnimatedSlide(
              offset: dockHidden ? const Offset(0, 1.15) : Offset.zero,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeInOutCubic,
              child: IgnorePointer(
                ignoring: dockHidden,
                child: AnimatedOpacity(
                  opacity: dockHidden ? 0 : 1,
                  duration: const Duration(milliseconds: 160),
                  child: Selector<SocketService, int>(
                    selector: (_, service) => service.conversations
                        .fold(0, (total, chat) => total + chat.unreadCount),
                    builder: (context, unreadCount, _) => AnimatedBuilder(
                      animation: socket.contacts,
                      builder: (context, _) => AnimatedBuilder(
                        animation: AppUpdateService.instance,
                        builder: (context, _) => Consumer<AuthService>(
                          builder: (context, auth, _) => Consumer<SettingsService>(
                          builder: (context, settings, _) => NovynDock(
                            selectedIndex: _selectedIndex,
                            onSelected: _onTabTap,
                            unreadCount: unreadCount,
                            style: settings.dockStyle,
                            settingsName: auth.user?.displayName ??
                                auth.user?.username ??
                                'Me',
                            settingsPhotoUrl: auth.user?.avatarId ?? '',
                          ),
                        ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
