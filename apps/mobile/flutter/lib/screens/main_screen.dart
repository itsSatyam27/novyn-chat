import 'dart:async';
import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/novyn_theme.dart';
import 'chats/chats_screen.dart';
import 'calls/calls_screen.dart';
import 'auth/auth_screen.dart';
import 'people/received_friend_requests_screen.dart';
import 'people/social_discover_screen.dart';
import 'games/home/games_screen.dart';
import 'profile/profile_screen.dart';
import '../services/auth_service.dart';
import '../services/socket_service.dart';
import '../services/notification_service.dart';
import '../services/api_service.dart';
import '../services/friend_service.dart';
import '../widgets/novyn_dock.dart';
import '../widgets/novyn_page_route.dart';
import '../services/settings_service.dart';
import '../services/app_update_service.dart';
import '../services/backup_automation_service.dart';
import '../services/google_drive_backup_service.dart';
import '../services/chat_backup_service.dart';
import '../services/backup_password_service.dart';
import '../services/profile_deep_link_service.dart';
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
  late final AnimationController _tabTransitionController;
  late final AnimationController _edgeStretchController;
  double _horizontalDragDistance = 0;
  int? _dockSwipePointer;
  int? _dockSwipeStartTab;
  double _dockSwipeDistance = 0;
  bool _rawDockSwipeConsumed = false;
  bool _discoverSubpageOpen = false;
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
  bool _automaticRestorePromptChecking = false;
  String? _automaticRestorePromptShownFor;
  int _settingsReturnIndex = 0;
  final GlobalKey<NavigatorState> _discoverNavigatorKey = GlobalKey<NavigatorState>();

  late final List<Widget> _screens;

  @override
  void initState() {
    super.initState();
    _tabTransitionController = AnimationController(
      vsync: this,
      // Keep the transition short and compositor-driven. Flutter schedules
      // frames at the display's active refresh rate (including 90/120 Hz).
      duration: const Duration(milliseconds: 240),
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
    // Settings stays a root destination, opened from any main-tab header avatar.
    // The bottom dock is reserved for Messages, Discover, Games and Calls.
    _screens = [
      ChatsScreen(onOpenSettings: _openSettingsFromCurrentTab),
      SocialDiscoverScreen(
        navigatorKey: _discoverNavigatorKey,
        onOpenSettings: _openSettingsFromCurrentTab,
        onDiscoverSubpageChanged: _handleDiscoverSubpageChanged,
      ),
      GamesScreen(onOpenSettings: _openSettingsFromCurrentTab),
      CallsScreen(onOpenSettings: _openSettingsFromCurrentTab),
      RepaintBoundary(child: ProfileScreen(onBack: _returnFromSettings)),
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
      if (current.completed) {
        final username =
            (_authService ?? context.read<AuthService>()).user?.username.trim() ?? '';
        if (username.isNotEmpty) _queueAutomaticRestorePrompt(username);
      }
    }
  }


  void _handleShareLockChanged() {
    if (!mounted || _sharePickerVisible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showPendingShareIfReady();
      final username = (_authService ?? context.read<AuthService>())
              .user
              ?.username
              .trim() ??
          '';
      if (username.isNotEmpty) _queueAutomaticRestorePrompt(username);
    });
  }

  void _handleIncomingShareChanged() {
    if (!mounted || _sharePickerVisible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showPendingShareIfReady();
    });
  }

  Future<void> _showPendingShareIfReady() async {
    if (!mounted || _sharePickerVisible || _automaticRestorePromptChecking) return;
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
        } else {
          final username = (_authService ?? context.read<AuthService>())
                  .user
                  ?.username
                  .trim() ??
              '';
          if (username.isNotEmpty) _queueAutomaticRestorePrompt(username);
        }
      }
    }
  }

  void _queueAutomaticRestorePrompt(String username) {
    if (!widget.managePresence || username.trim().isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_checkAutomaticRestorePrompt(username));
    });
  }

  String _automaticRestorePreferenceKey(String username) =>
      'novyn_auto_restore_prompt_' + username.trim().toLowerCase();

  String _backupUpdatedLabel(DateTime? modifiedAt) {
    if (modifiedAt == null) {
      return 'A Novyn backup is available in your connected Google Drive.';
    }
    final date = modifiedAt.toLocal();
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    return 'A Novyn backup updated on ' +
        day +
        '/' +
        month +
        '/' +
        date.year.toString() +
        ' is available in your connected Google Drive.';
  }

  Future<void> _checkAutomaticRestorePrompt(String username) async {
    if (!mounted ||
        !widget.managePresence ||
        _automaticRestorePromptChecking ||
        _sharePickerVisible) {
      return;
    }
    final auth = _authService ?? context.read<AuthService>();
    final activeUsername = auth.user?.username.trim() ?? '';
    if (activeUsername.toLowerCase() != username.trim().toLowerCase()) return;

    final settings = _shareSettingsService ?? context.read<SettingsService>();
    if (settings.appLockEnabled && settings.isLocked) return;
    final progress = BackupAutomationService.progress.value;
    if (BackupAutomationService.isRunning ||
        (progress != null && !progress.completed)) return;

    _automaticRestorePromptChecking = true;
    try {
      // Give the login route, app-lock check and pending share handoff time to
      // settle before presenting another modal.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted || _sharePickerVisible) return;
      final backup = await GoogleDriveBackupService.findAvailableBackup();
      if (backup == null || !mounted || _sharePickerVisible) return;

      final currentUsername = auth.user?.username.trim() ?? '';
      if (currentUsername.toLowerCase() != username.trim().toLowerCase()) return;
      final currentSettings = _shareSettingsService ?? settings;
      if (currentSettings.appLockEnabled && currentSettings.isLocked) return;

      final prefs = await SharedPreferences.getInstance();
      if (!mounted || _sharePickerVisible) return;
      final latestSettings = _shareSettingsService ?? settings;
      if (latestSettings.appLockEnabled && latestSettings.isLocked) return;
      final preferenceKey = _automaticRestorePreferenceKey(username);
      if (prefs.getString(preferenceKey) == backup.fingerprint) return;

      final shownKey = username.trim().toLowerCase() + ':' + backup.fingerprint;
      if (_automaticRestorePromptShownFor == shownKey) return;
      _automaticRestorePromptShownFor = shownKey;

      final shouldRestore = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (dialogContext) {
          final colors = Theme.of(dialogContext).colorScheme;
          return PopScope(
            canPop: false,
            child: AlertDialog(
              icon: Icon(
                Icons.cloud_download_outlined,
                color: colors.primary,
                size: 30,
              ),
              title: const Text('Backup found'),
              content: Text(
                _backupUpdatedLabel(backup.modifiedAt) +
                    '\n\nRestore your chats and messages? The backup will be merged with chats already on this device.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Not now'),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  icon: const Icon(Icons.restore_rounded, size: 18),
                  label: const Text('Restore now'),
                ),
              ],
            ),
          );
        },
      );

      if (shouldRestore != true) {
        // Remember the declined backup version, not just the account. A newer
        // backup uploaded later can still trigger a fresh prompt.
        await prefs.setString(preferenceKey, backup.fingerprint);
        return;
      }

      try {
        await _restoreCloudBackupFromPrompt(
          username: username,
          backup: backup,
          prefs: prefs,
          preferenceKey: preferenceKey,
        );
      } catch (error) {
        _automaticRestorePromptShownFor = null;
        if (!mounted) return;
        final message = error
            .toString()
            .replaceFirst('Bad state: ', '')
            .replaceFirst('FormatException: ', '');
        if (message.toLowerCase().contains('different novyn account')) {
          await prefs.setString(preferenceKey, backup.fingerprint);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (error) {
      debugPrint('[NovynBackup] Automatic restore prompt skipped: $error');
    } finally {
      _automaticRestorePromptChecking = false;
      if (mounted &&
          !_sharePickerVisible &&
          _incomingShareService?.pendingShare != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showPendingShareIfReady();
        });
      }
    }
  }

  Future<void> _restoreCloudBackupFromPrompt({
    required String username,
    required GoogleDriveBackupInfo backup,
    required SharedPreferences prefs,
    required String preferenceKey,
  }) async {
    final auth = _authService ?? context.read<AuthService>();
    final socket = context.read<SocketService>();
    final bytes = await _withAutomaticRestoreProgress(
      'Downloading your encrypted backup…',
      () => GoogleDriveBackupService.restore(interactive: false),
    );
    if (bytes == null || bytes.isEmpty) {
      throw StateError('No Novyn backup was found in that Google Drive account.');
    }

    final currentUsername = auth.user?.username.trim() ?? '';
    if (currentUsername.toLowerCase() != username.trim().toLowerCase()) {
      throw StateError('Your Novyn account changed. Sign in again before restoring.');
    }

    final encryption = socket.encryption;
    String? password = await BackupPasswordService.read(username);
    Map<String, int>? restoredCounts;

    if (password != null) {
      try {
        restoredCounts = await _withAutomaticRestoreProgress(
          'Restoring your chats…',
          () => ChatBackupService.restoreBackupBytes(
            bytes: bytes,
            username: username,
            password: password!,
            encryption: encryption,
          ),
        );
      } on FormatException catch (error) {
        if (!error.message.toLowerCase().contains('incorrect backup password')) {
          rethrow;
        }
      }
    }

    if (restoredCounts == null) {
      password = await _askAutomaticRestorePassword();
      if (password == null) {
        await prefs.setString(preferenceKey, backup.fingerprint);
        return;
      }
      restoredCounts = await _withAutomaticRestoreProgress(
        'Restoring your chats…',
        () => ChatBackupService.restoreBackupBytes(
          bytes: bytes,
          username: username,
          password: password!,
          encryption: encryption,
        ),
      );
      await BackupPasswordService.save(username, password);
    }

    final latestUsername = auth.user?.username.trim() ?? '';
    if (latestUsername.toLowerCase() != username.trim().toLowerCase()) {
      throw StateError('Your Novyn account changed before the restore completed.');
    }
    final counts = restoredCounts;
    if (counts == null) return;
    await socket.refreshLocalChatPreviews();
    await prefs.setString(preferenceKey, backup.fingerprint);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Restore complete: ' +
              (counts['messages'] ?? 0).toString() +
              ' messages and ' +
              (counts['chats'] ?? 0).toString() +
              ' chats restored.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<T> _withAutomaticRestoreProgress<T>(
    String label,
    Future<T> Function() action,
  ) async {
    if (!mounted) throw StateError('The restore screen was closed.');
    final navigator = Navigator.of(context, rootNavigator: true);
    final dialogClosed = showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              const SizedBox(width: 14),
              Expanded(child: Text(label)),
            ],
          ),
        ),
      ),
    );
    try {
      return await action();
    } finally {
      if (navigator.mounted && navigator.canPop()) navigator.pop();
      await dialogClosed;
    }
  }

  Future<String?> _askAutomaticRestorePassword() async {
    final controller = TextEditingController();
    var obscure = true;
    var canSubmit = false;
    try {
      return await showDialog<String>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => PopScope(
            canPop: false,
            child: AlertDialog(
              title: const Text('Backup password'),
              content: TextField(
                controller: controller,
                autofocus: false,
                obscureText: obscure,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  hintText: 'Enter your backup password',
                  suffixIcon: IconButton(
                    tooltip: obscure ? 'Show password' : 'Hide password',
                    onPressed: () =>
                        setDialogState(() => obscure = !obscure),
                    icon: Icon(
                      obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
                onChanged: (value) =>
                    setDialogState(() => canSubmit = value.trim().length >= 8),
                onSubmitted: (value) {
                  if (value.trim().length >= 8) {
                    Navigator.of(dialogContext).pop(value);
                  }
                },
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(null),
                  child: const Text('Not now'),
                ),
                FilledButton(
                  onPressed: canSubmit
                      ? () => Navigator.of(dialogContext).pop(controller.text)
                      : null,
                  child: const Text('Restore'),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      controller.dispose();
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
      unawaited(_restoreSessionAndRecover().then((_) {
        if (!mounted) return;
        final username = (_authService ?? context.read<AuthService>())
                .user
                ?.username
                .trim() ??
            '';
        if (username.isNotEmpty) _queueAutomaticRestorePrompt(username);
      }));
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
    unawaited(
      _restoreSessionAndRecover(forceSocketReconnect: networkReturned).then((_) {
        if (backupUsername.isNotEmpty) {
          _queueAutomaticRestorePrompt(backupUsername);
        }
      }),
    );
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
    final sameAccount =
        socket.myUsername?.toLowerCase() == username.toLowerCase();
    if (!sameAccount) {
      socket.connect(ApiService.baseUrl, username);
      return;
    }

    // Force a replacement only after an actual network transition. For an
    // ordinary resume, let an existing connect/auth handshake finish; calling
    // reconnectWithCurrentSession repeatedly would dispose a healthy in-flight
    // socket handshake and keep the app stuck in "verifying session".
    if (forceReconnect) {
      unawaited(socket.reconnectWithCurrentSession());
    } else if (!socket.isConnected && !socket.isConnecting) {
      socket.connect(ApiService.baseUrl, username);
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
    _queueAutomaticRestorePrompt(username);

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

  void _handleDiscoverSubpageChanged(bool isOpen) {
    if (!mounted || _discoverSubpageOpen == isOpen) return;
    setState(() => _discoverSubpageOpen = isOpen);
  }

  void _setSelectedTab(int index) {
    if (index == _selectedIndex) return;
    _edgeStretchController.value = 0;
    _tabTransitionController.duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 240);
    setState(() {
      _previousSelectedIndex = _selectedIndex;
      _selectedIndex = index;
    });
    _tabTransitionController.forward(from: 0);
  }

  void _onTabTap(int index) => _setSelectedTab(index);

  void _openSettingsFromCurrentTab() {
    if (_selectedIndex != 4) {
      _settingsReturnIndex = _selectedIndex.clamp(0, 3).toInt();
    }
    _setSelectedTab(4);
  }

  void _returnFromSettings() {
    _setSelectedTab(_settingsReturnIndex);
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

    // Discover and Calls use raw pointer tracking because their nested
    // horizontal gestures can win Flutter's gesture arena. Ignore the parent
    // GestureDetector for that same pointer sequence to prevent double hops.
    if (_rawDockSwipeConsumed) {
      _rawDockSwipeConsumed = false;
      return;
    }
    if (_selectedIndex == 0 &&
        (distance > 0 || velocity > 350)) {
      _edgeStretchController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutBack,
      );
      return;
    }
    if (_selectedIndex == 4 ||
        (_selectedIndex == 1 && _discoverSubpageOpen)) {
      return;
    }

    // Only the four visible dock destinations participate in swipe navigation.
    // Settings is opened explicitly from its header action, never by swiping.
    final isSwipeLeft = distance <= -60 || velocity <= -350;
    final isSwipeRight = distance >= 60 || velocity >= 350;
    if (!isSwipeLeft && !isSwipeRight) return;

    final nextIndex = (_selectedIndex + (isSwipeLeft ? 1 : -1))
        .clamp(0, 3);
    if (nextIndex != _selectedIndex) {
      _setSelectedTab(nextIndex);
    }
  }

  // Discover and Calls contain nested horizontal gesture recognizers
  // (carousels / Slidable rows). Track their pointer stream once at the
  // Listener level and prevent the parent GestureDetector from processing the
  // same drag a second time.
  void _onDockPointerDown(PointerDownEvent event) {
    _rawDockSwipeConsumed = false;
    final tab = _selectedIndex;
    if ((tab != 1 && tab != 3) ||
        (tab == 1 && _discoverSubpageOpen) ||
        _dockSwipePointer != null) {
      _dockSwipePointer = null;
      _dockSwipeStartTab = null;
      _dockSwipeDistance = 0;
      return;
    }

    _dockSwipePointer = event.pointer;
    _dockSwipeStartTab = tab;
    _dockSwipeDistance = 0;
    if (tab == 3) _edgeStretchController.value = 0;
    _rawDockSwipeConsumed = true;
  }

  void _onDockPointerMove(PointerMoveEvent event) {
    if (event.pointer != _dockSwipePointer) return;
    _dockSwipeDistance += event.delta.dx;
    // Calls is the last dock destination. Pulling left is an edge stretch,
    // not a navigation gesture; pulling right can still return to Games.
    if (_dockSwipeStartTab == 3 && _dockSwipeDistance < 0) {
      _edgeStretchController.value =
          (-_dockSwipeDistance / 300).clamp(0.0, 1.0).toDouble();
    }
  }

  void _onDockPointerUp(PointerEvent event) {
    if (event.pointer != _dockSwipePointer) return;
    final startTab = _dockSwipeStartTab;
    final distance = _dockSwipeDistance;
    _dockSwipePointer = null;
    _dockSwipeStartTab = null;
    _dockSwipeDistance = 0;

    if (startTab == 3 && distance < 0) {
      _edgeStretchController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutBack,
      );
      return;
    }
    if (startTab == null || distance.abs() < 60 || _selectedIndex != startTab) {
      _edgeStretchController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
      return;
    }

    // Discover sits between Chats and Games. Calls is the last dock tab, so
    // only a right swipe returns to Games; a left swipe must not open Settings.
    final nextIndex = switch (startTab) {
      1 => distance < 0 ? 2 : 0,
      3 => distance > 0 ? 2 : 3,
      _ => startTab,
    };
    if (nextIndex != startTab) _setSelectedTab(nextIndex);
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
    // Settings is a focused destination; keep its content unobstructed by the
    // floating dock. Restore the dock when navigating back to any main tab.
    final dockHidden = keyboardVisible ||
        _selectedIndex == 4 ||
        (_selectedIndex == 1 && _discoverSubpageOpen);

    return PopScope(
      // Let Android close the app only from the Chats tab. From every other
      // main tab, the first Back press returns to Chats instead.
      canPop: _selectedIndex == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || !mounted) return;
        if (_selectedIndex == 4) {
          _returnFromSettings();
          return;
        }
        if (_selectedIndex == 0) return;
        if (_selectedIndex == 1 && _discoverNavigatorKey.currentState?.canPop() == true) {
          _discoverNavigatorKey.currentState?.pop();
          return;
        }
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
                                if (isAnimating && shouldPaint) {
                                  if (isOutgoing) {
                                    final outgoingProgress =
                                        (transitionProgress / handoff)
                                            .clamp(0.0, 1.0)
                                            .toDouble();
                                    opacity = 1.0 -
                                        Curves.easeOutCubic.transform(
                                          outgoingProgress,
                                        );
                                  } else {
                                    final incomingProgress =
                                        ((transitionProgress - handoff) /
                                                (1.0 - handoff))
                                            .clamp(0.0, 1.0)
                                            .toDouble();
                                    opacity = Curves.easeOutCubic.transform(
                                      incomingProgress,
                                    );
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
                                        child: Opacity(
                                          opacity: opacity,
                                          child: child!,
                                        ),
                                      ),
                                    ),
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
            ],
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
                  child: Selector<SettingsService, String>(
                    selector: (_, service) => service.dockStyle,
                    builder: (context, dockStyle, _) => Selector<SocketService, int>(
                      selector: (_, service) => service.conversations
                          .fold(0, (total, chat) => total + chat.unreadCount),
                      builder: (context, unreadCount, _) => AnimatedBuilder(
                        animation: socket.contacts,
                        builder: (context, _) => AnimatedBuilder(
                          animation: AppUpdateService.instance,
                          builder: (context, _) => NovynDock(
                            selectedIndex: _selectedIndex,
                            onSelected: _onTabTap,
                            unreadCount: unreadCount,
                            style: dockStyle,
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
