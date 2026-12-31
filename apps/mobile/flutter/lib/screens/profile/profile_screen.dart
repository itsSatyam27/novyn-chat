import 'dart:async';
import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../widgets/novyn_alert.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import '../../widgets/profile_avatar_with_orbit.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/presence_dock.dart';
import '../../widgets/novyn_ui.dart';
import '../../widgets/novyn_page_route.dart';
import '../../theme/novyn_theme.dart';
import 'dart:math' as math;
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'dart:ui';
import '../../services/settings_service.dart';
import '../../services/socket_service.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:gal/gal.dart';
import '../../services/auth_service.dart';
import '../../models/user_model.dart';
import '../../services/api_service.dart';
import '../../services/friend_service.dart';
import 'settings/blocked_users_screen.dart';
import '../../services/app_update_service.dart';
import '../auth/onboarding_screen.dart';
import '../security/setup_pin_screen.dart';
import 'widgets/profile_widgets.dart';
import 'settings/notification_settings_screen.dart';
import 'settings/security_privacy_screen.dart';
import 'settings/data_storage_screen.dart';
import 'settings/language_region_screen.dart';
import 'settings/accessibility_screen.dart';
import 'settings/sound_vibration_screen.dart';
import 'settings/appearance_screen.dart';
import 'settings/appearance_customization_sheets.dart';
import 'settings/chat_settings_screen.dart';
import 'settings/about_novyn_screen.dart';
import 'settings/help_support_screen.dart';
import 'settings/feedback_screen.dart';
import '../people/manage_feeds_screen.dart';
import 'package:novyn/services/haptic_service.dart';
import '../chats/chats_screen.dart';
import 'profile_saved_tab.dart';
import '../people/people_screen.dart';
import '../games/shared/history/game_history_screen.dart';
import '../games/shared/lobby/game_lobby_screen.dart';
import '../games/raja_mantri/raja_mantri_lobby_screen.dart';
import '../games/achievements/game_achievements_screen.dart';
import '../games/leaderboard/leaderboard_screen.dart';
import '../../services/game_history_service.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class _ProfileGameAction {
  const _ProfileGameAction({
    required this.type,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final String type;
  final String title;
  final String subtitle;
  final IconData icon;

  static _ProfileGameAction fromHistory(String? gameType) {
    final normalized = (gameType ?? 'rps')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    return switch (normalized) {
      'tictactoe' => const _ProfileGameAction(
          type: 'tictactoe',
          title: 'Tic-Tac-Toe',
          subtitle: 'Quick strategy · 2P',
          icon: Icons.tag_rounded,
        ),
      'chess' => const _ProfileGameAction(
          type: 'chess',
          title: 'Chess',
          subtitle: 'Classic strategy · 1v1',
          icon: Icons.sports_esports_rounded,
        ),
      'rajamantri' || 'rmcs' => const _ProfileGameAction(
          type: 'rajamantri',
          title: 'Raja Mantri',
          subtitle: 'Chor Sipahi · 4P',
          icon: Icons.military_tech_rounded,
        ),
      _ => const _ProfileGameAction(
          type: 'rps',
          title: 'Rock Paper Scissors',
          subtitle: 'Fast showdown · 2P',
          icon: Icons.content_cut_rounded,
        ),
    };
  }
}

double _settingsLerp(double a, double b, double t) => a + (b - a) * t;

class _SettingsProfileHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _SettingsProfileHeaderDelegate({
    required this.expandedExtent,
    required this.collapsedExtent,
    required this.topInset,
    required this.verticalScale,
    required this.profileBuilder,
    required this.onEdit,
    required this.onSearch,
  });
  final double expandedExtent, collapsedExtent, topInset, verticalScale;
  final Widget Function(double progress) profileBuilder;
  final VoidCallback onEdit, onSearch;

  @override
  double get minExtent => collapsedExtent;
  @override
  double get maxExtent => expandedExtent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final range = (maxExtent - minExtent).clamp(1.0, double.infinity).toDouble();
    final progress = (shrinkOffset / range).clamp(0.0, 1.0).toDouble();
    return _SettingsProfileHeader(
      progress: progress,
      topInset: topInset,
      verticalScale: verticalScale,
      profile: profileBuilder(progress),
      onEdit: onEdit,
      onSearch: onSearch,
    );
  }

  @override
  bool shouldRebuild(covariant _SettingsProfileHeaderDelegate oldDelegate) =>
      expandedExtent != oldDelegate.expandedExtent ||
      collapsedExtent != oldDelegate.collapsedExtent ||
      topInset != oldDelegate.topInset ||
      verticalScale != oldDelegate.verticalScale ||
      profileBuilder != oldDelegate.profileBuilder ||
      onEdit != oldDelegate.onEdit ||
      onSearch != oldDelegate.onSearch;
}

class _SettingsProfileHeader extends StatelessWidget {
  const _SettingsProfileHeader({
    required this.progress,
    required this.topInset,
    required this.verticalScale,
    required this.profile,
    required this.onEdit,
    required this.onSearch,
  });
  final double progress, topInset, verticalScale;
  final Widget profile;
  final VoidCallback onEdit, onSearch;

  Widget _action({
    required BuildContext context,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    required double size,
  }) {
    final content = Theme.of(context).colorScheme.onPrimary;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: content.withValues(alpha: .12),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: content.withValues(alpha: .34)),
            ),
            child: NovynIcon(icon, color: content, size: size * .5),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final content = colors.onPrimary;
    final start = Color.lerp(colors.primary, Colors.white, dark ? .04 : .02)!;
    final end = Color.lerp(colors.primary, Colors.black, dark ? .34 : .24)!;
    final actionSize = _settingsLerp(46, 38, progress);
    final radius = _settingsLerp(34, 20, progress);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: _settingsLerp(
            180 * verticalScale + topInset,
            topInset + 64,
            progress,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(radius)),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [start, end],
                ),
              ),
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    top: _settingsLerp(-118, -66, progress),
                    right: _settingsLerp(-56, -22, progress),
                    child: Container(
                      width: _settingsLerp(270, 150, progress),
                      height: _settingsLerp(270, 150, progress),
                      decoration: BoxDecoration(
                        color: content.withValues(alpha: dark ? .08 : .13),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  if (progress < .98)
                    Positioned(
                      top: 72,
                      left: -102,
                      child: Container(
                        width: 215,
                        height: 215,
                        decoration: BoxDecoration(
                          color: content.withValues(alpha: dark ? .07 : .11),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Positioned.fill(child: profile),
          Positioned(
            top: topInset + 8,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: progress > .92,
              child: Opacity(
                opacity: 1 - progress,
                child: Center(
                  child: Transform.translate(
                    offset: const Offset(0, 4),
                    child: Text(
                      'PROFILE',
                      style: TextStyle(
                        color: content,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 2.4,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: topInset + 8,
            right: 18 + actionSize + 8,
            child: IgnorePointer(
              ignoring: progress > .96,
              child: Opacity(
                opacity: 1 - progress,
                child: _action(
                  context: context,
                  icon: Icons.edit_outlined,
                  tooltip: 'Edit profile',
                  onTap: onEdit,
                  size: actionSize,
                ),
              ),
            ),
          ),
          Positioned(
            top: topInset + 8,
            right: 18,
            child: _action(
              context: context,
              icon: LucideIcons.settings,
              tooltip: 'Settings',
              onTap: onSearch,
              size: actionSize,
            ),
          ),
        ],
      );
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    this.onOpenSettings,
    this.useSharedHeader = false,
  });

  final ValueChanged<VoidCallback>? onOpenSettings;
  final bool useSharedHeader;

  @override
  State<ProfileScreen> createState() => ProfileScreenState();
}

class ProfileScreenState extends State<ProfileScreen> {
  final GlobalKey<_NovynSettingsProfileCardState> _profileCardKey =
      GlobalKey<_NovynSettingsProfileCardState>();
  final GlobalKey _morphScrollTopKey = GlobalKey();
  int _selectedProfileTab = 0;
  String _profileStatsUsername = '';
  int _profileStatsGeneration = 0;
  bool _profileStatsLoading = true;
  GameStatsSnapshot _profileStats = GameStatsSnapshot.empty;
  List<Map<String, dynamic>> _profileActivityEvents = const [];
  Stream<List<UserModel>>? _profileFriendsStream;
  String _profileFriendsUsername = '';
  String _activityPeriod = '30 days';
  String _activityFilter = 'All';
  int _activityVisibleCount = 20;
  String _profileVibeUsername = '';
  String _profileVibe = 'Away for now';
  static const List<String> _profileVibeOptions = [
    'Away for now',
    'Chilling',
    'Studying',
    'Gaming',
  ];

  void beginMorphEdit() {
    _profileCardKey.currentState?._beginEdit();
  }

  void scrollToMorphTop() {
    final target = _morphScrollTopKey.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      alignment: 0,
    );
  }

  void showMorphQr() => _showQRCode(context);

  void openMorphSettings() {
    final auth = context.read<AuthService>();
    final openInShell = widget.onOpenSettings;
    if (openInShell != null) {
      openInShell(() => _confirmLogout(context, auth));
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    Navigator.of(context).push(
      NovynPageRoute<void>(
        child: ProfileSettingsScreen(
          logoutLabel: l10n.logOut,
          onLogout: () => _confirmLogout(context, auth),
        ),
        settingsPage: true,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    GameHistoryService.revision.addListener(_handleProfileStatsRevision);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username != _profileStatsUsername) {
      _profileStatsUsername = username;
      unawaited(_loadProfileStats(username));
    }
    if (username != _profileVibeUsername) {
      _profileVibeUsername = username;
      if (username.isNotEmpty) unawaited(_loadProfileVibe(username));
    }
    if (username != _profileFriendsUsername) {
      _profileFriendsUsername = username;
      if (username.isEmpty) {
        _profileFriendsStream = null;
      } else {
        final friends = context.read<FriendService>();
        friends.activateAccount(username);
        _profileFriendsStream = friends.friendsStream(username);
      }
    }
  }

  @override
  void dispose() {
    GameHistoryService.revision.removeListener(_handleProfileStatsRevision);
    _profileStatsGeneration++;
    super.dispose();
  }

  void _handleProfileStatsRevision() {
    final username = _profileStatsUsername;
    if (username.isNotEmpty) unawaited(_loadProfileStats(username));
  }

  String _profileVibeKey(String username) =>
      'novyn_profile_vibe_24h_${username.trim().toLowerCase()}';

  String _defaultProfileVibe(String? presenceMode) => switch (
        (presenceMode ?? 'online').trim().toLowerCase()) {
      'away' => 'Away for now',
      'busy' => 'Studying',
      'invisible' || 'offline' => 'Away for now',
      _ => 'Chilling',
    };

  Future<void> _loadProfileVibe(String username) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _profileVibeKey(username);
      final expiresAt = prefs.getInt('${key}_expires_at') ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      String next;
      if (expiresAt <= now) {
        await prefs.remove(key);
        await prefs.remove('${key}_expires_at');
        next = _defaultProfileVibe(
          context.read<AuthService>().user?.presenceMode,
        );
      } else {
        next = prefs.getString(key) ?? 'Away for now';
      }
      if (!mounted || _profileVibeUsername != username) return;
      setState(() => _profileVibe = next);
    } catch (error) {
      debugPrint('[NovynProfile] Could not load daily vibe: $error');
    }
  }

  Future<void> _saveProfileVibe(String username, String vibe) async {
    final key = _profileVibeKey(username);
    final expiresAt = DateTime.now()
        .add(const Duration(hours: 24))
        .millisecondsSinceEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, vibe);
      await prefs.setInt('${key}_expires_at', expiresAt);
      if (!mounted || _profileVibeUsername != username) return;
      setState(() => _profileVibe = vibe);

      final presenceMode = switch (vibe) {
        'Away for now' => 'away',
        'Chilling' => 'online',
        'Studying' || 'Gaming' => 'busy',
        _ => null,
      };
      if (presenceMode != null) {
        try {
          await context.read<AuthService>().updateStatus(presenceMode);
        } catch (error) {
          if (mounted) {
            NovynAlert.show(
              context,
              'Your vibe was saved, but presence could not be updated: $error',
              isError: true,
            );
          }
        }
      }
    } catch (error) {
      if (mounted) {
        NovynAlert.show(
          context,
          'Could not save your vibe: $error',
          isError: true,
        );
      }
    }
  }

  Future<void> _createCustomProfileVibe(String username) async {
    final controller = TextEditingController(
      text: _profileVibeOptions.contains(_profileVibe) ? '' : _profileVibe,
    );
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Custom vibe'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 32,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onSubmitted: (value) =>
              Navigator.of(dialogContext).pop(value.trim()),
          decoration: const InputDecoration(
            hintText: 'What is your vibe today?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    final custom = value?.trim() ?? '';
    if (custom.isNotEmpty && mounted) {
      await _saveProfileVibe(username, custom);
    }
  }

  Future<void> _shareProfileInvite(String username) async {
    final normalizedUsername = username.trim();
    if (normalizedUsername.isEmpty) return;
    final inviteUrl = Uri.parse('https://chat-novyn.web.app/')
        .replace(queryParameters: {
          'invite': normalizedUsername,
          'invitedAt': DateTime.now().millisecondsSinceEpoch.toString(),
        })
        .toString();
    try {
      await Share.share(
        'Connect with me on Novyn: @${normalizedUsername}. Open my profile or download the app: $inviteUrl',
        subject: 'Join me on Novyn',
      );
    } catch (_) {
      if (!mounted) return;
      NovynAlert.show(
        context,
        'Could not open the share sheet.',
        isError: true,
      );
    }
  }

  Future<void> _openProfileGame(
    BuildContext context,
    _ProfileGameAction game,
    int playerLevel,
  ) async {
    if (game.type == 'rajamantri') {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const RajaMantriLobbyScreen(),
        ),
      );
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GameLobbyScreen(
          gameType: game.type,
          title: game.title,
          subtitle: game.subtitle,
          icon: game.icon,
          playerLevel: playerLevel,
        ),
      ),
    );
  }

  Future<void> _loadProfileStats(String username) async {
    final generation = ++_profileStatsGeneration;
    if (username.isEmpty) {
      if (mounted) {
        setState(() {
          _profileStats = GameStatsSnapshot.empty;
          _profileActivityEvents = const [];
          _profileStatsLoading = false;
        });
      }
      return;
    }
    try {
      final results = await Future.wait<dynamic>([
        GameHistoryService.load(username),
        ApiService.getProfileActivity(),
      ]);
      final snapshot = results[0] as GameStatsSnapshot;
      final activityEvents =
          results[1] as List<Map<String, dynamic>>?;
      if (!mounted ||
          generation != _profileStatsGeneration ||
          context.read<AuthService>().user?.username.trim() != username) {
        return;
      }
      setState(() {
        _profileStats = snapshot;
        _profileActivityEvents = activityEvents ?? const [];
        _profileStatsLoading = false;
      });
    } catch (error) {
      debugPrint('[NovynProfile] Could not load profile activity: $error');
      if (mounted && generation == _profileStatsGeneration) {
        setState(() => _profileStatsLoading = false);
      }
    }
  }

  Future<void> _updateStatus(BuildContext context, AuthService auth, String mode) async {
    try {
      await auth.updateStatus(mode);
    } catch (error) {
      if (!context.mounted) return;
      NovynAlert.show(
        context,
        'Status could not be saved: ${error.toString()}',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final auth = context.watch<AuthService>();
    final l10n = AppLocalizations.of(context)!;
    final profile = auth.user;
    final displayName = profile?.displayName.isNotEmpty == true
        ? profile!.displayName
        : 'You';
    final username = profile?.username ?? 'user';
    final quickToggleIds = settings.quickToggleIdsFor(username);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final surface = NovynTheme.settingsCardSurface(
      context,
      lightColor: Colors.white,
    );
    final outline = NovynTheme.settingsCardOutline(
      context,
      lightColor: colors.primary.withValues(alpha: .14),
    );
    final muted = colors.onSurfaceVariant;
    final media = MediaQuery.of(context);
    final topInset = media.padding.top;
    // Keep the expanded profile header proportional to the available screen
    // height. Short devices need a tighter starting layout so the avatar,
    // identity and action row complete their morph before the header collapses.
    final headerScale = (media.size.height / 800).clamp(.78, 1.0).toDouble();
    final rawPresence = (profile?.presenceMode ?? 'online').trim().toLowerCase();
    final normalizedPresence =
        rawPresence == 'offline' ? 'invisible' : rawPresence;
    final presenceIndex = PresenceDock.modes.indexOf(normalizedPresence);
    final selectedPresenceIndex = presenceIndex < 0 ? 0 : presenceIndex;
    final presenceLabel = PresenceDock.labels[selectedPresenceIndex];
    final presenceColor = PresenceDock.colors[selectedPresenceIndex];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: DecoratedBox(
          decoration: BoxDecoration(
            color: NovynTheme.pageBg(context),
            gradient: RadialGradient(
              center: Alignment.topCenter,
              radius: 1.18,
              colors: [
                colors.primary.withValues(alpha: isDark ? .11 : .10),
                NovynTheme.pageBg(context),
              ],
            ),
          ),
          child: SafeArea(
            top: false,
            bottom: false,
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                if (widget.useSharedHeader) ...[
                  SliverToBoxAdapter(
                    child: SizedBox(
                      key: _morphScrollTopKey,
                      height: topInset + 306 * headerScale,
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: colors.onSurface,
                              fontSize: 25,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.65,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '@$username',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              PopupMenuButton<String>(
                                enabled: !auth.updatingPresence,
                                tooltip: 'Change status',
                                position: PopupMenuPosition.under,
                                offset: const Offset(0, 6),
                                color: surface,
                                surfaceTintColor: Colors.transparent,
                                elevation: 8,
                                borderRadius: BorderRadius.circular(22),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                                onSelected: (mode) => _updateStatus(context, auth, mode),
                                itemBuilder: (context) => [
                                  for (var index = 0;
                                      index < PresenceDock.modes.length;
                                      index++)
                                    PopupMenuItem<String>(
                                      value: PresenceDock.modes[index],
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 8,
                                            height: 8,
                                            decoration: BoxDecoration(
                                              color: PresenceDock.colors[index],
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              PresenceDock.labels[index],
                                              style: TextStyle(
                                                fontWeight: selectedPresenceIndex == index
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                                color: selectedPresenceIndex == index
                                                    ? PresenceDock.colors[index]
                                                    : colors.onSurface,
                                              ),
                                            ),
                                          ),
                                          if (selectedPresenceIndex == index)
                                            NovynIcon(
                                              Icons.check_rounded,
                                              color: PresenceDock.colors[index],
                                              size: 17,
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                                child: Container(
                                  width: 132,
                                  height: 42,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: surface,
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: colors.primary.withValues(alpha: .55),
                                      width: 1.1,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: presenceColor,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                      Text(
                                        presenceLabel,
                                        style: TextStyle(
                                          color: colors.onSurface,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      NovynIcon(
                                        Icons.keyboard_arrow_down_rounded,
                                        size: 18,
                                        color: muted,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Material(
                                color: surface,
                                borderRadius: BorderRadius.circular(24),
                                child: InkWell(
                                  onTap: () => _showQRCode(context),
                                  borderRadius: BorderRadius.circular(24),
                                  child: Container(
                                    width: 144,
                                    height: 42,
                                    padding: const EdgeInsets.symmetric(horizontal: 13),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(24),
                                      border: Border.all(
                                        color: colors.primary.withValues(alpha: .55),
                                        width: 1.1,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        NovynIcon(
                                          Icons.qr_code_2_rounded,
                                          size: 18,
                                          color: colors.onSurface,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          'My QR code',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: colors.onSurface,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Offstage(
                      offstage: true,
                      child: SizedBox(
                        width: media.size.width,
                        height: 0,
                        child: _NovynSettingsProfileCard(
                          key: _profileCardKey,
                          displayName: displayName,
                          username: username,
                          photoUrl: profile?.photoUrl,
                          bio: profile?.bio ?? '',
                          status: profile?.presenceMode ?? 'online',
                          busy: auth.updatingPresence,
                          onStatusSelected: (mode) => _updateStatus(context, auth, mode),
                          onQr: () => _showQRCode(context),
                          collapseProgress: 0,
                          topInset: topInset,
                          verticalScale: headerScale,
                        ),
                      ),
                    ),
                  ),
                ] else
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _SettingsProfileHeaderDelegate(
                      expandedExtent: 346 * headerScale + topInset,
                      collapsedExtent: topInset + 64,
                      topInset: topInset,
                      verticalScale: headerScale,
                      onEdit: beginMorphEdit,
                      onSearch: openMorphSettings,
                      profileBuilder: (progress) => _NovynSettingsProfileCard(
                        key: _profileCardKey,
                        displayName: displayName,
                        username: username,
                        photoUrl: profile?.photoUrl,
                        bio: profile?.bio ?? '',
                        status: profile?.presenceMode ?? 'online',
                        busy: auth.updatingPresence,
                        onStatusSelected: (mode) => _updateStatus(context, auth, mode),
                        onQr: () => _showQRCode(context),
                        collapseProgress: progress,
                        topInset: topInset,
                        verticalScale: headerScale,
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 112),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 13),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: outline.withValues(alpha: .45),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                      child: Row(
                        children: [
                          Text(
                            'Quick Toggles',
                            style: TextStyle(
                              color: colors.onSurface,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: () => showQuickToggleCustomizationSheet(
                              context,
                              accountKey: username,
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: colors.primary,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const NovynIcon(Icons.edit_rounded, size: 15),
                            label: const Text(
                              'Edit',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeInOutCubic,
                      alignment: Alignment.topCenter,
                      child: quickToggleIds.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                'No quick toggles selected',
                                style: TextStyle(color: muted, fontSize: 12.5),
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                const spacing = 4.0;
                                final columns =
                                    constraints.maxWidth < 300 ? 3 : 4;
                                final itemWidth = (constraints.maxWidth -
                                        spacing * (columns - 1)) /
                                    columns;
                                return Wrap(
                                  alignment: WrapAlignment.spaceEvenly,
                                  spacing: spacing,
                                  runSpacing: 10,
                                  children: [
                                    for (final id in quickToggleIds)
                                      SizedBox(
                                        width: itemWidth,
                                        child: _buildQuickToggle(
                                          context,
                                          settings,
                                          id,
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _buildProfileDashboard(
                context,
                username: username,
                auth: auth,
              ),
                      ],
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


  Widget _buildProfileDashboard(
    BuildContext context, {
    required String username,
    required AuthService auth,
  }) {
    final colors = Theme.of(context).colorScheme;
    final surface = NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    final outline = NovynTheme.settingsCardOutline(
      context,
      lightColor: colors.primary.withValues(alpha: .14),
    );
    const tabs = ['Overview', 'Games', 'Saved', 'Activity'];
    final children = <Widget>[
      _buildOverviewTab(context, username, auth, surface, outline),
      _buildGamesTab(context, username, surface, outline),
      _buildSavedTab(context, surface, outline),
      _buildActivityTab(context, surface, outline),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: outline),
          ),
          child: Row(
            children: [
              for (var index = 0; index < tabs.length; index++)
                Expanded(
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () {
                        final shouldRefreshActivity =
                            index == 3 && _selectedProfileTab != 3;
                        setState(() => _selectedProfileTab = index);
                        if (shouldRefreshActivity) {
                          unawaited(_loadProfileStats(username));
                        }
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 3),
                        decoration: BoxDecoration(
                          color: _selectedProfileTab == index ? colors.primary : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          tabs[index],
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _selectedProfileTab == index
                                ? colors.onPrimary
                                : colors.onSurfaceVariant,
                            fontSize: 12.5,
                            fontWeight: _selectedProfileTab == index
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 11),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 230),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: KeyedSubtree(
            key: ValueKey<int>(_selectedProfileTab),
            child: children[_selectedProfileTab],
          ),
        ),
      ],
    );
  }

  Widget _buildOverviewTab(
    BuildContext context,
    String username,
    AuthService auth,
    Color surface,
    Color outline,
  ) {
    final colors = Theme.of(context).colorScheme;
    final user = auth.user;
    final bio = user?.bio.trim() ?? '';
    final hasName = user?.displayName.trim().isNotEmpty == true;
    final hasAvatar = user?.avatarId.trim().isNotEmpty == true;
    final hasBio = bio.isNotEmpty;
    final completedItems = [hasName, hasAvatar, hasBio]
        .where((complete) => complete)
        .length;
    final profileProgress = completedItems / 3.0;
    final missingItem = !hasBio
        ? 'Add a bio to finish it.'
        : !hasAvatar
            ? 'Add a profile photo to finish it.'
            : !hasName
                ? 'Add your name to finish it.'
                : 'Your profile is complete.';

    final socket = context.read<SocketService>();
    final friendService = context.read<FriendService>();
    final initialFriends =
        friendService.cachedFriends ?? socket.contacts.friends;
    final isCustomVibe = !_profileVibeOptions.contains(_profileVibe);

    Widget statCard({
      required IconData icon,
      bool showCheck = false,
      required String value,
      required String label,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: Material(
          color: surface,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 68),
              padding: const EdgeInsets.symmetric(
                horizontal: 11,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: outline.withValues(alpha: .35),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    alignment: Alignment.center,
                    child: showCheck
                        ? Stack(
                            clipBehavior: Clip.none,
                            children: [
                              NovynIcon(icon, color: colors.primary, size: 20),
                              Positioned(
                                right: -5,
                                bottom: -2,
                                child: NovynIcon(
                                  Icons.check_rounded,
                                  color: colors.primary,
                                  size: 13,
                                ),
                              ),
                            ],
                          )
                        : NovynIcon(icon, color: colors.primary, size: 20),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: 21,
                            height: 1.02,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  NovynIcon(
                    Icons.chevron_right_rounded,
                    color: colors.onSurfaceVariant,
                    size: 19,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget vibeChip(
      String label, {
      required bool selected,
      required VoidCallback onTap,
    }) {
      return Material(
        color: selected
            ? colors.primary
            : colors.primary.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? colors.onPrimary : colors.primary,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      );
    }

    Widget overviewAction({
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: Material(
          color: surface,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 84),
              padding: const EdgeInsets.fromLTRB(12, 11, 10, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: outline.withValues(alpha: .35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NovynIcon(icon, color: colors.primary, size: 20),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge([socket, socket.contacts]),
      builder: (context, _) {
        final groupCount = socket.conversations
            .where((conversation) => conversation.isGroup)
            .length;
        return StreamBuilder<List<UserModel>>(
          stream: _profileFriendsStream,
          initialData: initialFriends,
          builder: (context, friendSnapshot) {
            final friendCount =
                (friendSnapshot.data ?? initialFriends).length;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    statCard(
                      icon: Icons.person_outline_rounded,
                      showCheck: true,
                      value: '${friendCount}',
                      label: 'Friends',
                      onTap: () => Navigator.of(context).push(
                        NovynPageRoute<void>(
                          child: const PeopleScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    statCard(
                      icon: Icons.groups_2_outlined,
                      value: '${groupCount}',
                      label: 'Groups',
                      onTap: () => Navigator.of(context).push(
                        NovynPageRoute<void>(
                          child: const ChatsScreen(initialChatFilter: 'groups'),
                        ),
                      ),
                    ),
                  ],
                ),
                if (completedItems < 3) ...[
                  const SizedBox(height: 14),
                  Material(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(23),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(23),
                      onTap: () => _profileCardKey.currentState?._beginEdit(),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Complete your profile',
                                    style: TextStyle(
                                      color: colors.onPrimary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${completedItems} of 3',
                                  style: TextStyle(
                                    color: colors.onPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: profileProgress,
                                minHeight: 6,
                                backgroundColor:
                                    colors.onPrimary.withValues(alpha: .25),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  colors.onPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(height: 7),
                            Text(
                              missingItem,
                              style: TextStyle(
                                color: colors.onPrimary.withValues(alpha: .90),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: outline.withValues(alpha: .35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'About me',
                              style: TextStyle(
                                color: colors.onSurface,
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          Material(
                            color: colors.primary.withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(15),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(15),
                              onTap: () =>
                                  _profileCardKey.currentState?._beginEdit(),
                              child: SizedBox(
                                width: 34,
                                height: 34,
                                child: NovynIcon(
                                  Icons.edit_rounded,
                                  color: colors.primary,
                                  size: 17,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Material(
                        color: colors.primary.withValues(alpha: .085),
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () =>
                              _profileCardKey.currentState?._beginEdit(),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  bio.isEmpty ? 'Add your bio' : bio,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: colors.onSurface,
                                    fontSize: 17,
                                    height: 1.15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Tell friends a bit about you',
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Today’s vibe',
                              style: TextStyle(
                                color: colors.onSurface,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Text(
                            'Lasts 24 hours',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final vibe in _profileVibeOptions)
                            vibeChip(
                              vibe,
                              selected: _profileVibe == vibe,
                              onTap: () => unawaited(
                                _saveProfileVibe(username, vibe),
                              ),
                            ),
                          vibeChip(
                            isCustomVibe ? _profileVibe : '+ Custom',
                            selected: isCustomVibe,
                            onTap: () => unawaited(
                              _createCustomProfileVibe(username),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    overviewAction(
                      icon: Icons.person_add_alt_1_rounded,
                      title: 'Invite friends',
                      subtitle: 'Bring your people',
                      onTap: () => _shareProfileInvite(username),
                    ),
                    const SizedBox(width: 12),
                    overviewAction(
                      icon: Icons.block_rounded,
                      title: 'Blocked users',
                      subtitle: 'Manage list',
                      onTap: () => Navigator.of(context).push(
                        NovynPageRoute<void>(
                          child: const BlockedUsersScreen(),
                          settingsPage: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }


  Widget _buildGamesTab(
    BuildContext context,
    String username,
    Color surface,
    Color outline,
  ) {
    final colors = Theme.of(context).colorScheme;
    final snapshot = _profileStats;
    final profile = context.read<AuthService>().user;
    final displayName = profile?.displayName.trim().isNotEmpty == true
        ? profile!.displayName.trim()
        : username;
    final photoUrl = profile?.photoUrl.trim() ?? '';
    final level = snapshot.level;
    final levelProgress = snapshot.levelProgress.clamp(0.0, 1.0).toDouble();

    final matches = List<GameHistoryEntry>.from(snapshot.matches)
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
    final recentGameGroups = <String, List<GameHistoryEntry>>{};
    for (final match in matches) {
      final gameType = match.gameType
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '');
      (recentGameGroups[gameType] ??= <GameHistoryEntry>[]).add(match);
    }
    final recentGameTypes = recentGameGroups.keys.toList()
      ..sort((a, b) => recentGameGroups[b]!.first.playedAt.compareTo(
            recentGameGroups[a]!.first.playedAt,
          ));
    final practiceMatches = matches
        .where((match) => match.isBotMatch)
        .take(3)
        .toList(growable: false);

    final wins = snapshot.wins;
    final losses = snapshot.losses;
    final draws = snapshot.draws;
    final totalMatches = snapshot.total;
    final winRate = totalMatches == 0
        ? 0
        : (wins / totalMatches * 100).round().clamp(0, 100);

    Widget metric({
      required int value,
      required String label,
      required Color color,
    }) {
      return Expanded(
        child: Column(
          children: [
            Text(
              '$value',
              style: TextStyle(
                color: color,
                fontSize: 21,
                height: 1.05,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: colors.onSurfaceVariant,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    Widget resultSegment(Color color) => Container(
          height: 6,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(99),
          ),
        );

    Widget actionTile({
      required IconData icon,
      required String title,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: Material(
          color: surface,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: SizedBox(
              height: 68,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  NovynIcon(icon, color: colors.primary, size: 22),
                  const SizedBox(height: 4),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Compact player level card matching the supplied Games reference.
        Container(
          padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
          decoration: BoxDecoration(
            color: colors.primary,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 56,
                    height: 56,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        UserAvatar(
                          name: displayName,
                          photoUrl: photoUrl,
                          radius: 28,
                          cornerRadius: 18,
                        ),
                        Positioned(
                          right: -7,
                          bottom: -7,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFC34E),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              'Lv $level',
                              style: const TextStyle(
                                color: Color(0xFF33240A),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.onPrimary,
                                  fontSize: 21.5,
                                  height: 1.05,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.45,
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: colors.onPrimary.withValues(alpha: .2),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  NovynIcon(
                                    Icons.star_rounded,
                                    size: 13,
                                    color: colors.onPrimary,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    'Rookie',
                                    style: TextStyle(
                                      color: colors.onPrimary,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 9),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: LinearProgressIndicator(
                            value: _profileStatsLoading ? 0 : levelProgress,
                            minHeight: 6,
                            backgroundColor:
                                colors.onPrimary.withValues(alpha: .25),
                            valueColor: const AlwaysStoppedAnimation<Color>(
                              Color(0xFFFFC34E),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _profileStatsLoading
                              ? 'Syncing game progress…'
                              : '${snapshot.xpToNextLevel} XP more for Level ${level + 1}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.onPrimary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.fromLTRB(11, 10, 11, 9),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        metric(
                          value: wins,
                          label: 'Wins',
                          color: const Color(0xFF218C61),
                        ),
                        metric(
                          value: losses,
                          label: 'Losses',
                          color: const Color(0xFFD13E5B),
                        ),
                        metric(
                          value: draws,
                          label: 'Draws',
                          color: const Color(0xFF9A6A08),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (totalMatches == 0)
                      Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: .1),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      )
                    else
                      Row(
                        children: [
                          if (wins > 0)
                            Expanded(
                              flex: wins,
                              child: resultSegment(
                                const Color(0xFF218C61),
                              ),
                            ),
                          if (wins > 0 && (losses > 0 || draws > 0))
                            const SizedBox(width: 3),
                          if (losses > 0)
                            Expanded(
                              flex: losses,
                              child: resultSegment(
                                const Color(0xFFD13E5B),
                              ),
                            ),
                          if (losses > 0 && draws > 0)
                            const SizedBox(width: 3),
                          if (draws > 0)
                            Expanded(
                              flex: draws,
                              child: resultSegment(
                                const Color(0xFF9A6A08),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$totalMatches matches',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Text(
                          '$winRate% win rate',
                          style: TextStyle(
                            color: colors.primary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 10),

        const SizedBox(height: 12),
        Row(
          children: [
            actionTile(
              icon: Icons.history_rounded,
              title: 'History',
              onTap: () => Navigator.of(context).push(
                NovynPageRoute<void>(
                  child: GameHistoryScreen(username: username),
                ),
              ),
            ),
            const SizedBox(width: 8),
            actionTile(
              icon: Icons.bar_chart_rounded,
              title: 'Leaderboard',
              onTap: () => Navigator.of(context).push(
                NovynPageRoute<void>(
                  child: const LeaderboardScreen(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            actionTile(
              icon: Icons.workspace_premium_outlined,
              title: 'Badges',
              onTap: () => Navigator.of(context).push(
                NovynPageRoute<void>(
                  child: GameAchievementsScreen(
                    matches: snapshot.matches,
                    username: username,
                  ),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),

        // Three most recently played game types, including practice-only games.
        Container(
          padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: outline.withValues(alpha: .28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Recently played',
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.3,
                ),
              ),
              const SizedBox(height: 10),
              if (_profileStatsLoading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.primary,
                      ),
                    ),
                  ),
                )
              else if (recentGameTypes.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    'Your recently played games will appear here.',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
                )
              else
                for (var index = 0;
                    index < recentGameTypes.take(3).length;
                    index++) ...[
                  _profileRecentlyPlayedTile(
                    context,
                    recentGameTypes[index],
                    recentGameGroups[recentGameTypes[index]]!,
                    level,
                  ),
                  if (index < recentGameTypes.take(3).length - 1)
                    const SizedBox(height: 10),
                ],
            ],
          ),
        ),

        if (!_profileStatsLoading && practiceMatches.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Recent practice',
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.25,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  NovynPageRoute<void>(
                    child: GameHistoryScreen(username: username),
                  ),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: colors.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(44, 38),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'See all',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < practiceMatches.length; index++) ...[
                if (index > 0) const SizedBox(width: 8),
                Expanded(
                  child: _profilePracticeMatchCard(
                    context,
                    practiceMatches[index],
                  ),
                ),
              ],
            ],
          ),
        ],

      ],
    );
  }

  Widget _profileRecentlyPlayedTile(
    BuildContext context,
    String gameType,
    List<GameHistoryEntry> matches,
    int playerLevel,
  ) {
    final colors = Theme.of(context).colorScheme;
    final action = _ProfileGameAction.fromHistory(gameType);
    final ordered = List<GameHistoryEntry>.from(matches)
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
    final wins = ordered.where((match) => match.result == 'win').length;
    final losses = ordered.where((match) => match.result == 'loss').length;
    final draws = ordered.where((match) => match.result == 'draw').length;
    final winRate = ordered.isEmpty
        ? 0
        : (wins / ordered.length * 100).round().clamp(0, 100);
    final practiceOnly = ordered.isNotEmpty &&
        ordered.every((match) => match.isBotMatch);
    final latest = ordered.first;
    final chronological = List<GameHistoryEntry>.from(ordered)
      ..sort((a, b) => a.playedAt.compareTo(b.playedAt));
    var streak = 0;
    var bestStreak = 0;
    for (final match in chronological) {
      if (match.result == 'win') {
        streak++;
        if (streak > bestStreak) bestStreak = streak;
      } else {
        streak = 0;
      }
    }
    final detail = practiceOnly
        ? 'Practice only · last: ${latest.result}'
        : draws == ordered.length
            ? '${ordered.length} matches · ${draws} draws'
            : bestStreak > 1
                ? '${ordered.length} matches · best streak ${bestStreak}'
                : '${ordered.length} matches · last: ${latest.result}';

    final gameIcon = switch (gameType) {
      'rajamantri' || 'raja_mantri' || 'rmcs' => LucideIcons.crown,
      'tictactoe' => LucideIcons.hash,
      'chess' => LucideIcons.chessKnight,
      _ => action.icon,
    };

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _openProfileGame(context, action, playerLevel),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: NovynIcon(
                  gameIcon,
                  color: colors.primary,
                  size: gameType == 'chess' ? 24 : 21,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            action.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.onSurface,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$winRate%',
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: winRate / 100,
                        minHeight: 4,
                        backgroundColor:
                            colors.primary.withValues(alpha: .1),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          colors.primary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _profilePracticeMatchCard(
    BuildContext context,
    GameHistoryEntry match,
  ) {
    final colors = Theme.of(context).colorScheme;
    final result = switch (match.result) {
      'win' => 'Win',
      'loss' => 'Loss',
      _ => 'Draw',
    };
    final tone = switch (match.result) {
      'win' => const Color(0xFF168B5B),
      'loss' => colors.error,
      _ => colors.primary,
    };
    final game = _ProfileGameAction.fromHistory(match.gameType).title;

    return Container(
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.fromLTRB(10, 9, 9, 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              result,
              maxLines: 1,
              style: TextStyle(
                color: tone,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            game,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedTab(BuildContext context, Color surface, Color outline) {
    final username =
        context.read<AuthService>().user?.username.trim() ?? '';
    return ProfileSavedTab(username: username);
  }


  Widget _buildActivityTab(BuildContext context, Color surface, Color outline) {
    final colors = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final periodDays = switch (_activityPeriod) {
      '24 hours' => 1,
      '7 days' => 7,
      '30 days' => 30,
      '90 days' => 90,
      _ => null,
    };

    final allActivities = <Map<String, dynamic>>[
      for (final match in _profileStats.matches)
        {
          'id': 'game:${match.id}',
          'kind': 'game',
          'createdAt': match.playedAt,
          'match': match,
        },
      for (final event in _profileActivityEvents)
        if (DateTime.tryParse(event['createdAt']?.toString() ?? '') case final date?)
          {
            'id': event['id']?.toString() ?? '',
            'kind': 'backend',
            'createdAt': date,
            'event': event,
          },
    ]..sort(
        (a, b) => (b['createdAt'] as DateTime)
            .compareTo(a['createdAt'] as DateTime),
      );

    final cutoff = periodDays == null
        ? null
        : now.subtract(Duration(days: periodDays));
    final filteredActivities = allActivities.where((activity) {
      final createdAt = activity['createdAt'] as DateTime;
      if (createdAt.isAfter(now)) return false;
      if (cutoff != null && createdAt.isBefore(cutoff)) return false;

      if (_activityFilter == 'Calls') {
        return activity['kind'] == 'backend' &&
            (activity['event'] as Map<String, dynamic>)['type'] == 'call';
      }
      if (_activityFilter == 'Games') return activity['kind'] == 'game';
      return true;
    }).toList(growable: false);

    final visibleActivities =
        filteredActivities.take(_activityVisibleCount).toList();
    final hasMore = filteredActivities.length > visibleActivities.length;

    // Group by local calendar date, then combine repeated same-day calls and
    // equivalent game results without changing the underlying activity data.
    final groupedByDay = <DateTime, Map<String, List<Map<String, dynamic>>>>{};
    for (final activity in visibleActivities) {
      final local = (activity['createdAt'] as DateTime).toLocal();
      final day = DateTime(local.year, local.month, local.day);
      final kind = activity['kind']?.toString() ?? '';
      String groupKey;
      if (kind == 'game') {
        final match = activity['match'] as GameHistoryEntry;
        groupKey = [
          'game',
          match.gameType.toLowerCase(),
          match.opponent.toLowerCase(),
          match.result.toLowerCase(),
          match.isBotMatch.toString(),
        ].join('|');
      } else {
        final event = activity['event'] as Map<String, dynamic>;
        final type = event['type']?.toString() ?? '';
        groupKey = type == 'call'
            ? [
                'call',
                event['title']?.toString().toLowerCase() ?? '',
                event['description']?.toString().toLowerCase() ?? '',
              ].join('|')
            : 'event:${activity['id']}';
      }
      final dayRows = groupedByDay.putIfAbsent(
        day,
        () => <String, List<Map<String, dynamic>>>{},
      );
      (dayRows[groupKey] ??= <Map<String, dynamic>>[]).add(activity);
    }
    final sortedDays = groupedByDay.keys.toList()
      ..sort((a, b) => b.compareTo(a));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            children: [
              _activityFilterOption(
                context,
                label: 'All',
                icon: Icons.grid_view_rounded,
              ),
              _activityFilterOption(
                context,
                label: 'Calls',
                icon: Icons.call_rounded,
              ),
              _activityFilterOption(
                context,
                label: 'Games',
                icon: Icons.sports_esports_rounded,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                'Showing activity from',
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            PopupMenuButton<String>(
              initialValue: _activityPeriod,
              onSelected: (period) => setState(() {
                _activityPeriod = period;
                _activityVisibleCount = 20;
              }),
              color: surface,
              elevation: 4,
              position: PopupMenuPosition.under,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              itemBuilder: (context) => [
                for (final period in [
                  '24 hours',
                  '7 days',
                  '30 days',
                  '90 days',
                  'All time',
                ])
                  PopupMenuItem<String>(
                    value: period,
                    child: Row(
                      children: [
                        if (_activityPeriod == period)
                          NovynIcon(Icons.check_rounded,
                              color: colors.primary, size: 18)
                        else
                          const SizedBox(width: 18),
                        const SizedBox(width: 8),
                        Text(
                          period == '24 hours'
                              ? 'Last 24 hours'
                              : period == 'All time'
                                  ? 'All time'
                                  : 'Last $period',
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: 13,
                            fontWeight: _activityPeriod == period
                                ? FontWeight.w800
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .07),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NovynIcon(
                      Icons.calendar_month_rounded,
                      color: colors.primary,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _activityPeriod == '24 hours'
                          ? 'Last 24 hours'
                          : _activityPeriod == 'All time'
                              ? 'All time'
                              : 'Last $_activityPeriod',
                      style: TextStyle(
                        color: colors.primary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 3),
                    NovynIcon(
                      Icons.keyboard_arrow_down_rounded,
                      color: colors.primary,
                      size: 15,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_profileStatsLoading)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: CircularProgressIndicator(color: colors.primary),
            ),
          )
        else if (filteredActivities.isEmpty)
          _profileEmptyState(
            context,
            surface,
            outline,
            icon: _activityFilter == 'Calls'
                ? Icons.call_outlined
                : _activityFilter == 'Games'
                    ? Icons.sports_esports_outlined
                    : Icons.history_rounded,
            title: _activityFilter == 'Calls'
                ? 'No calls in this period'
                : _activityFilter == 'Games'
                    ? 'No games in this period'
                    : 'No activity in this period',
            subtitle: _activityPeriod == 'All time'
                ? 'Your calls, game matches, chats and connections will appear here.'
                : 'Try a longer time period to see older activity.',
          )
        else ...[
          for (final day in sortedDays) ...[
            Text(
              _activityDateLabel(day),
              style: TextStyle(
                color: colors.onSurfaceVariant,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(
                children: [
                  for (final row in groupedByDay[day]!.values) ...[
                    _buildActivityRow(
                      context,
                      row.first,
                      count: row.length,
                    ),
                    if (row != groupedByDay[day]!.values.last)
                      const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (hasMore)
            Center(
              child: TextButton(
                onPressed: () => setState(
                  () => _activityVisibleCount += 20,
                ),
                style: TextButton.styleFrom(
                  foregroundColor: colors.primary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 7,
                  ),
                ),
                child: const Text(
                  'Load more',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _activityFilterOption(
    BuildContext context, {
    required String label,
    required IconData icon,
  }) {
    final colors = Theme.of(context).colorScheme;
    final selected = _activityFilter == label;
    return Expanded(
      child: Material(
        color: selected ? colors.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () => setState(() {
            _activityFilter = label;
            _activityVisibleCount = 20;
          }),
          child: SizedBox(
            height: 42,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                NovynIcon(
                  icon,
                  size: 17,
                  color: selected ? colors.onPrimary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? colors.onPrimary : colors.onSurfaceVariant,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _activityDateLabel(DateTime day) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return '${day.day} ${months[day.month - 1]}';
  }

  Widget _buildActivityRow(
    BuildContext context,
    Map<String, dynamic> activity, {
    int count = 1,
  }) {
    if (activity['kind'] == 'game') {
      return _profileActivityGameRow(
        context,
        activity['match'] as GameHistoryEntry,
        count: count,
      );
    }
    final event = activity['event'] as Map<String, dynamic>;
    if (event['type'] == 'call') {
      return _profileActivityCallRow(context, event, count: count);
    }
    return _profileActivityEventRow(context, event);
  }

  Widget _profileActivityCallRow(
    BuildContext context,
    Map<String, dynamic> event, {
    int count = 1,
  }) {
    final colors = Theme.of(context).colorScheme;
    final title = event['title']?.toString().trim() ?? 'Voice call';
    final normalized = title.toLowerCase();
    final isMissed = normalized.startsWith('missed');
    final isOutgoing = normalized.startsWith('outgoing');
    final isVideo = normalized.contains('video');
    final tone = isMissed ? colors.error : colors.primary;
    final icon = isMissed
        ? Icons.call_missed_rounded
        : isOutgoing
            ? Icons.call_made_rounded
            : Icons.call_received_rounded;
    final description = event['description']?.toString().trim() ?? '';
    final peer = _activityPeerName(description);
    final detail = count > 1
        ? '$count ${isOutgoing ? 'outgoing' : isMissed ? 'missed' : 'incoming'} '
            '${isVideo ? 'video' : 'voice'} calls'
        : title.isEmpty
            ? (isVideo ? 'Video call' : 'Voice call')
            : title;

    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: tone.withValues(alpha: .11),
            borderRadius: BorderRadius.circular(15),
          ),
          alignment: Alignment.center,
          child: NovynIcon(
            isVideo ? Icons.videocam_rounded : icon,
            color: tone,
            size: 22,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                peer,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          'Call ›',
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  String _activityPeerName(String description) {
    final value = description.trim();
    if (!value.startsWith('@')) return value.isEmpty ? 'Activity' : value;
    final username = value.substring(1).trim();
    if (username.isEmpty) return 'Unknown contact';
    try {
      final contact = context.read<SocketService>().contacts.findUser(username);
      final name = contact?.name.trim() ?? '';
      if (name.isNotEmpty) return name;
    } catch (_) {
      // The saved activity label remains useful when the contact cache is cold.
    }
    return username;
  }

  Widget _profileActivityGameRow(
    BuildContext context,
    GameHistoryEntry match, {
    int count = 1,
  }) {
    final colors = Theme.of(context).colorScheme;
    final result = match.result.toLowerCase();
    final isWin = result == 'win';
    final isDraw = result == 'draw';
    final tone = isWin
        ? const Color(0xFF218C61)
        : isDraw
            ? colors.primary
            : colors.error;
    final normalized = match.gameType
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    final game = switch (normalized) {
      'tictactoe' => 'Tic-Tac-Toe',
      'rps' || 'rockpaperscissors' => 'Rock Paper Scissors',
      'chess' => 'Chess',
      'rajamantri' || 'rmcs' => 'Raja Mantri',
      _ => 'Game',
    };
    final icon = switch (normalized) {
      'rajamantri' || 'rmcs' => LucideIcons.crown,
      'tictactoe' => LucideIcons.hash,
      'chess' => LucideIcons.chessKnight,
      _ => Icons.sports_esports_rounded,
    };
    final practice = match.isBotMatch ? ' · Practice' : '';
    final subtitle = 'vs ${match.opponent}$practice';
    final resultLabel = isWin ? 'Win' : isDraw ? 'Draw' : 'Loss';

    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: tone.withValues(alpha: .11),
            borderRadius: BorderRadius.circular(15),
          ),
          alignment: Alignment.center,
          child: NovynIcon(icon, color: tone, size: 22),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                count > 1 ? '$game ×$count' : game,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isWin || result == 'loss' ? tone : colors.onSurface,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          resultLabel,
          style: TextStyle(
            color: isWin ? tone : colors.onSurfaceVariant,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _profileActivityEventRow(
    BuildContext context,
    Map<String, dynamic> event,
  ) {
    final colors = Theme.of(context).colorScheme;
    final type = event['type']?.toString() ?? '';
    final title = event['title']?.toString().trim() ?? 'Activity';
    final description = event['description']?.toString().trim() ?? '';
    final icon = switch (type) {
      'message' => Icons.chat_bubble_outline_rounded,
      'friend' => Icons.person_add_alt_1_rounded,
      'group' => Icons.groups_2_outlined,
      _ => Icons.history_rounded,
    };
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(15),
          ),
          alignment: Alignment.center,
          child: NovynIcon(icon, color: colors.primary, size: 22),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _profileEmptyState(
    BuildContext context,
    Color surface,
    Color outline, {
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 21),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: outline),
      ),
      child: Column(
        children: [
          NovynIcon(icon, color: colors.primary, size: 27),
          const SizedBox(height: 8),
          Text(title,
              style: TextStyle(color: colors.onSurface, fontSize: 14, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11.5, height: 1.4)),
        ],
      ),
    );
  }

  Widget _buildQuickToggle(
    BuildContext context,
    SettingsService settings,
    String id, {
    bool expanded = false,
  }) {
    switch (id) {
      case 'app_lock':
        return _SettingsQuickToggle(
          title: 'App Lock',
          activeIcon: Icons.lock_rounded,
          inactiveIcon: Icons.lock_open_rounded,
          value: settings.appLockEnabled,
          onChanged: (value) => _toggleAppLock(context, settings, value),
          showBusyIndicator: false,
          expanded: expanded,
        );
      case 'do_not_disturb':
        return _SettingsQuickToggle(
          title: 'DND',
          activeIcon: Icons.notifications_off_rounded,
          inactiveIcon: Icons.notifications_off_rounded,
          value: settings.doNotDisturbEnabled,
          onChanged: settings.setDoNotDisturbEnabled,
          showBusyIndicator: false,
          expanded: expanded,
        );
      case 'read_receipts':
        return _SettingsQuickToggle(
          title: 'Read Receipts',
          activeIcon: Icons.done_all_rounded,
          inactiveIcon: Icons.done_rounded,
          value: settings.readReceipts,
          onChanged: (value) => _saveQuickToggleAccountSetting(
            context, settings, 'readReceiptsEnabled', value, settings.setReadReceipts,
          ),
          expanded: expanded,
        );
      case 'in_app_sounds':
        return _SettingsQuickToggle(
          title: 'In-App Sounds',
          activeIcon: Icons.volume_up_outlined,
          inactiveIcon: Icons.volume_off_outlined,
          value: settings.inAppSounds,
          onChanged: settings.setInAppSounds,
          expanded: expanded,
        );
      case 'in_app_vibration':
        return _SettingsQuickToggle(
          title: 'In-App Vibration',
          activeIcon: Icons.vibration_rounded,
          inactiveIcon: Icons.mobile_off_rounded,
          value: settings.inAppVibration,
          onChanged: settings.setInAppVibration,
          expanded: expanded,
        );
      case 'group_notifications':
        return _SettingsQuickToggle(
          title: 'Notifications',
          activeIcon: Icons.notifications_none_rounded,
          inactiveIcon: Icons.notifications_off_outlined,
          value: settings.groupNotifications,
          onChanged: (value) => _saveQuickToggleAccountSetting(
            context, settings, 'groupNotificationsEnabled', value, settings.setGroupNotifications,
          ),
          expanded: expanded,
        );
      case 'dark_mode':
        final isDark = settings.themeMode == ThemeMode.dark;
        return _SettingsQuickToggle(
          title: 'Dark',
          activeIcon: Icons.dark_mode_rounded,
          inactiveIcon: Icons.light_mode_rounded,
          value: isDark,
          onChanged: (value) => settings.setThemeMode(
            value ? ThemeMode.dark : ThemeMode.light,
          ),
          showBusyIndicator: false,
          expanded: expanded,
        );
      case 'stealth_mode':
        return _SettingsQuickToggle(
          title: 'Stealth',
          activeIcon: LucideIcons.hatGlasses,
          inactiveIcon: Icons.visibility_outlined,
          value: settings.stealthModeEnabled,
          onChanged: (value) => _toggleStealthMode(context, settings, value),
          showBusyIndicator: false,
          expanded: expanded,
        );
      case 'last_seen':
        return _SettingsQuickAction(
          title: 'Last Seen',
          icon: Icons.visibility_off_outlined,
          onTap: () => Navigator.of(context).push(
            NovynPageRoute<void>(
              child: const SecurityPrivacyScreen(),
              settingsPage: true,
            ),
          ),
        );
      case 'typing_status':
        return _SettingsQuickAction(
          title: 'Typing',
          icon: Icons.chat_bubble_outline_rounded,
          onTap: () => Navigator.of(context).push(
            NovynPageRoute<void>(
              child: const SecurityPrivacyScreen(),
              settingsPage: true,
            ),
          ),
        );
      case 'screen_lock':
        return _SettingsQuickAction(
          title: 'Screen Lock',
          icon: Icons.shield_outlined,
          onTap: () => Navigator.of(context).push(
            NovynPageRoute<void>(
              child: const SecurityPrivacyScreen(),
              settingsPage: true,
            ),
          ),
        );
      case 'calls':
        return _SettingsQuickAction(
          title: 'Calls',
          icon: Icons.call_outlined,
          onTap: () => Navigator.of(context).push(
            NovynPageRoute<void>(
              child: const NotificationSettingsScreen(),
              settingsPage: true,
            ),
          ),
        );
      case 'wifi_downloads':
        return _SettingsQuickAction(
          title: 'Wi-Fi',
          icon: Icons.wifi,
          vectorIconType: QuickToggleVectorIconType.wifi,
          onTap: () => Navigator.of(context).push(
            NovynPageRoute<void>(
              child: const DataStorageScreen(),
              settingsPage: true,
            ),
          ),
        );
      case 'auto_download':
        return _SettingsQuickAction(
          title: 'Auto Download',
          icon: Icons.file_download_rounded,
          vectorIconType: QuickToggleVectorIconType.autoDownload,
          onTap: () => Navigator.of(context).push(
            NovynPageRoute<void>(
              child: const DataStorageScreen(),
              settingsPage: true,
            ),
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Future<void> _saveQuickToggleAccountSetting(
    BuildContext context,
    SettingsService settings,
    String key,
    bool value,
    Future<void> Function(bool) saveLocal,
  ) async {
    try {
      final result = await context.read<SocketService>().updateAccountSettings({key: value});
      if (result['ok'] != true) {
        throw StateError(result['message']?.toString() ?? 'The setting was not saved.');
      }
      await saveLocal(value);
    } catch (error) {
      if (context.mounted) {
        NovynAlert.show(context, 'Could not save setting: $error', isError: true);
      }
    }
  }

  Future<void> _toggleStealthMode(
    BuildContext context,
    SettingsService settings,
    bool enabled,
  ) async {
    final previous = settings.stealthModeEnabled;

    // Persist the optimistic local state, then return control to the toggle.
    // Server acknowledgement must never hold the switch animation or input.
    try {
      await settings.setStealthMode(enabled);
    } catch (error) {
      if (!context.mounted) return;
      NovynAlert.show(
        context,
        'Could not save Stealth Mode on this device: $error',
        isError: true,
      );
      return;
    }

    final revision = settings.stealthModeRevision;
    final socket = context.read<SocketService>();
    unawaited(
      _syncStealthModeInBackground(
        context,
        settings,
        socket,
        enabled,
        previous,
        revision,
      ),
    );
  }

  Future<void> _syncStealthModeInBackground(
    BuildContext context,
    SettingsService settings,
    SocketService socket,
    bool enabled,
    bool previous,
    int revision,
  ) async {
    try {
      await socket.updateStealthMode(enabled);

      // Ignore stale acknowledgements if the user has already changed the
      // switch again while the earlier request was still in flight.
      if (!context.mounted ||
          settings.stealthModeRevision != revision ||
          settings.stealthModeEnabled != enabled) {
        return;
      }

      NovynAlert.show(
        context,
        enabled
            ? 'Screenshots are blocked in chats.'
            : 'Screenshots are allowed in chats again.',
        title: enabled ? 'Stealth Mode on' : 'Stealth Mode off',
        icon: Icons.visibility_off_rounded,
        tone: NovynAlertTone.violet,
      );
    } catch (error) {
      // Roll back only the exact change that failed. A newer user choice is
      // never overwritten by a delayed response from an older request.
      if (settings.stealthModeRevision != revision ||
          settings.stealthModeEnabled != enabled) {
        return;
      }

      try {
        await settings.setStealthMode(previous);
      } catch (rollbackError) {
        debugPrint('[NovynSecurity] Stealth Mode rollback failed: $rollbackError');
      }

      if (!context.mounted) return;
      NovynAlert.show(
        context,
        'Could not sync Stealth Mode: $error',
        isError: true,
      );
    }
  }

  Future<void> _toggleAppLock(
    BuildContext context,
    SettingsService settings,
    bool enabled,
  ) async {
    if (enabled) {
      if (settings.appLockPin == null) {
        final configured = await Navigator.push<bool>(
          context,
          NovynPageRoute<bool>(child: const SetupPinScreen(), settingsPage: true),
        );
        if (configured != true || !context.mounted) return;
      }
      try {
        // Disable the account-level push preview before turning on the local
        // App Lock so message content is not exposed by system notifications.
        await settings.setMessagePreview(false);
        final result = await context.read<SocketService>().updateAccountSettings({
          'messagePreviewEnabled': false,
        });
        if (result['ok'] != true) {
          throw StateError(
            result['message']?.toString() ?? 'Could not hide message previews.',
          );
        }
        await settings.setAppLockEnabled(true);
        if (context.mounted) {
          NovynAlert.show(
            context,
            'App Lock is on and message previews are hidden.',
            title: 'App Lock enabled',
            icon: Icons.lock_rounded,
            tone: NovynAlertTone.success,
          );
        }
      } catch (error) {
        if (context.mounted) {
          NovynAlert.show(context, 'Could not enable App Lock: $error', isError: true);
        }
      }
    } else {
      final verified = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => const SetupPinScreen(isVerifyingOnly: true),
        ),
      );
      if (verified != true || !context.mounted) return;

      await settings.setAppLockEnabled(false);
      if (context.mounted) {
        NovynAlert.show(
          context,
          'App Lock disabled. Message previews remain off until you enable them again.',
          title: 'App Lock off',
          icon: Icons.lock_open_rounded,
          tone: NovynAlertTone.neutral,
        );
      }
    }
  }


  void _showSettingsSearch(BuildContext context, SettingsService settings) {
    final controller = TextEditingController();
    final items = <Map<String, dynamic>>[
      {'title': 'Appearance', 'subtitle': 'Theme, colours and text size', 'icon': Icons.palette_outlined, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const AppearanceScreen(), settingsPage: true))},
      {'title': 'Sound & Vibration', 'subtitle': 'Ringtones and haptics', 'icon': Icons.volume_up_outlined, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const SoundVibrationScreen(), settingsPage: true))},
      {'title': 'Notifications', 'subtitle': 'Messages and call alerts', 'icon': Icons.notifications_none_rounded, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const NotificationSettingsScreen(), settingsPage: true))},
      {'title': 'Discover & Feeds', 'subtitle': 'Manage Discover sections and rooms', 'icon': Icons.tune_rounded, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: ManageFeedsScreen(accountKey: context.read<AuthService?>()?.user?.username ?? 'guest'), settingsPage: true))},
      {'title': 'Language & Region', 'subtitle': 'App language and region', 'icon': Icons.language_rounded, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const LanguageRegionScreen(), settingsPage: true))},
      {'title': 'Chat Settings', 'subtitle': 'Chat behavior and backup & restore', 'icon': Icons.chat_bubble_outline_rounded, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const ChatSettingsScreen(), settingsPage: true))},
      {'title': 'Data & Storage', 'subtitle': 'Storage usage and downloads', 'icon': LucideIcons.hardDrive, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const DataStorageScreen(), settingsPage: true))},
      {'title': 'Accessibility', 'subtitle': 'Make Novyn easier to use', 'icon': Icons.accessibility_new_rounded, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const AccessibilityScreen(), settingsPage: true))},
      {'title': 'Security & Privacy', 'subtitle': 'Privacy and account protection', 'icon': Icons.shield_outlined, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const SecurityPrivacyScreen(), settingsPage: true))},
      {'title': 'QR Code', 'subtitle': 'Share your Novyn profile', 'icon': Icons.qr_code_2_rounded, 'open': () => _showQRCode(context)},
      {'title': 'Help & Support', 'subtitle': 'FAQs and get help', 'icon': Icons.help_outline_rounded, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const HelpSupportScreen(), settingsPage: true))},
      {'title': 'Send Feedback', 'subtitle': 'Share ideas, report bugs or rate Novyn', 'icon': Icons.rate_review_outlined, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const FeedbackScreen(), settingsPage: true))},
      {'title': 'About Novyn', 'subtitle': 'App information and credits', 'icon': Icons.info_outline_rounded, 'open': () => Navigator.push(context, NovynPageRoute<void>(child: const AboutNovynScreen(), settingsPage: true))},
    ];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final query = controller.text.trim().toLowerCase();
          final filtered = items.where((item) =>
            (item['title'] as String).toLowerCase().contains(query) ||
            (item['subtitle'] as String).toLowerCase().contains(query)).toList();
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(sheetContext).viewInsets.bottom),
            child: Container(
              height: MediaQuery.of(sheetContext).size.height * 0.78,
              decoration: BoxDecoration(
                color: NovynTheme.cardBg(sheetContext),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border.all(color: Theme.of(sheetContext).colorScheme.outlineVariant),
              ),
              child: Column(children: [
                const SizedBox(height: 12),
                Container(width: 42, height: 4, decoration: BoxDecoration(color: Theme.of(sheetContext).colorScheme.onSurface.withValues(alpha: .2), borderRadius: BorderRadius.circular(4))),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                  child: TextField(
                    controller: controller,
                    autofocus: true,
                    onChanged: (_) => setSheetState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Search settings...',
                      prefixIcon: const NovynIcon(Icons.search_rounded),
                      filled: true,
                      fillColor: Theme.of(sheetContext).colorScheme.surfaceContainerHighest.withValues(alpha: .45),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                    ? Center(child: Text('No settings found', style: Theme.of(sheetContext).textTheme.bodyMedium?.copyWith(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant)))
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => Divider(height: 1, color: Theme.of(sheetContext).dividerColor),
                        itemBuilder: (_, index) {
                          final item = filtered[index];
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            leading: Container(
                              width: 42, height: 42,
                              decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withValues(alpha: .12), borderRadius: BorderRadius.circular(13)),
                              child: NovynIcon(item['icon'] as IconData, color: Theme.of(context).colorScheme.primary),
                            ),
                            title: Text(item['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(item['subtitle'] as String),
                            trailing: const NovynIcon(Icons.chevron_right_rounded),
                            onTap: () {
                              Navigator.pop(sheetContext);
                              (item['open'] as VoidCallback)();
                            },
                          );
                        },
                      ),
                ),
              ]),
            ),
          );
        },
      ),
    ).whenComplete(controller.dispose);
  }

  void _showAboutNovyn(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        icon: NovynIcon(Icons.hub_rounded, color: Theme.of(context).colorScheme.primary, size: 38),
        title: const Text('Novyn'),
        content: const Text('Your space, your people.\\n\\nA place to stay connected with the people who matter.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        ],
      ),
    );
  }

  void _showComingSoon(BuildContext context, String feature) {
    NovynAlert.show(context, '$feature — coming soon!', title: 'Coming soon', icon: Icons.hourglass_top_rounded, tone: NovynAlertTone.neutral);
  }

  void _showHelpSupport(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Help & Support', style: TextStyle(fontWeight: FontWeight.bold)),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Need help? Here are some ways to get support:'),
            SizedBox(height: 16),
            Text('• Check our FAQ section'),
            Text('• Contact support team'),
            Text('• Join our community forum'),
            Text('• Report bugs or issues'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _showComingSoon(context, 'Contact Support');
            },
            child: const Text('Contact Support', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showTermsOfService(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Terms of Service', style: TextStyle(fontWeight: FontWeight.bold)),
        content: const SingleChildScrollView(
          child: Text(
            'By using Novyn, you agree to our terms of service. '
            'These terms govern your use of our messaging platform and services. '
            'Please read them carefully.\n\n'
            'Key points:\n'
            '• Respect other users\n'
            '• Don\'t share inappropriate content\n'
            '• Protect your account security\n'
            '• Report violations\n\n'
            'For the complete terms, visit our website.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  void _showPrivacyPolicy(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Privacy Policy', style: TextStyle(fontWeight: FontWeight.bold)),
        content: const SingleChildScrollView(
          child: Text(
            'Your privacy is important to us. This policy explains how we collect, '
            'use, and protect your personal information.\n\n'
            'What we collect:\n'
            '• Account information\n'
            '• Messages and media\n'
            '• Usage analytics\n'
            '• Device information\n\n'
            'How we protect your data:\n'
            '• End-to-end encryption\n'
            '• Secure servers\n'
            '• Limited data retention\n'
            '• No selling to third parties\n\n'
            'For detailed information, visit our website.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context, AuthService auth) async {
    final user = auth.user;
    final username = user?.username.trim() ?? '';
    final displayName = user?.displayName.trim() ?? '';
    final dark = Theme.of(context).brightness == Brightness.dark;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: dark ? const Color(0xFF17192B) : Colors.white,
      barrierColor: Colors.black.withValues(alpha: .52),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(36)),
      ),
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final ink = dark ? const Color(0xFFF5F4FF) : const Color(0xFF1D1D3B);
        final muted = dark ? const Color(0xFFB8B8D2) : const Color(0xFF626282);
        const removed = Color(0xFFD0440B);
        const safe = Color(0xFF087F75);
        final panel = dark ? const Color(0xFF24243B) : const Color(0xFFF5F3FC);
        final warningBg = dark ? const Color(0xFF3B3021) : const Color(0xFFFFF3D6);

        Widget impactRow(IconData icon, String title, Color tone) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: dark ? .18 : .10),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: NovynIcon(icon, color: tone, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: ink,
                      fontSize: 15.5,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        Widget sectionCard(String title, Color tone, List<Widget> rows) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 5),
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(26),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 1, bottom: 11),
                  child: Text(
                    title.toUpperCase(),
                    style: TextStyle(
                      color: tone,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                    ),
                  ),
                ),
                ...rows,
              ],
            ),
          );
        }

        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * .84,
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                18,
                10,
                18,
                18 + MediaQuery.of(sheetContext).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 5,
                      decoration: BoxDecoration(
                        color: dark ? const Color(0xFF55516F) : const Color(0xFFCDC9EA),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFE9DD),
                          borderRadius: BorderRadius.circular(19),
                        ),
                        child: const NovynIcon(Icons.logout_rounded, color: removed, size: 27),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Log out?',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                color: ink,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -.7,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              username.isEmpty
                                  ? 'You are signing out of this device'
                                  : '${displayName.isEmpty ? username : displayName} · @$username',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: muted, fontSize: 13.5, fontWeight: FontWeight.w500),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  sectionCard('Removed from this device', removed, [
                    impactRow(Icons.chat_bubble_outline_rounded, 'Local chats and offline history', removed),
                    impactRow(Icons.photo_library_outlined, 'Downloads and restored media', removed),
                    impactRow(Icons.key_rounded, 'This device’s sign-in session', removed),
                  ]),
                  const SizedBox(height: 14),
                  sectionCard('Stays safe', safe, [
                    impactRow(Icons.person_add_alt_1_rounded, 'Your account, profile and friends', safe),
                    impactRow(Icons.cloud_done_outlined, 'Backups and exported media', safe),
                    impactRow(Icons.sync_rounded, 'Server messages, synced on sign-in', safe),
                  ]),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    decoration: BoxDecoration(
                      color: warningBg,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Row(
                      children: [
                        const NovynIcon(Icons.info_outline_rounded, color: Color(0xFF895400), size: 21),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Back up first for an offline copy. Unsent messages can’t be recovered.',
                            style: TextStyle(
                              color: dark ? const Color(0xFFFFDCA5) : const Color(0xFF805000),
                              fontSize: 13.5,
                              height: 1.35,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(sheetContext, false),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: ink,
                            side: BorderSide(color: dark ? const Color(0xFF77719F) : const Color(0xFFC9C5E9), width: 1.5),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: const StadiumBorder(),
                          ),
                          child: const Text('Cancel', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.pop(sheetContext, true),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFC92F2F),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: const StadiumBorder(),
                          ),
                          child: const Text('Log out', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (confirmed != true || !context.mounted) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
                const SizedBox(height: 20),
                const Text('Logging out…', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 7),
                Text(
                  'Clearing local chats and securing your account',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).textTheme.bodySmall?.color?.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    try {
      await auth.logout();
    } finally {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    if (context.mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        NovynPageRoute<void>(child: const OnboardingScreen()),
        (_) => false,
      );
    }
  }

  void _showQRCode(BuildContext context) {
    final auth = context.read<AuthService>();
    final username = auth.user?.username ?? 'user';
    final profileUrl = Uri(scheme: 'novyn', host: 'user', pathSegments: [username.trim()]).toString();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? const Color(0xFFF7F8FC) : const Color(0xFF172033);
    final muted = isDark ? const Color(0xFFA8B1C4) : const Color(0xFF647087);
    final panel = isDark ? const Color(0xFF191F30) : const Color(0xFFF4F6FB);
    final accent = Theme.of(context).colorScheme.primary;

    Future<void> showFeedback(String message) async {
      if (!context.mounted) return;
      NovynAlert.show(context, message, isError: message.toLowerCase().contains('could not') || message.toLowerCase().contains('failed'));
    }

    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
        child: Container(
          constraints: BoxConstraints(maxWidth: 420, maxHeight: MediaQuery.of(dialogContext).size.height * 0.88),
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF111827) : Colors.white,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFDCE3EF)),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.12), blurRadius: 34, offset: const Offset(0, 18)),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42, height: 42,
                      decoration: BoxDecoration(color: accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                      child: NovynIcon(Icons.qr_code_2_rounded, color: accent, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('My QR code', style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 20, fontWeight: FontWeight.w900, color: foreground)),
                        const SizedBox(height: 2),
                        Text('Let people find you on Novyn', style: TextStyle(fontSize: 12, color: muted, fontWeight: FontWeight.w500)),
                      ]),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: NovynIcon(Icons.close_rounded, color: muted),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(25),
                    border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFE3E8F1)),
                  ),
                  child: Column(children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                      child: QrImageView(
                        data: profileUrl,
                        version: QrVersions.auto,
                        size: 214,
                        backgroundColor: Colors.white,
                        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Color(0xFF172033)),
                        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Color(0xFF172033)),
                        errorCorrectionLevel: QrErrorCorrectLevel.H,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text('@$username', style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 19, fontWeight: FontWeight.w900, color: foreground)),
                    const SizedBox(height: 5),
                    Text('Scan this code to open your profile', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: muted)),
                  ]),
                ),
                const SizedBox(height: 18),
                Row(children: [
                  Expanded(child: _QRActionButton(
                    icon: Icons.copy_rounded,
                    label: 'Copy link',
                    onTap: () async {
                      await Clipboard.setData(ClipboardData(text: profileUrl));
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                      await showFeedback('Profile link copied');
                    },
                  )),
                  const SizedBox(width: 10),
                  Expanded(child: _QRActionButton(
                    icon: Icons.share_rounded,
                    label: 'Share',
                    primary: true,
                    onTap: () async {
                      await Share.share(profileUrl, subject: 'Connect with me on Novyn');
                    },
                  )),
                ]),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        final painter = QrPainter(
                          data: profileUrl,
                          version: QrVersions.auto,
                          errorCorrectionLevel: QrErrorCorrectLevel.H,
                          gapless: true,
                          color: const Color(0xFF172033),
                          emptyColor: Colors.white,
                        );
                        final bytes = await painter.toImageData(1024, format: ImageByteFormat.png);
                        if (bytes == null) throw Exception('Could not render QR image');
                        final hasGalleryAccess = await Gal.hasAccess();
                        if (!hasGalleryAccess) {
                          final granted = await Gal.requestAccess();
                          if (!granted) throw Exception('Gallery permission denied');
                        }
                        await Gal.putImageBytes(bytes.buffer.asUint8List(), album: 'Novyn');
                        await showFeedback('QR code saved to gallery');
                      } catch (error) {
                        await showFeedback('Could not save QR code. Please allow gallery access.');
                      }
                    },
                    icon: const NovynIcon(Icons.download_rounded, size: 18),
                    label: const Text('Save QR image'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: foreground,
                      side: BorderSide(color: isDark ? Colors.white24 : const Color(0xFFD5DDEA)),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text('Your QR code contains only your public profile link.', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showBackupOptions(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Backup Options', style: TextStyle(fontWeight: FontWeight.bold)),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Choose what to backup:'),
            SizedBox(height: 16),
            Text('✓ Messages and chats'),
            Text('✓ Media files'),
            Text('✓ Settings and preferences'),
            Text('✓ Contact list'),
            SizedBox(height: 16),
            Text(
              'Backups are encrypted and stored securely.',
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _showComingSoon(context, 'Backup');
            },
            child: const Text('Start Backup', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Color _getStatusColor(String status) {
    switch (status.trim().toLowerCase()) {
      case 'online':
        return const Color(0xFF10B981);
      case 'away':
        return const Color(0xFFF59E0B);
      case 'busy':
        return const Color(0xFFEC4899);
      case 'invisible':
        return const Color(0xFF64748B);
      default:
        return const Color(0xFF10B981);
    }
  }

  String _getThemeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return 'System default';
      case ThemeMode.light:
        return 'Light mode';
      case ThemeMode.dark:
        return 'Dark mode';
    }
  }

  void _showAppearanceDialog(BuildContext context, SettingsService settings) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (context) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Center(
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              width: MediaQuery.of(context).size.width * 0.85,
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: isDark 
                    ? const Color(0xFF1A1D2B).withValues(alpha: 0.9) 
                    : Colors.white.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(32),
                border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 40,
                    offset: const Offset(0, 20),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      colors: [Color(0xFFE0E0E0), Color(0xFFBDBDBD)],
                    ).createShader(bounds),
                    child: const Text(
                      'Appearance',
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  _ThemeOption(
                    label: 'System Default',
                    icon: Icons.brightness_auto_rounded,
                    iconColor: const Color(0xFFE0E0E0),
                    isSelected: settings.themeMode == ThemeMode.system,
                    onTap: () {
                      HapticService.vibrate(NovynHapticType.selection);
                      settings.setThemeMode(ThemeMode.system);
                      Navigator.pop(context);
                    },
                  ),
                  const SizedBox(height: 12),
                  _ThemeOption(
                    label: 'Light Mode',
                    icon: Icons.light_mode_rounded,
                    iconColor: const Color(0xFFF59E0B),
                    isSelected: settings.themeMode == ThemeMode.light,
                    onTap: () {
                      HapticService.vibrate(NovynHapticType.selection);
                      settings.setThemeMode(ThemeMode.light);
                      Navigator.pop(context);
                    },
                  ),
                  const SizedBox(height: 12),
                  _ThemeOption(
                    label: 'Dark Mode',
                    icon: Icons.dark_mode_rounded,
                    iconColor: const Color(0xFF8B5CF6),
                    isSelected: settings.themeMode == ThemeMode.dark,
                    onTap: () {
                      HapticService.vibrate(NovynHapticType.selection);
                      settings.setThemeMode(ThemeMode.dark);
                      Navigator.pop(context);
                    },
                  ),
                  const SizedBox(height: 28),
                  _AuroraDialogButton(
                    label: 'Close',
                    onTap: () => Navigator.pop(context),
                    isSecondary: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Aurora Support Widgets ─────────────────────────────────────────────────


class _StatusDot extends StatelessWidget {
  final String label;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;

  const _StatusDot({
    required this.label,
    required this.color,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticService.vibrate(NovynHapticType.selection);
        onTap();
      },
      child: Container(
        width: 65,
        padding: const EdgeInsets.symmetric(vertical: 8),
        color: Colors.transparent,
        child: Column(
          children: [
            // Glowing Dot
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: isSelected ? 14 : 10,
              height: isSelected ? 14 : 10,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                boxShadow: isSelected
                    ? [BoxShadow(color: color.withValues(alpha: 0.4), blurRadius: 10, spreadRadius: 2)]
                    : [],
                border: isSelected ? Border.all(color: Colors.white, width: 2) : null,
              ),
            ),
            const SizedBox(height: 8),
            // Label
            Text(
              label,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 10,
                fontWeight: isSelected ? FontWeight.w900 : FontWeight.w600,
                color: isSelected ? color : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


class _InnovationTopEditIcon extends StatefulWidget {
  const _InnovationTopEditIcon();
  @override
  State<_InnovationTopEditIcon> createState() => _InnovationTopEditIconState();
}

class _InnovationTopEditIconState extends State<_InnovationTopEditIcon> with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return CustomPaint(
          size: const Size(20, 20),
          painter: _InnovationTopEditPainter(progress: _controller.value),
        );
      },
    );
  }
}

class _InnovationTopEditPainter extends CustomPainter {
  final double progress;
  _InnovationTopEditPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final color = const Color(0xFFBDBDBD);
    
    // 1. Core Node
    final corePaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 1);
    canvas.drawCircle(center, 2.5, corePaint);
    canvas.drawCircle(center, 1, Paint()..color = Colors.white);

    // 2. Orbiting Particles
    final orbitPaint = Paint()
      ..color = color.withValues(alpha: 0.6)
      ..style = PaintingStyle.fill;

    for (int i = 0; i < 3; i++) {
      final angle = (progress * 2 * math.pi) + (i * (2 * math.pi / 3));
      final radius = 6.0 + (math.sin(progress * 4 * math.pi + i) * 1.5);
      final pPos = Offset(
        center.dx + radius * math.cos(angle),
        center.dy + radius * math.sin(angle),
      );
      
      canvas.drawCircle(pPos, 1.2, orbitPaint);
      if (i == 0) {
        // Add a tiny trail for one particle
        canvas.drawCircle(pPos, 3, Paint()..color = color.withValues(alpha: 0.2)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
      }
    }

    // 3. Geometric Outer Ring (Faint)
    final ringPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5;
    canvas.drawCircle(center, 8, ringPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class _GradientBorderPainter extends CustomPainter {
  final double radius;
  final Gradient gradient;

  _GradientBorderPainter({required this.radius, required this.gradient});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = gradient.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _InnovationEditIcon extends StatefulWidget {
  const _InnovationEditIcon();
  @override
  State<_InnovationEditIcon> createState() => _InnovationEditIconState();
}

class _InnovationEditIconState extends State<_InnovationEditIcon> with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return CustomPaint(
          size: const Size(24, 24),
          painter: _InnovationEditPainter(progress: _controller.value),
        );
      },
    );
  }
}

class _InnovationEditPainter extends CustomPainter {
  final double progress;
  _InnovationEditPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;

    final glowPaint = Paint()
      ..color = const Color(0xFFBDBDBD).withValues(alpha: 0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);

    final path = Path();
    // Quill Body (Sharp & Futuristic)
    path.moveTo(size.width * 0.2, size.height * 0.8);
    path.lineTo(size.width * 0.5, size.height * 0.5);
    path.lineTo(size.width * 0.8, size.height * 0.1);
    
    // Feather Detailing
    path.moveTo(size.width * 0.5, size.height * 0.5);
    path.quadraticBezierTo(size.width * 0.7, size.height * 0.4, size.width * 0.6, size.height * 0.2);
    
    canvas.drawPath(path, glowPaint);
    canvas.drawPath(path, paint);

    // Ink Node (Glowing Tip)
    final tipPos = Offset(size.width * 0.2, size.height * 0.8);
    final pulse = 2 + (progress * 2);
    canvas.drawCircle(tipPos, pulse, Paint()..color = const Color(0xFFBDBDBD));
    canvas.drawCircle(tipPos, 1, Paint()..color = Colors.white);

    // Floating Ink Particles
    for (int i = 0; i < 3; i++) {
      final pPos = Offset(
        size.width * 0.4 + (math.sin(progress * 2 * math.pi + i) * 3),
        size.height * 0.4 + (math.cos(progress * 2 * math.pi + i) * 3),
      );
      canvas.drawCircle(pPos, 0.8, Paint()..color = Colors.white.withValues(alpha: 0.6));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class _AuroraMenuCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final Color iconColor;

  const _AuroraMenuCard({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    required this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () {
          HapticService.vibrate(NovynHapticType.light);
          onTap();
        },
        borderRadius: BorderRadius.circular(24),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF1A1D2B).withValues(alpha: 0.6)
                : Colors.white.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: isSelected 
                  ? iconColor.withValues(alpha: 0.5) 
                  : Colors.white.withValues(alpha: 0.05),
              width: isSelected ? 2 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: iconColor.withValues(alpha: 0.05),
                blurRadius: 15,
                spreadRadius: -5,
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      iconColor.withValues(alpha: 0.2),
                      iconColor.withValues(alpha: 0.05),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: iconColor.withValues(alpha: 0.1)),
                ),
                child: NovynIcon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.4),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              NovynIcon(
                Icons.chevron_right_rounded, 
                color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.2), 
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Helper for selection state if needed
  bool get isSelected => false; 
}

class _AuroraSectionLabel extends StatelessWidget {
  final String label;
  const _AuroraSectionLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 24, 6, 12),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              color: Color(0xFFE0E0E0),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            label.toUpperCase(),
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 12,
              fontWeight: FontWeight.w900,
              letterSpacing: 2,
              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Container(
              height: 1.5,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    const Color(0xFFE0E0E0).withValues(alpha: 0.3),
                    const Color(0xFFBDBDBD).withValues(alpha: 0.1),
                    Colors.transparent,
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

// ── Theme Option Widget ────────────────────────────────────────────────────
class _ThemeOption extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color iconColor;
  final bool isSelected;
  final VoidCallback onTap;

  const _ThemeOption({
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        decoration: BoxDecoration(
          color: isSelected 
              ? iconColor.withValues(alpha: 0.1) 
              : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.03)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? iconColor.withValues(alpha: 0.5) : Colors.white.withValues(alpha: 0.05),
            width: isSelected ? 2 : 1,
          ),
          boxShadow: isSelected ? [
            BoxShadow(
              color: iconColor.withValues(alpha: 0.15),
              blurRadius: 15,
              spreadRadius: -2,
            )
          ] : [],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isSelected ? iconColor.withValues(alpha: 0.2) : iconColor.withValues(alpha: 0.05),
                shape: BoxShape.circle,
              ),
              child: NovynIcon(
                icon,
                color: isSelected ? const Color(0xFFE0E0E0) : Colors.grey.withValues(alpha: 0.6),
                size: 24,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 17,
                  fontWeight: isSelected ? FontWeight.w900 : FontWeight.w600,
                  color: isSelected ? const Color(0xFFE0E0E0) : Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
            if (isSelected)
              const NovynIcon(
                Icons.check_circle_rounded,
                color: Color(0xFFE0E0E0),
                size: 26,
              ),
          ],
        ),
      ),
    );
  }
}

class _QRActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  const _QRActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: primary
          ? accent
          : (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF0F3F9)),
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              NovynIcon(icon, size: 17, color: primary ? Colors.white : Theme.of(context).colorScheme.onSurface),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: primary ? Colors.white : Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuroraDialogButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool isSecondary;

  const _AuroraDialogButton({
    required this.label,
    required this.onTap,
    this.isSecondary = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 54,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: isSecondary 
              ? null 
              : const LinearGradient(
                  colors: [Color(0xFFE0E0E0), Color(0xFFBDBDBD)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
          color: isSecondary 
              ? (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.05))
              : null,
          border: isSecondary 
              ? Border.all(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.1))
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontWeight: FontWeight.w900,
            fontSize: 16,
            color: isSecondary 
                ? Theme.of(context).colorScheme.onSurface 
                : Colors.white,
          ),
        ),
      ),
    );
  }
}

class _AnimatedQRContainer extends StatefulWidget {
  final String data;
  final bool isDark;

  const _AnimatedQRContainer({required this.data, required this.isDark});

  @override
  State<_AnimatedQRContainer> createState() => _AnimatedQRContainerState();
}

class _AnimatedQRContainerState extends State<_AnimatedQRContainer> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  bool _isGenerating = false;
  bool _isGenerated = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(seconds: 2));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _startGeneration() async {
    setState(() {
      _isGenerating = true;
    });
    HapticService.vibrate(NovynHapticType.medium);
    
    _controller.repeat();
    
    await Future.delayed(const Duration(seconds: 3));
    
    if (mounted) {
      setState(() {
        _isGenerating = false;
        _isGenerated = true;
      });
      _controller.stop();
      HapticService.vibrate(NovynHapticType.error, category: HapticCategory.buttons);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 250,
      height: 250,
      decoration: BoxDecoration(
        color: widget.isDark ? Colors.white.withValues(alpha: 0.03) : Colors.black.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // ── Initial State: Generate Button ──────────────────────
            if (!_isGenerating && !_isGenerated)
              GestureDetector(
                onTap: _startGeneration,
                child: Container(
                  width: 180,
                  height: 180,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0E0E0).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: const Color(0xFFE0E0E0).withValues(alpha: 0.3)),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const NovynIcon(Icons.qr_code_2_rounded, size: 48, color: Color(0xFFE0E0E0)),
                      const SizedBox(height: 12),
                      Text(
                        'Generate Node',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                          color: const Color(0xFFE0E0E0),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // ── Generating State: Scanning Animation ────────────────
            if (_isGenerating)
              Stack(
                alignment: Alignment.center,
                children: [
                  Opacity(
                    opacity: 0.2,
                    child: QrImageView(
                      data: widget.data,
                      version: QrVersions.auto,
                      size: 200.0,
                    ),
                  ),
                  AnimatedBuilder(
                    animation: _controller,
                    builder: (context, child) {
                      return CustomPaint(
                        size: const Size(200, 200),
                        painter: _ScanningPainter(progress: _controller.value),
                      );
                    },
                  ),
                  const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(height: 100),
                      Text(
                        'Synthesizing...',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFBDBDBD),
                        ),
                      ),
                    ],
                  ),
                ],
              ),

            // ── Resolved State: Final QR Code ───────────────────────
            if (_isGenerated)
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 800),
                curve: Curves.easeOutCubic,
                builder: (context, value, child) {
                  return Transform.scale(
                    scale: 0.8 + (0.2 * value),
                    child: Opacity(
                      opacity: value,
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            QrImageView(
                              data: widget.data,
                              version: QrVersions.auto,
                              size: 180.0,
                              eyeStyle: const QrEyeStyle(
                                eyeShape: QrEyeShape.circle,
                                color: Color(0xFF1A1D2E),
                              ),
                              dataModuleStyle: const QrDataModuleStyle(
                                dataModuleShape: QrDataModuleShape.circle,
                                color: Color(0xFF1A1D2E),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              child: const NovynIcon(Icons.hub_rounded, color: Color(0xFFE0E0E0), size: 20),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _ScanningPainter extends CustomPainter {
  final double progress;
  _ScanningPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFFBDBDBD).withValues(alpha: 0),
          const Color(0xFFBDBDBD),
          const Color(0xFFBDBDBD).withValues(alpha: 0),
        ],
      ).createShader(Rect.fromLTWH(0, (size.height * progress) - 10, size.width, 20))
      ..style = PaintingStyle.fill;

    final y = size.height * progress;
    canvas.drawRect(Rect.fromLTWH(0, y - 1, size.width, 2), paint);
    
    // Glow effect
    final glowPaint = Paint()
      ..color = const Color(0xFFBDBDBD).withValues(alpha: 0.3)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    canvas.drawRect(Rect.fromLTWH(0, y - 5, size.width, 10), glowPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}


class _NovynSettingsProfileCard extends StatefulWidget {
  const _NovynSettingsProfileCard({
    super.key,
    required this.displayName,
    required this.username,
    required this.photoUrl,
    required this.bio,
    required this.status,
    required this.busy,
    required this.onStatusSelected,
    required this.onQr,
    required this.collapseProgress,
    required this.topInset,
    required this.verticalScale,
  });

  final String displayName, username, status, bio;
  final double collapseProgress;
  final double topInset;
  final double verticalScale;
  final String? photoUrl;
  final bool busy;
  final ValueChanged<String> onStatusSelected;
  final VoidCallback onQr;

  @override
  State<_NovynSettingsProfileCard> createState() => _NovynSettingsProfileCardState();
}

class _NovynSettingsProfileCardState extends State<_NovynSettingsProfileCard> {
  late final TextEditingController _nameController;
  late final TextEditingController _bioController;
  bool _editing = false;
  bool _saving = false;
  File? _pendingPhoto;
  StateSetter? _sheetSetState;

  bool get _hasChanges =>
      _nameController.text.trim() != widget.displayName.trim() ||
      _bioController.text.trim() != widget.bio.trim() ||
      _pendingPhoto != null;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.displayName);
    _bioController = TextEditingController(text: widget.bio);
  }

  @override
  void didUpdateWidget(covariant _NovynSettingsProfileCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing && (oldWidget.displayName != widget.displayName || oldWidget.bio != widget.bio)) {
      _nameController.text = widget.displayName;
      _bioController.text = widget.bio;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<void> _beginEdit() async {
    if (_editing || !mounted) return;
    _nameController.text = widget.displayName;
    _bioController.text = widget.bio;
    setState(() {
      _pendingPhoto = null;
      _editing = true;
    });

    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final saved = await Navigator.of(context).push<bool>(
      PageRouteBuilder<bool>(
        opaque: false,
        barrierColor: Colors.transparent,
        barrierDismissible: false,
        transitionDuration: Duration(
          milliseconds: reduceMotion ? 1 : 540,
        ),
        reverseTransitionDuration: Duration(
          milliseconds: reduceMotion ? 1 : 490,
        ),
        pageBuilder: (routeContext, animation, secondaryAnimation) =>
            StatefulBuilder(
          builder: (context, setMorphState) {
            _sheetSetState = setMorphState;
            return _buildMorphEditor(Theme.of(context), animation);
          },
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            child,
      ),
    );

    if (!mounted) return;
    _sheetSetState = null;
    setState(() {
      _editing = false;
      _saving = false;
      _pendingPhoto = null;
      _nameController.text = widget.displayName;
      _bioController.text = widget.bio;
    });
    if (saved == true) _showMessage('Profile updated successfully');
  }

  void _refreshEditor() {
    if (mounted) setState(() {});
    _sheetSetState?.call(() {});
  }

  void _cancelEdit() {
    if (_saving) return;
    Navigator.of(context).maybePop();
  }

  Future<void> _choosePhoto() async {
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 86,
        requestFullMetadata: false,
      );
      if (image == null || !mounted) return;
      final file = File(image.path);
      if (!await file.exists() || await file.length() == 0) {
        _showMessage('The selected photo could not be read.');
        return;
      }
      if (await file.length() > 15 * 1024 * 1024) {
        _showMessage('Please choose a photo smaller than 15 MB.');
        return;
      }
      setState(() => _pendingPhoto = file);
      _sheetSetState?.call(() {});
    } catch (_) {
      _showMessage('Could not open your gallery. Please try again.');
    }
  }

  Future<void> _save() async {
    if (!_hasChanges || _saving) return;
    final auth = context.read<AuthService>();
    final settings = context.read<SettingsService>();
    setState(() => _saving = true);
    _sheetSetState?.call(() {});
    try {
      if (_pendingPhoto != null) {
        final photoError = await auth.uploadProfilePicture(_pendingPhoto!);
        if (photoError != null) {
          if (mounted) setState(() => _saving = false);
          _sheetSetState?.call(() {});
          _showMessage(photoError);
          return;
        }
      }
      final error = await auth.updateProfile(
        name: _nameController.text.trim(),
        bio: _bioController.text.trim(),
      );
      if (error != null) {
        if (mounted) setState(() => _saving = false);
        _sheetSetState?.call(() {});
        _showMessage(error);
        return;
      }
      await settings.setProfile(
        name: _nameController.text.trim(),
        bio: _bioController.text.trim(),
      );
      if (!mounted) return;
      setState(() => _saving = false);
      _sheetSetState?.call(() {});
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) setState(() => _saving = false);
      _sheetSetState?.call(() {});
      _showMessage('Could not save your profile. Please try again.');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    NovynAlert.show(context, message, isError: message.toLowerCase().contains('could not') || message.toLowerCase().contains('failed'));
  }

  @override
  Widget build(BuildContext context) => _buildSummary(Theme.of(context));

  Widget _buildSummary(ThemeData theme) {
    final colors = theme.colorScheme;
    final ink = colors.onSurface;
    final muted = colors.onSurfaceVariant;
    // The pinned sliver shrinks continuously, but the profile identity needs
    // to clear the avatar before moving into its compact, side-by-side layout.
    // An eased morph keeps the avatar, identity and QR/status cluster in sync
    // with the shrinking header instead of crossing through overlapping states.
    final scrollProgress =
        widget.collapseProgress.clamp(0.0, 1.0).toDouble();
    final progress = Curves.easeOutCubic.transform(scrollProgress);
    final normalizedStatus = widget.status.trim().toLowerCase() == 'offline'
        ? 'invisible'
        : widget.status.trim().toLowerCase();
    final foundStatus = PresenceDock.modes.indexOf(normalizedStatus);
    final statusIndex = foundStatus < 0 ? 0 : foundStatus;
    final statusLabel = PresenceDock.labels[statusIndex];
    final statusColor = PresenceDock.colors[statusIndex];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final avatarBox = _settingsLerp(112 * widget.verticalScale, 56, progress);
        final avatarSize = _settingsLerp(82 * widget.verticalScale, 34, progress);
        // Keep the collapsed identity cluster anchored to the left edge,
        // leaving the right side clear for the QR and search actions.
        final avatarLeft = _settingsLerp(
          (width - 112 * widget.verticalScale) / 2,
          30,
          progress,
        );
        final avatarTop = _settingsLerp(112 * widget.verticalScale + widget.topInset, widget.topInset + 3, progress);
        final avatarRight = avatarLeft + avatarBox;
        final nameTop = _settingsLerp(233 * widget.verticalScale + widget.topInset, widget.topInset + 12, progress);
        final baseNameLeft = _settingsLerp(18, 94, progress);
        final safeNameLeft = math.max(baseNameLeft, avatarRight + 12);
        final sideAlignment = Curves.easeOutCubic.transform(
          (progress / .18).clamp(0.0, 1.0),
        );
        final nameLeft = _settingsLerp(
          baseNameLeft,
          safeNameLeft,
          sideAlignment,
        );
        final nameRight = _settingsLerp(18, 132, progress);
        final nameFont = _settingsLerp(25, 14, progress);
        final usernameTop = _settingsLerp(267 * widget.verticalScale + widget.topInset, widget.topInset + 36, progress);
        final usernameFont = _settingsLerp(13.5, 10.5, progress);
        final rowTop = 296 * widget.verticalScale + widget.topInset;
        final statusWidth = _settingsLerp(126, 0, progress);
        final statusHeight = _settingsLerp(42 * widget.verticalScale, 10, progress);
        final statusLeft = _settingsLerp((width - 266) / 2, width * .48, progress);
        final statusTop = _settingsLerp(rowTop, widget.topInset + 19, progress);
        final qrWidth = _settingsLerp(130, 38, progress);
        final qrHeight = _settingsLerp(42 * widget.verticalScale, 38, progress);
        final qrLeft = _settingsLerp((width - 266) / 2 + 136, width - 102, progress);
        final qrTop = _settingsLerp(rowTop, widget.topInset + 8, progress);

        final statusMenu = PopupMenuButton<String>(
          enabled: !widget.busy && progress < .9,
          tooltip: 'Change status',
          position: PopupMenuPosition.under,
          offset: const Offset(0, 6),
          color: NovynTheme.settingsCardSurface(context, lightColor: Colors.white),
          surfaceTintColor: Colors.transparent,
          elevation: 8,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(18),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          constraints: const BoxConstraints(minWidth: 170, maxWidth: 205),
          onSelected: widget.onStatusSelected,
          itemBuilder: (_) => [
            for (var index = 0; index < PresenceDock.modes.length; index++)
              PopupMenuItem<String>(
                value: PresenceDock.modes[index],
                child: Semantics(
                  selected: statusIndex == index,
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: PresenceDock.colors[index],
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          PresenceDock.labels[index],
                          style: TextStyle(
                            fontWeight: statusIndex == index ? FontWeight.w700 : FontWeight.w500,
                            color: statusIndex == index ? PresenceDock.colors[index] : ink,
                          ),
                        ),
                      ),
                      if (statusIndex == index)
                        NovynIcon(Icons.check_rounded, color: PresenceDock.colors[index], size: 17),
                    ],
                  ),
                ),
              ),
          ],
          child: Container(
            width: statusWidth,
            height: statusHeight,
            padding: EdgeInsets.symmetric(horizontal: _settingsLerp(15, 0, progress)),
            decoration: BoxDecoration(
              color: NovynTheme.settingsCardSurface(context, lightColor: Colors.white)
                  .withValues(alpha: 1 - progress),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: colors.outlineVariant.withValues(alpha: 1 - progress)),
            ),
            child: Opacity(
              opacity: 1 - progress,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      statusLabel,
                      maxLines: 1,
                      style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 5),
                  NovynIcon(Icons.keyboard_arrow_down_rounded, size: 18, color: muted),
                ],
              ),
            ),
          ),
        );

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: avatarLeft,
              top: avatarTop,
              width: avatarBox,
              height: avatarBox,
              child: Material(
                color: Colors.transparent,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _beginEdit,
                  child: Center(
                    child: ProfileAvatarWithOrbit(
                      photoUrl: widget.photoUrl,
                      displayName: widget.displayName,
                      status: widget.status,
                      avatarSize: avatarSize,
                      showGlow: false,
                      showCometGlow: false,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: nameLeft,
              right: nameRight,
              top: nameTop,
              height: _settingsLerp(31, 20, progress),
              child: Align(
                alignment: Alignment.lerp(Alignment.center, Alignment.centerLeft, progress)!,
                child: Text(
                  widget.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: progress < .5 ? TextAlign.center : TextAlign.start,
                  style: TextStyle(
                    color: Color.lerp(ink, Colors.white, progress),
                    fontSize: nameFont,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.65,
                  ),
                ),
              ),
            ),
            Positioned(
              left: nameLeft,
              right: nameRight,
              top: usernameTop,
              height: _settingsLerp(20, 16, progress),
              child: Align(
                alignment: Alignment.lerp(Alignment.topCenter, Alignment.centerLeft, progress)!,
                child: Text(
                  '@' + widget.username,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: progress < .5 ? TextAlign.center : TextAlign.start,
                  style: TextStyle(
                    color: Color.lerp(muted, Colors.white.withValues(alpha: .76), progress),
                    fontSize: usernameFont,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            Positioned(
              left: statusLeft,
              top: statusTop,
              width: statusWidth,
              height: statusHeight,
              child: IgnorePointer(
                ignoring: progress > .9,
                child: Opacity(opacity: 1 - progress, child: statusMenu),
              ),
            ),
            Positioned(
              left: qrLeft,
              top: qrTop,
              width: qrWidth,
              height: qrHeight,
              child: Material(
                color: NovynTheme.settingsCardSurface(context, lightColor: Colors.white)
                    .withValues(alpha: 1 - progress * .86),
                borderRadius: BorderRadius.circular(24),
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: widget.onQr,
                  child: Container(
                    width: qrWidth,
                    height: qrHeight,
                    padding: EdgeInsets.symmetric(horizontal: _settingsLerp(15, 0, progress)),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: colors.outlineVariant.withValues(alpha: 1 - progress),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NovynIcon(
                          Icons.qr_code_2_rounded,
                          size: _settingsLerp(17, 20, progress),
                          color: Color.lerp(ink, Colors.white, progress),
                        ),
                        ClipRect(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: 1 - progress,
                            child: Opacity(
                              opacity: 1 - progress,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Text(
                                  'My QR code',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    color: ink,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMorphEditor(
    ThemeData theme,
    Animation<double> routeAnimation,
  ) {
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final content = colors.onPrimary;
    final start = Color.lerp(colors.primary, Colors.white, isDark ? .04 : .02)!;
    final end = Color.lerp(colors.primary, Colors.black, isDark ? .34 : .24)!;
    final panel = NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    final screenSize = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: !_saving,
      child: AnimatedBuilder(
        animation: routeAnimation,
        builder: (context, _) {
          final progress = const Cubic(.7, 0, .2, 1)
              .transform(routeAnimation.value.clamp(0.0, 1.0));
          final heroHeight = lerpDouble(
            180 + topInset,
            screenSize.height,
            progress,
          )!;
          final sheetTop = lerpDouble(
            screenSize.height + 36,
            topInset + 202,
            progress,
          )!;
          final avatarSize = lerpDouble(82, 104, progress)!;
          final avatarTop = lerpDouble(
            topInset + 127,
            topInset + 150,
            progress,
          )!;
          final avatarLeft = (screenSize.width - avatarSize) / 2;
          final editRight = lerpDouble(72, 18, progress)!;
          final titleStart = 1 - progress;

          Widget staggered(Widget child, double start, double end) {
            final raw = ((progress - start) / (end - start))
                .clamp(0.0, 1.0);
            final value = Curves.easeOutCubic.transform(raw);
            return IgnorePointer(
              ignoring: value < .75,
              child: Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(0, 18 * (1 - value)),
                  child: child,
                ),
              ),
            );
          }

          return Material(
            type: MaterialType.transparency,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: heroHeight,
                  child: ClipRRect(
                    borderRadius: BorderRadius.vertical(
                      bottom: Radius.circular(34 * (1 - progress)),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [start, end],
                        ),
                      ),
                      child: Stack(
                        clipBehavior: Clip.hardEdge,
                        children: [
                          Positioned(
                            top: -118 + (52 * progress),
                            right: -56 + (34 * progress),
                            child: Container(
                              width: 270 - (120 * progress),
                              height: 270 - (120 * progress),
                              decoration: BoxDecoration(
                                color: content.withValues(
                                  alpha: isDark ? .08 : .13,
                                ),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                          Positioned(
                            top: 72,
                            left: -102,
                            child: Container(
                              width: 215,
                              height: 215,
                              decoration: BoxDecoration(
                                color: content.withValues(
                                  alpha: (isDark ? .07 : .11) *
                                      (1 - progress),
                                ),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // The editor surface rises from below the screen while the
                // profile header expands behind it.
                Positioned(
                  top: sheetTop,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Material(
                    color: panel,
                    clipBehavior: Clip.antiAlias,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(32),
                    ),
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        20,
                        64,
                        20,
                        24 + bottomInset +
                            MediaQuery.viewInsetsOf(context).bottom,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          staggered(
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: Text(
                                    '@${widget.username}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: colors.onSurface,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Builder(
                                  builder: (context) {
                                    final saved = !_hasChanges && !_saving;
                                    final statusColor = _saving
                                        ? colors.primary
                                        : saved
                                            ? const Color(0xFF159B70)
                                            : const Color(0xFFB7791F);
                                    final statusLabel = _saving
                                        ? 'Saving…'
                                        : saved
                                            ? 'Saved'
                                            : 'Unsaved';
                                    final Widget statusIndicator = _saving
                                        ? NovynIcon(
                                            Icons.sync_rounded,
                                            size: 14,
                                            color: statusColor,
                                          )
                                        : saved
                                            ? NovynIcon(
                                                Icons.check_circle_rounded,
                                                size: 14,
                                                color: statusColor,
                                              )
                                            : Container(
                                                width: 7,
                                                height: 7,
                                                decoration: BoxDecoration(
                                                  color: statusColor,
                                                  shape: BoxShape.circle,
                                                ),
                                              );
                                    return Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: statusColor.withValues(
                                          alpha: isDark ? .18 : .12,
                                        ),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          statusIndicator,
                                          const SizedBox(width: 5),
                                          Text(
                                            statusLabel,
                                            style: TextStyle(
                                              color: statusColor,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                            .30,
                            .76,
                          ),
                          const SizedBox(height: 20),
                          staggered(
                            _inlineField(
                              theme,
                              'Full name',
                              _nameController,
                              maxLines: 1,
                            ),
                            .38,
                            .84,
                          ),
                          const SizedBox(height: 14),
                          staggered(
                            _inlineField(
                              theme,
                              'Bio',
                              _bioController,
                              maxLines: 4,
                            ),
                            .46,
                            .92,
                          ),
                          const SizedBox(height: 18),
                          staggered(
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: _saving ? null : _cancelEdit,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: colors.onSurface,
                                      side: BorderSide(
                                        color: colors.outlineVariant,
                                        width: 1.3,
                                      ),
                                      minimumSize: const Size.fromHeight(52),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(30),
                                      ),
                                    ),
                                    child: const Text(
                                      'Cancel',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: FilledButton(
                                    onPressed: (!_hasChanges || _saving)
                                        ? null
                                        : _save,
                                    style: FilledButton.styleFrom(
                                      foregroundColor: colors.onPrimary,
                                      backgroundColor: colors.primary,
                                      disabledBackgroundColor:
                                          colors.onSurface.withValues(
                                        alpha: isDark ? .12 : .08,
                                      ),
                                      disabledForegroundColor:
                                          colors.onSurfaceVariant,
                                      minimumSize: const Size.fromHeight(52),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(30),
                                      ),
                                    ),
                                    child: _saving
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Text(
                                            'Save changes',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                  ),
                                ),
                              ],
                            ),
                            .54,
                            1,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Avatar stays on top of the rising sheet and follows the
                // same center-aligned path as the HTML profile prototype.
                Positioned(
                  left: avatarLeft,
                  top: avatarTop,
                  width: avatarSize,
                  height: avatarSize,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: panel,
                        width: 5 * progress,
                      ),
                    ),
                    child: ClipOval(
                      child: ProfileAvatarWithOrbit(
                        photoUrl: widget.photoUrl,
                        localFile: _pendingPhoto,
                        displayName: _nameController.text.trim().isEmpty
                            ? widget.displayName
                            : _nameController.text.trim(),
                        status: widget.status,
                        avatarSize: avatarSize - (10 * progress),
                        showGlow: false,
                        showCometGlow: false,
                        showOrbit: false,
                      ),
                    ),
                  ),
                ),

                Positioned(
                  left: avatarLeft + avatarSize * .68,
                  top: avatarTop + avatarSize * .62,
                  width: 42,
                  height: 42,
                  child: Opacity(
                    opacity: Curves.easeOutCubic.transform(
                      ((progress - .28) / .62).clamp(0.0, 1.0),
                    ),
                    child: Material(
                      color: panel,
                      shape: const CircleBorder(),
                      elevation: 3,
                      child: InkWell(
                        onTap: _saving ? null : _choosePhoto,
                        customBorder: const CircleBorder(),
                        child: NovynIcon(
                          Icons.camera_alt_outlined,
                          color: colors.primary,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),

                // Header title transitions from PROFILE to EDIT PROFILE.
                Positioned(
                  top: topInset + 8,
                  left: 0,
                  right: 0,
                  height: 46,
                  child: IgnorePointer(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Opacity(
                          opacity: titleStart,
                          child: Transform.translate(
                            offset: const Offset(0, 4),
                            child: Text(
                              'PROFILE',
                              style: TextStyle(
                                color: content,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 2.4,
                              ),
                            ),
                          ),
                        ),
                        Opacity(
                          opacity: progress,
                          child: Text(
                            'EDIT PROFILE',
                            style: TextStyle(
                              color: content,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 3.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // The existing settings action fades away while the edit
                // button slides into its final close-button position.
                Positioned(
                  top: topInset + 8,
                  right: 18,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 1 - progress,
                      child: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: content.withValues(alpha: .12),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: content.withValues(alpha: .34),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: NovynIcon(
                          LucideIcons.settings,
                          color: content,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: topInset + 8,
                  right: editRight,
                  child: Material(
                    color: Color.lerp(
                      Colors.transparent,
                      panel,
                      progress,
                    ),
                    shape: const CircleBorder(),
                    child: InkWell(
                      onTap: (_saving || progress < .82)
                          ? null
                          : _cancelEdit,
                      customBorder: const CircleBorder(),
                      child: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Color.lerp(
                              content.withValues(alpha: .34),
                              colors.primary.withValues(alpha: .18),
                              progress,
                            )!,
                          ),
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Opacity(
                              opacity: titleStart,
                              child: Transform.rotate(
                                angle: -math.pi * .5 * progress,
                                child: NovynIcon(
                                  Icons.edit_outlined,
                                  color: content,
                                  size: 18,
                                ),
                              ),
                            ),
                            Opacity(
                              opacity: progress,
                              child: Transform.rotate(
                                angle: math.pi * .5 * (1 - progress),
                                child: NovynIcon(
                                  Icons.close_rounded,
                                  color: colors.primary,
                                  size: 18,
                                ),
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
          );
        },
      ),
    );
  }

  Widget _inlineField(ThemeData theme, String label, TextEditingController controller,
      {required int maxLines}) {
    final isBio = label == 'Bio';
    final isDark = theme.brightness == Brightness.dark;
    final ink = isDark ? const Color(0xFFF0EFFF) : const Color(0xFF211D2B);
    final muted = isDark ? const Color(0xFFAAA8C6) : const Color(0xFF7E7483);
    final fill = isDark ? const Color(0xFF292637) : const Color(0xFFF9F8FF);
    final border = isBio
        ? (isDark ? const Color(0xFF49445A) : const Color(0xFFDAD5F0))
        : const Color(0xFF8A7DFF);
    final field = TextField(
      controller: controller,
      enabled: !_saving,
      maxLines: isBio ? 3 : 1,
      maxLength: isBio ? 120 : 50,
      textCapitalization: isBio ? TextCapitalization.sentences : TextCapitalization.words,
      textAlignVertical: isBio ? TextAlignVertical.top : TextAlignVertical.center,
      onChanged: (_) => _refreshEditor(),
      style: TextStyle(
        fontSize: isBio ? 15 : 16,
        height: 1.2,
        fontWeight: FontWeight.w400,
        color: ink,
      ),
      decoration: InputDecoration(
        hintText: isBio ? 'Tell people a little about yourself...' : 'Your full name',
        hintStyle: TextStyle(color: muted, fontWeight: FontWeight.w400),
        filled: false,
        isDense: true,
        counterText: '',
        contentPadding: EdgeInsets.zero,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
    );

    return Container(
      height: isBio ? 132 : 72,
      padding: const EdgeInsets.fromLTRB(15, 9, 15, 7),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: border, width: isBio ? 1.2 : 1.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isBio ? 'BIO' : 'FULL NAME',
            style: TextStyle(
              color: isBio ? muted : const Color(0xFF5143CF),
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              letterSpacing: .6,
            ),
          ),
          SizedBox(height: isBio ? 1 : 2),
          if (isBio)
            Expanded(child: field)
          else
            SizedBox(height: 38, child: field),
          if (isBio)
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${controller.text.length} / 120',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: muted),
              ),
            ),
        ],
      ),
    );
  }


}

class _SettingsQuickToggle extends StatefulWidget {
  const _SettingsQuickToggle({
    required this.title,
    required this.activeIcon,
    required this.inactiveIcon,
    required this.value,
    required this.onChanged,
    this.showBusyIndicator = true,
    this.expanded = false,
  });

  final String title;
  final IconData activeIcon;
  final IconData inactiveIcon;
  final bool value;
  final Future<void> Function(bool) onChanged;
  final bool showBusyIndicator;
  final bool expanded;

  @override
  State<_SettingsQuickToggle> createState() => _SettingsQuickToggleState();
}

class _SettingsQuickToggleState extends State<_SettingsQuickToggle> {
  bool _saving = false;
  bool _pressed = false;

  Future<void> _handleChanged(bool nextValue) async {
    if (_saving || nextValue == widget.value) return;
    setState(() => _saving = true);
    try {
      await widget.onChanged(nextValue);
    } catch (error) {
      if (!mounted) return;
      NovynAlert.show(
        context,
        'Could not update ' + widget.title + ': ' + error.toString(),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _pressed = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D2B);
    final accent = Theme.of(context).colorScheme.primary;
    final inactiveCircle = dark
        ? const Color(0xFF2B293B)
        : accent.withValues(alpha: .10);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _saving ? null : (_) => setState(() => _pressed = true),
      onTapUp: _saving
          ? null
          : (_) {
              setState(() => _pressed = false);
              _handleChanged(!widget.value);
            },
      onTapCancel: () {
        if (mounted && _pressed) setState(() => _pressed = false);
      },
      child: AnimatedScale(
        scale: _pressed ? .94 : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 190),
              curve: Curves.easeOutCubic,
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: widget.value ? accent : inactiveCircle,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
                  child: NovynIcon(
                    widget.value ? widget.activeIcon : widget.inactiveIcon,
                    key: ValueKey(widget.value),
                    size: 23,
                    color: widget.value ? Colors.white : ink,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.12,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
            const SizedBox(height: 2),
            if (_saving && widget.showBusyIndicator)
              SizedBox(
                height: 12,
                width: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.7,
                  color: accent,
                ),
              )
            else
              const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

class _SettingsQuickAction extends StatelessWidget {
  const _SettingsQuickAction({
    required this.title,
    required this.icon,
    required this.onTap,
    this.vectorIconType,
  });

  final String title;
  final IconData icon;
  final VoidCallback onTap;
  final QuickToggleVectorIconType? vectorIconType;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D2B);
    final inactiveCircle = dark
        ? const Color(0xFF2B293B)
        : colors.primary.withValues(alpha: .10);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: inactiveCircle,
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: vectorIconType == null
                  ? NovynIcon(icon, color: ink, size: 23)
                  : QuickToggleVectorIcon(
                      type: vectorIconType!,
                      color: ink,
                      size: 23,
                    ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.12,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

class _SettingsSectionLabel extends StatelessWidget {
  const _SettingsSectionLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Text(
      label,
      style: TextStyle(
        color: dark ? const Color(0xFFAAA8C6) : const Color(0xFF817486),
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.25,
      ),
    );
  }
}

class _SettingsGroupCard extends StatelessWidget {
  const _SettingsGroupCard({
    required this.children,
    required this.background,
    required this.border,
  });

  final List<Widget> children;
  final Color background;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(25),
        child: Material(
          color: background,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        ),
      ),
    );
  }
}

class _SettingsListTile extends StatelessWidget {
  const _SettingsListTile({
    required this.title,
    required this.icon,
    required this.tint,
    required this.onTap,
    this.showDot = false,
  });

  final String title;
  final IconData icon;
  final Color tint;
  final VoidCallback onTap;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D2B);
    final muted = dark ? const Color(0xFFAAA8C6) : const Color(0xFF746D8D);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: tint,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: NovynIcon(
                            icon,
                            size: 20,
                            color: Colors.white,
                          ),
                        ),
                        if (showDot)
                          Positioned(
                            right: -2,
                            top: -2,
                            child: Container(
                              key: const ValueKey('about-update-badge'),
                              width: 9,
                              height: 9,
                              decoration: const BoxDecoration(
                                color: Color(0xFFE34D73),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 15),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -.2,
                          color: ink,
                        ),
                      ),
                    ),
                    NovynIcon(
                      Icons.chevron_right_rounded,
                      size: 22,
                      color: muted,
                    ),
                  ],
                ),
              ),
            ),

          ],
        ),
      ),
    );
  }
}

class _NovynLogoutTile extends StatelessWidget {
  const _NovynLogoutTile({required this.title, required this.onTap});

  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final red = dark ? const Color(0xFFFF827A) : const Color(0xFFB00E2A);
    final surface = dark
        ? NovynTheme.settingsCardSurface(context, lightColor: Colors.white)
        : const Color(0xFFFFE0E5);
    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(30),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(30),
        child: Container(
          height: 62,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
          ),
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: red,
            ),
          ),
        ),
      ),
    );
  }
}


class ProfileSettingsScreen extends StatefulWidget {
  const ProfileSettingsScreen({
    super.key,
    required this.logoutLabel,
    required this.onLogout,
    this.shellHeader = false,
  });

  final String logoutLabel;
  final VoidCallback onLogout;
  final bool shellHeader;

  @override
  ProfileSettingsScreenState createState() => ProfileSettingsScreenState();
}

class ProfileSettingsScreenState extends State<ProfileSettingsScreen> {
  String _query = '';

  void setExternalSearch(String value) {
    if (!mounted || _query == value) return;
    setState(() => _query = value);
  }

  void _open(Widget screen) {
    Navigator.of(context).push(
      NovynPageRoute<void>(child: screen, settingsPage: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final page = dark ? NovynTheme.pageBg(context) : const Color(0xFFF3F1FC);
    final surface = dark
        ? NovynTheme.settingsCardSurface(context, lightColor: const Color(0xFF252233))
        : Colors.white;
    final ink = dark ? const Color(0xFFF1EEFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);
    final accent = colors.primary;
    final border = dark ? const Color(0xFF403A50) : const Color(0xFFE9E5F4);
    final query = _query.trim().toLowerCase();

    final account = <_ProfileSettingsEntry>[
      _ProfileSettingsEntry(
        'Security & privacy',
        'App lock, privacy and account safety',
        Icons.shield_outlined,
        () => _open(const SecurityPrivacyScreen()),
      ),
      _ProfileSettingsEntry(
        'Data & storage',
        'Files, cache and backups',
        Icons.storage_outlined,
        () => _open(const DataStorageScreen()),
      ),
    ];
    final chats = <_ProfileSettingsEntry>[
      _ProfileSettingsEntry(
        'Chats',
        'Chat behavior and conversation preferences',
        Icons.chat_bubble_outline,
        () => _open(const ChatSettingsScreen()),
      ),
      _ProfileSettingsEntry(
        'Notifications',
        'Messages and call alerts',
        Icons.notifications_outlined,
        () => _open(const NotificationSettingsScreen()),
      ),
      _ProfileSettingsEntry(
        'Sound & vibration',
        'Ringtones and haptics',
        Icons.volume_up_outlined,
        () => _open(const SoundVibrationScreen()),
      ),
    ];
    final app = <_ProfileSettingsEntry>[
      _ProfileSettingsEntry(
        'Appearance',
        'Theme, colours and text size',
        Icons.palette_outlined,
        () => _open(const AppearanceScreen()),
      ),
      _ProfileSettingsEntry(
        'Discover',
        'Manage Discover sections and rooms',
        Icons.explore_outlined,
        () => _open(ManageFeedsScreen(
          accountKey: context.read<AuthService>().user?.username ?? 'guest',
        )),
      ),
      _ProfileSettingsEntry(
        'Language & region',
        'App language and regional formats',
        Icons.language_outlined,
        () => _open(const LanguageRegionScreen()),
      ),
      _ProfileSettingsEntry(
        'Accessibility',
        'Make Novyn easier to use',
        Icons.accessibility_outlined,
        () => _open(const AccessibilityScreen()),
      ),
    ];
    final help = <_ProfileSettingsEntry>[
      _ProfileSettingsEntry(
        'Help & support',
        'FAQs and ways to get help',
        Icons.help_outline_rounded,
        () => _open(const HelpSupportScreen()),
      ),
      _ProfileSettingsEntry(
        'Send feedback',
        'Share ideas or report a problem',
        Icons.edit_outlined,
        () => _open(const FeedbackScreen()),
      ),
      _ProfileSettingsEntry(
        'About Novyn',
        'App information and updates',
        Icons.info_outline_rounded,
        () => _open(const AboutNovynScreen()),
      ),
    ];

    final groups = <({String title, List<_ProfileSettingsEntry> entries})>[
      (title: 'Account', entries: account),
      (title: 'Chats & alerts', entries: chats),
      (title: 'App', entries: app),
      (title: 'Help & about', entries: help),
    ];

    Widget buildGroup(
      String title,
      List<_ProfileSettingsEntry> entries,
    ) {
      final filtered = entries.where((entry) {
        return query.isEmpty ||
            entry.title.toLowerCase().contains(query) ||
            entry.subtitle.toLowerCase().contains(query);
      }).toList(growable: false);
      if (filtered.isEmpty) return const SizedBox.shrink();

      return Padding(
        padding: const EdgeInsets.only(bottom: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 8),
              child: Text(
                title,
                style: TextStyle(
                  color: muted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.1,
                ),
              ),
            ),
            Container(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(30),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final entry in filtered)
                    _ProfileSettingsRow(entry: entry),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final hasAny = groups.any((group) => group.entries.any((entry) =>
        query.isEmpty ||
        entry.title.toLowerCase().contains(query) ||
        entry.subtitle.toLowerCase().contains(query)));

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        top: !widget.shellHeader,
        child: Column(
          children: [
            if (!widget.shellHeader)
              Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 16, 12),
              child: Row(
                children: [
                  Material(
                    color: surface,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      onTap: () => Navigator.of(context).maybePop(),
                      borderRadius: BorderRadius.circular(20),
                      child: SizedBox(
                        width: 42,
                        height: 42,
                        child: NovynIcon(
                          Icons.arrow_back_rounded,
                          color: ink,
                          size: 21,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    'Settings',
                    style: TextStyle(
                      color: ink,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.65,
                    ),
                  ),
                ],
              ),
            ),
            if (!widget.shellHeader)
              Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 11),
              child: SizedBox(
                height: 48,
                child: TextField(
                  onChanged: (value) => setState(() => _query = value),
                  textInputAction: TextInputAction.search,
                  style: TextStyle(color: ink, fontSize: 14.5),
                  decoration: InputDecoration(
                    hintText: 'Search settings',
                    hintStyle: TextStyle(
                      color: muted,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                    prefixIcon: NovynIcon(
                      Icons.search_rounded,
                      color: muted,
                      size: 21,
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () => setState(() => _query = ''),
                            icon: NovynIcon(Icons.close_rounded,
                                color: muted, size: 19),
                          ),
                    filled: true,
                    fillColor: surface,
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(
                        color: accent.withValues(alpha: .45),
                        width: 1.2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  14,
                  widget.shellHeader ? MediaQuery.paddingOf(context).top + 200 * (MediaQuery.sizeOf(context).height / 800).clamp(.78, 1.0).toDouble() : 0,
                  14,
                  widget.shellHeader ? 112 : 18,
                ),
                children: [
                  for (final section in groups)
                    buildGroup(section.title, section.entries),
                  if (!hasAny)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Center(
                        child: Text(
                          'No settings found',
                          style: TextStyle(color: muted, fontSize: 14),
                        ),
                      ),
                    ),
                  if (query.isEmpty) ...[
                    const SizedBox(height: 1),
                    _NovynLogoutTile(
                      title: widget.logoutLabel,
                      onTap: widget.onLogout,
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

class _ProfileSettingsEntry {
  const _ProfileSettingsEntry(
    this.title,
    this.subtitle,
    this.icon,
    this.onTap,
  );

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
}

class _ProfileSettingsRow extends StatelessWidget {
  const _ProfileSettingsRow({required this.entry});

  final _ProfileSettingsEntry entry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = colors.onSurface;
    final muted = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFAAA4C4)
        : const Color(0xFF77718F);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: entry.onTap,
        child: SizedBox(
          height: 60,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  height: 30,
                  child: NovynIcon(entry.icon, size: 22, color: colors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.15,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                NovynIcon(Icons.chevron_right_rounded, color: muted, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
