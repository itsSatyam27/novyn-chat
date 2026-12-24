import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/auth_service.dart';
import '../../../services/game_history_service.dart';
import '../../../services/socket_service.dart';
import '../../../theme/novyn_theme.dart';
import '../../../widgets/user_avatar.dart';
import '../shared/history/game_history_screen.dart';
import '../achievements/game_achievements_screen.dart';
import '../shared/lobby/game_lobby_screen.dart';
import '../raja_mantri/raja_mantri_lobby_screen.dart';
import '../leaderboard/leaderboard_screen.dart';
import '../invitations/game_invitations_screen.dart';

class GamesScreen extends StatefulWidget {
  const GamesScreen({super.key, this.onOpenSettings});

  final VoidCallback? onOpenSettings;

  @override
  State<GamesScreen> createState() => _GamesScreenState();
}

class _GamesScreenState extends State<GamesScreen> {
  static const _lastPlayedKey = 'games_last_played_v1';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  String _searchQuery = '';
  bool _showSearch = false;
  String _activeCategory = 'All';
  String? _lastPlayedGameType;
  String _statsUsername = '';
  GameStatsSnapshot _stats = GameStatsSnapshot.empty;
  bool _statsLoading = false;
  bool _statsHasSnapshot = false;
  bool _statsCloudUnavailable = false;
  int _statsLoadGeneration = 0;
  Future<void>? _statsLoadFuture;
  double _prevBottomInset = 0;
  SocketService? _invitationSocket;
  int _pendingInviteCount = 0;
  bool _wasSocketConnected = false;
  final Set<String> _countedInvitationIds = <String>{};

  static const List<_GameOption> _games = <_GameOption>[
    _GameOption(
      type: 'tictactoe',
      title: 'Tic-Tac-Toe',
      subtitle: 'Quick strategy · 2P',
      icon: Icons.tag_rounded,
      gradient: [Color(0xFF6341ED), Color(0xFF5B3DE6)],
      glyph: '#',
      players: '2 players',
      duration: '~1 min',
      difficulty: 'Easy',
      description:
          'The classic grid duel. Fast rounds, easy to learn, hard to beat.',
      steps: [
        'Take turns placing X and O on a 3×3 grid',
        'Line up three in a row, column or diagonal',
        'Block your rival before they get there',
      ],
    ),
    _GameOption(
      type: 'rps',
      title: 'Rock Paper',
      subtitle: 'Fast showdown · 2P',
      icon: Icons.content_cut_rounded,
      gradient: [Color(0xFFF0457A), Color(0xFFD61E53)],
      glyph: '✂',
      players: '2 players',
      duration: '~1 min',
      difficulty: 'Easy',
      description:
          'Rounds of pure nerve. Read your opponent and strike first.',
      steps: [
        'Pick rock, paper or scissors at the same time',
        'Rock beats scissors, scissors beat paper, paper beats rock',
        'Win the most rounds to take the match',
      ],
    ),
    _GameOption(
      type: 'chess',
      title: 'Chess',
      subtitle: 'Classic strategy · 1v1',
      icon: Icons.sports_esports_rounded,
      gradient: [Color(0xFF1E1B4B), Color(0xFF3730A3)],
      glyph: '♞',
      players: '2 players',
      duration: '~10 min',
      difficulty: 'Hard',
      description:
          'The timeless strategy game. Plan ahead, control the centre and checkmate the king.',
      steps: [
        'Move pieces by their own rules, one turn each',
        'Capture rival pieces and protect your king',
        'Trap the enemy king to win by checkmate',
      ],
    ),
  ];

  static const _GameOption _rajaMantriGame = _GameOption(
    type: 'rajamantri',
    title: 'Raja Mantri',
    subtitle: 'Chor Sipahi · 4P',
    icon: Icons.military_tech_rounded,
    gradient: [Color(0xFF0F9488), Color(0xFF064E4A)],
    glyph: '♛',
    players: '4 players',
    duration: '~5 min',
    difficulty: 'Medium',
    description:
        'Chor Sipahi with four players. Draw a role, hide your score and guess the thief.',
    steps: [
      'Everyone secretly draws Raja, Mantri, Sipahi or Chor',
      'The Mantri guesses who the Chor is',
      'A right guess scores big, a wrong one hands points to the Chor',
    ],
  );

  @override
  void initState() {
    super.initState();
    unawaited(_loadLastPlayed());
    GameHistoryService.revision.addListener(_onGameHistoryChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadPendingInvitations();
    });
  }

  @override
  void dispose() {
    GameHistoryService.revision.removeListener(_onGameHistoryChanged);
    if (_invitationSocket != null) {
      _invitationSocket!.onGameInvitationReceived = null;
    }
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onGameHistoryChanged() {
    if (mounted && _statsUsername.isNotEmpty) {
      _statsLoadFuture = _loadStats(_statsUsername);
    }
  }

  Future<void> _loadPendingInvitations() async {
    final socket = _invitationSocket;
    if (socket == null || !socket.isConnected) return;
    try {
      final invitations = await socket.getPendingGameInvitations();
      if (!mounted) return;
      setState(() => _pendingInviteCount = invitations.length);
    } catch (_) {
      // A transient socket reconnect must not block the Games screen.
    }
  }

  void _handleIncomingGameInvitation(Map invitation) {
    if (!mounted) return;
    final id = invitation['messageId']?.toString() ?? '';
    if (id.isEmpty || !_countedInvitationIds.add(id)) return;
    setState(() => _pendingInviteCount++);
  }

  Future<void> _openInvitations() async {
    _searchFocusNode.unfocus();
    final socket = _invitationSocket;
    if (socket == null || !socket.isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reconnect to view game invitations.')),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GameInvitationsScreen(socket: socket),
      ),
    );
    if (mounted) {
      _invitationSocket?.onGameInvitationReceived = _handleIncomingGameInvitation;
      unawaited(_loadPendingInvitations());
    }
  }

  Future<void> _loadLastPlayed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final gameType = prefs.getString(_lastPlayedKey);
      if (!mounted || gameType == null || gameType.trim().isEmpty) return;
      final knownGame = <_GameOption>[..._games, _rajaMantriGame]
          .any((game) => game.type == gameType);
      if (knownGame && _lastPlayedGameType != gameType) {
        setState(() => _lastPlayedGameType = gameType);
      }
    } catch (_) {
      // Local game history is optional; the Games hub remains usable without it.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final socket = Provider.of<SocketService?>(context);
    if (!identical(socket, _invitationSocket)) {
      if (_invitationSocket != null) {
        _invitationSocket!.onGameInvitationReceived = null;
      }
      _invitationSocket = socket;
      if (socket != null) {
        socket.onGameInvitationReceived = _handleIncomingGameInvitation;
      }
    }
    final connected = socket?.isConnected == true;
    if (connected && !_wasSocketConnected) {
      unawaited(_loadPendingInvitations());
    }
    _wasSocketConnected = connected;
    final user = Provider.of<AuthService?>(context)?.user;
    final username = user?.username.trim() ?? '';
    if (username.toLowerCase() != _statsUsername.toLowerCase()) {
      _statsUsername = username;
      _statsLoadFuture = _loadStats(username, reset: true);
    }
  }

  Future<void> _loadStats(String username, {bool reset = false}) async {
    final generation = ++_statsLoadGeneration;
    if (mounted) {
      setState(() {
        _statsLoading = username.isNotEmpty;
        _statsCloudUnavailable = false;
        if (reset) {
          _stats = GameStatsSnapshot.empty;
          _statsHasSnapshot = false;
        }
      });
    }
    if (username.isEmpty) {
      if (mounted && generation == _statsLoadGeneration) {
        setState(() {
          _statsLoading = false;
          _statsHasSnapshot = false;
          _statsCloudUnavailable = false;
        });
      }
      return;
    }

    final result = await GameHistoryService.loadWithStatus(
      username,
      onLocalCacheLoaded: (cached) {
        if (!mounted ||
            generation != _statsLoadGeneration ||
            _statsUsername.toLowerCase() != username.toLowerCase()) return;
        setState(() {
          _stats = cached;
          _statsHasSnapshot = true;
        });
      },
    );
    if (!mounted ||
        generation != _statsLoadGeneration ||
        _statsUsername.toLowerCase() != username.toLowerCase()) return;
    setState(() {
      _stats = result.snapshot;
      _statsHasSnapshot = result.cloudSynced || result.hasLocalCache;
      _statsCloudUnavailable = !result.cloudSynced;
      _statsLoading = false;
    });
  }

  void _openGameByType(String gameType) {
    final options = <_GameOption>[..._games, _rajaMantriGame];
    final selected = options.where((game) => game.type == gameType);
    unawaited(_openGame(selected.isEmpty ? _games.first : selected.first));
  }

  Future<void> _openGame(_GameOption game) async {
    if (!mounted) return;
    // The game lobby displays the same XP level shown on the Games profile.
    // Wait for the initial history/cloud refresh so a quick tap cannot send a
    // temporary default Level 1 into random matchmaking.
    final pendingStatsLoad = _statsLoadFuture;
    if (pendingStatsLoad != null) await pendingStatsLoad;
    if (!mounted) return;
    _searchFocusNode.unfocus();
    setState(() => _lastPlayedGameType = game.type);
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_lastPlayedKey, game.type);
      } catch (_) {
        // The current session still reflects the last selection if persistence fails.
      }
    }());
    if (game.type == 'rajamantri') {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const RajaMantriLobbyScreen(),
        ),
      );
      if (mounted) _statsLoadFuture = _loadStats(_statsUsername);
      return;
    }
    final screen = GameLobbyScreen(
      gameType: game.type,
      title: game.title == 'Rock Paper' ? 'Rock Paper Scissors' : game.title,
      subtitle: game.subtitle,
      icon: game.icon,
      playerLevel: _stats.level,
    );
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => screen),
    );
    if (mounted) _statsLoadFuture = _loadStats(_statsUsername);
  }

  Future<void> _openHistory(String username) async {
    _searchFocusNode.unfocus();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GameHistoryScreen(username: username),
      ),
    );
    if (mounted) _statsLoadFuture = _loadStats(_statsUsername);
  }

  static bool _sameGameType(String a, String b) {
    String normalize(String value) {
      final v = value.toLowerCase().replaceAll('_', '');
      return v == 'rmcs' ? 'rajamantri' : v;
    }

    return normalize(a) == normalize(b);
  }

  GameTypeStats? _statsForGame(String type) {
    for (final entry in _stats.gameBreakdown) {
      if (_sameGameType(entry.gameType, type)) return entry;
    }
    return null;
  }

  /// Tapping a card shows a quick info sheet. The card's own Play button still
  /// jumps straight into the lobby.
  void _showGameInfo(_GameOption game) {
    _searchFocusNode.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _GameInfoSheet(
        game: game,
        typeStats: _statsForGame(game.type),
        hasSnapshot: _statsHasSnapshot,
        streak: _stats.currentWinStreak(game.type),
        onPlay: () {
          Navigator.of(sheetContext).pop();
          _openGame(game);
        },
      ),
    );
  }

  List<_GameOption> get _filteredGames {
    final categoryGames = switch (_activeCategory) {
      '2 Player' => _games,
      '3 P / 4 P' => <_GameOption>[_rajaMantriGame],
      _ => <_GameOption>[..._games, _rajaMantriGame],
    };
    if (_searchQuery.isEmpty) return categoryGames;
    return categoryGames.where((g) {
      final q = _searchQuery.toLowerCase();
      return g.title.toLowerCase().contains(q) ||
          g.subtitle.toLowerCase().contains(q) ||
          (g.type == 'rps' && 'rock paper scissors'.contains(q));
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    if (_prevBottomInset > 0 && bottomInset == 0 && _searchFocusNode.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchFocusNode.hasFocus) {
          _searchFocusNode.unfocus();
        }
      });
    }
    _prevBottomInset = bottomInset;

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final user = Provider.of<AuthService?>(context)?.user;
    final displayName = user?.displayName.trim().isNotEmpty == true
        ? user!.displayName.trim()
        : (user?.username.trim().isNotEmpty == true ? user!.username : 'Harsh');
    final username = user?.username.trim() ?? 'harsh';
    final filtered = _filteredGames;
    final topInset = MediaQuery.paddingOf(context).top;

    void openDetailedStats() {
      _searchFocusNode.unfocus();
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * .84,
            ),
            child: SingleChildScrollView(
              child: _GameProfileHeroCard(
                displayName: displayName,
                username: username,
                photoUrl: user?.photoUrl ?? '',
                stats: _stats,
                statsLoading: _statsLoading,
                hasSnapshot: _statsHasSnapshot,
                cloudUnavailable: _statsCloudUnavailable,
                onHistoryTap: () {
                  Navigator.of(sheetContext).pop();
                  _openHistory(username);
                },
                onLeaderboardTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const LeaderboardScreen(),
                    ),
                  );
                },
                onAchievementsTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => GameAchievementsScreen(
                        matches: _stats.matches,
                        username: username,
                        onPlayNow: _openGameByType,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_searchFocusNode.hasFocus,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searchFocusNode.hasFocus) {
          _searchFocusNode.unfocus();
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          if (_searchFocusNode.hasFocus) _searchFocusNode.unfocus();
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            top: false,
            bottom: false,
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _GamesProfileHeaderDelegate(
                    expandedExtent: 346 + topInset,
                    collapsedExtent: topInset + 64,
                    topInset: topInset,
                    profileBuilder: (progress) => _GamesProfileHeader(
                      progress: progress,
                      topInset: topInset,
                      displayName: displayName,
                      username: username,
                      photoUrl: user?.photoUrl ?? '',
                      stats: _stats,
                      hasSnapshot: _statsHasSnapshot,
                      statsLoading: _statsLoading,
                      cloudUnavailable: _statsCloudUnavailable,
                      onSearchTap: () {
                        setState(() {
                          _showSearch = !_showSearch;
                          if (!_showSearch) {
                            _searchController.clear();
                            _searchQuery = '';
                            _searchFocusNode.unfocus();
                          }
                        });
                        if (_showSearch) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _searchFocusNode.requestFocus();
                          });
                        }
                      },
                      moreAction: _GamesOverflowMenu(
                        pendingInviteCount: _pendingInviteCount,
                        actionIconColor: Colors.white,
                        onInvitations: _openInvitations,
                        onLeaderboard: () {
                          _searchFocusNode.unfocus();
                          Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => const LeaderboardScreen(),
                            ),
                          );
                        },
                        onHistory: () => _openHistory(username),
                        onAchievements: () {
                          _searchFocusNode.unfocus();
                          Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => GameAchievementsScreen(
                                matches: _stats.matches,
                                username: username,
                                onPlayNow: _openGameByType,
                              ),
                            ),
                          );
                        },
                      ),
                      onAvatarTap: widget.onOpenSettings,
                      onStatsTap: openDetailedStats,
                    ),
                  ),
                ),
                if (_showSearch)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 2),
                      child: Container(
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: theme.colorScheme.primary
                                  .withValues(alpha: isDark ? .08 : .04),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: TextField(
                          controller: _searchController,
                          focusNode: _searchFocusNode,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _searchFocusNode.unfocus(),
                          cursorColor: theme.colorScheme.primary,
                          onChanged: (value) => setState(
                            () => _searchQuery = value.trim().toLowerCase(),
                          ),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 14,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              size: 22,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            hintText: 'Search games',
                            hintStyle: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: _GamesSegmentedControl(
                      labels: const ['All', '2 Player', '3–4 Player'],
                      values: const ['All', '2 Player', '3 P / 4 P'],
                      selected: _activeCategory,
                      onChanged: (value) =>
                          setState(() => _activeCategory = value),
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
                if (filtered.isEmpty && _searchQuery.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 32,
                      ),
                      child: Center(
                        child: Text(
                          'No games found for "$_searchQuery"',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white60
                                : const Color(0xFF7E7A9C),
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        childAspectRatio: 1.02,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          if (index == filtered.length) {
                            return _Entrance(
                              key: ValueKey('soon-$_activeCategory'),
                              index: index,
                              child: _GameComingSoonGridCard(isDark: isDark),
                            );
                          }
                          final game = filtered[index];
                          return _Entrance(
                            key: ValueKey('${game.type}-$_activeCategory'),
                            index: index,
                            child: _GameGridCard(
                              game: game,
                              streakCount: _stats.currentWinStreak(game.type),
                              isLastPlayed: _lastPlayedGameType == game.type,
                              onOpen: () => _showGameInfo(game),
                              onPlay: () => _openGame(game),
                            ),
                          );
                        },
                        childCount:
                            filtered.length + (_searchQuery.isEmpty ? 1 : 0),
                      ),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 116)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


double _gamesHeaderLerp(double a, double b, double t) => a + (b - a) * t;

/// Collapsing profile header for the Games hub. It follows the same sliver
/// morph used by Settings: the avatar travels to the leading edge while the
/// name, banner and supporting details compress into a compact toolbar.
class _GamesProfileHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _GamesProfileHeaderDelegate({
    required this.expandedExtent,
    required this.collapsedExtent,
    required this.topInset,
    required this.profileBuilder,
  });

  final double expandedExtent;
  final double collapsedExtent;
  final double topInset;
  final Widget Function(double progress) profileBuilder;

  @override
  double get minExtent => collapsedExtent;

  @override
  double get maxExtent => expandedExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final range = (maxExtent - minExtent).clamp(1.0, double.infinity);
    final progress = (shrinkOffset / range).clamp(0.0, 1.0).toDouble();
    return profileBuilder(progress);
  }

  @override
  bool shouldRebuild(covariant _GamesProfileHeaderDelegate oldDelegate) =>
      expandedExtent != oldDelegate.expandedExtent ||
      collapsedExtent != oldDelegate.collapsedExtent ||
      topInset != oldDelegate.topInset ||
      profileBuilder != oldDelegate.profileBuilder;
}

class _GamesProfileHeader extends StatelessWidget {
  const _GamesProfileHeader({
    required this.progress,
    required this.topInset,
    required this.displayName,
    required this.username,
    required this.photoUrl,
    required this.stats,
    required this.hasSnapshot,
    required this.statsLoading,
    required this.cloudUnavailable,
    required this.onSearchTap,
    required this.moreAction,
    required this.onAvatarTap,
    required this.onStatsTap,
  });

  final double progress;
  final double topInset;
  final String displayName;
  final String username;
  final String photoUrl;
  final GameStatsSnapshot stats;
  final bool hasSnapshot;
  final bool statsLoading;
  final bool cloudUnavailable;
  final VoidCallback onSearchTap;
  final Widget moreAction;
  final VoidCallback? onAvatarTap;
  final VoidCallback onStatsTap;

  String _levelLabel() {
    if (!hasSnapshot) return 'Level —';
    final level = stats.level;
    const numerals = [
      'I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X',
    ];
    return level > 0 && level <= numerals.length
        ? 'Level ${numerals[level - 1]}'
        : 'Level $level';
  }

  @override
  Widget build(BuildContext context) {
    final collapse = progress.clamp(0.0, 1.0).toDouble();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.primary;
    final dark = theme.brightness == Brightness.dark;
    final ink = colors.onSurface;
    final muted = colors.onSurfaceVariant;
    final page = NovynTheme.pageBg(context);
    final content = colors.onPrimary;
    final bannerStart = Color.lerp(accent, Colors.white, dark ? .04 : .02)!;
    final bannerEnd = Color.lerp(accent, Colors.black, dark ? .34 : .24)!;
    const ringColor = Color(0xFFFFB547);
    final bestStreak = stats.gameBreakdown.fold<int>(
      0,
      (best, game) =>
          game.longestWinStreak > best ? game.longestWinStreak : best,
    );

    // Match the Settings profile header's exact expanded/collapsed geometry:
    // centered profile identity while expanded, then a left-anchored identity
    // cluster with circular actions when pinned.
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final actionSize = _gamesHeaderLerp(46, 38, collapse);
        final avatarBox = _gamesHeaderLerp(112, 56, collapse);
        final avatarSize = _gamesHeaderLerp(82, 34, collapse);
        final avatarLeft = _gamesHeaderLerp((width - 112) / 2, 30, collapse);
        final avatarTop = _gamesHeaderLerp(
          140 + topInset,
          topInset + 3,
          collapse,
        );
        final nameTop = _gamesHeaderLerp(
          233 + topInset,
          topInset + 12,
          collapse,
        );
        final nameLeft = _gamesHeaderLerp(18, 94, collapse);
        final nameRight = _gamesHeaderLerp(18, 112, collapse);
        final nameHeight = _gamesHeaderLerp(31, 20, collapse);
        final nameFont = _gamesHeaderLerp(25, 14, collapse);
        final usernameTop = _gamesHeaderLerp(
          267 + topInset,
          topInset + 36,
          collapse,
        );
        final usernameFont = _gamesHeaderLerp(13.5, 10.5, collapse);
        final bannerHeight = _gamesHeaderLerp(
          180 + topInset,
          topInset + 64,
          collapse,
        );
        final bannerRadius = _gamesHeaderLerp(34, 20, collapse);
        final statsOpacity = (1 - collapse).clamp(0.0, 1.0);
        final infoOpacity = (1 - collapse).clamp(0.0, 1.0);
        final infoTop = 296 + topInset;
        final infoWidth = _gamesHeaderLerp(266, 0, collapse);
        final infoHeight = _gamesHeaderLerp(42, 0, collapse);
        final infoGap = _gamesHeaderLerp(10, 0, collapse);

        Widget infoPill(String expandedValue, String compactValue) {
          return Expanded(
            child: Container(
              height: infoHeight,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .98),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: accent.withValues(alpha: .34)),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Opacity(
                    opacity: (1 - collapse / .55).clamp(0.0, 1.0),
                    child: Text(
                      expandedValue,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: const TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        color: Color(0xFF25223A),
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        height: 1,
                      ),
                    ),
                  ),
                  Opacity(
                    opacity: ((collapse - .35) / .25).clamp(0.0, 1.0),
                    child: Text(
                      compactValue,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        color: ink,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        height: 1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final expandedXp = hasSnapshot
            ? '${stats.xpIntoCurrentLevel} / ${GameStatsSnapshot.xpPerLevel} XP'
            : statsLoading && !cloudUnavailable
                ? 'Syncing XP…'
                : '— / ${GameStatsSnapshot.xpPerLevel} XP';

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: ColoredBox(color: page)),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: bannerHeight,
              child: ClipRRect(
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(bannerRadius),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [bannerStart, accent, bannerEnd],
                    ),
                  ),
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      Positioned(
                        top: _gamesHeaderLerp(-118, -66, collapse),
                        right: _gamesHeaderLerp(-56, -22, collapse),
                        child: Container(
                          width: _gamesHeaderLerp(270, 150, collapse),
                          height: _gamesHeaderLerp(270, 150, collapse),
                          decoration: BoxDecoration(
                            color: content.withValues(
                              alpha: dark ? .08 : .13,
                            ),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      if (collapse < .98)
                        Positioned(
                          top: 72,
                          left: -102,
                          child: Container(
                            width: 215,
                            height: 215,
                            decoration: BoxDecoration(
                              color: content.withValues(
                                alpha: dark ? .07 : .11,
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
            Positioned(
              top: topInset + 8,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: collapse > .92,
                child: Opacity(
                  opacity: 1 - collapse,
                  child: Center(
                    child: Transform.translate(
                      offset: const Offset(0, 4),
                      child: Text(
                        'GAMES',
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
              width: actionSize,
              height: actionSize,
              child: _GamesHeaderAction(
                size: actionSize,
                child: moreAction,
              ),
            ),
            Positioned(
              top: topInset + 8,
              right: 18,
              width: actionSize,
              height: actionSize,
              child: _GamesHeaderAction(
                size: actionSize,
                onTap: onSearchTap,
                child: Icon(
                  Icons.search_rounded,
                  color: content,
                  size: actionSize * .5,
                ),
              ),
            ),
            Positioned(
              top: topInset + 64,
              left: 20,
              right: 20,
              child: IgnorePointer(
                ignoring: collapse > .82,
                child: Opacity(
                  opacity: statsOpacity,
                  child: Transform.translate(
                    offset: Offset(0, collapse * -6),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(17),
                        onTap: onStatsTap,
                        child: Row(
                          children: [
                            Expanded(
                              child: _GlassStat(
                                value: hasSnapshot
                                    ? '${stats.competitiveWins}'
                                    : '—',
                                label: 'Wins',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _GlassStat(
                                value: hasSnapshot
                                    ? '${stats.competitiveWinRate.round()}%'
                                    : '—',
                                label: 'Win rate',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _GlassStat(
                                value: hasSnapshot ? '$bestStreak' : '—',
                                label: 'Best streak',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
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
                  onTap: onAvatarTap,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: hasSnapshot ? stats.levelProgress : 0,
                          strokeWidth: _gamesHeaderLerp(4.5, 2.7, collapse),
                          strokeCap: StrokeCap.round,
                          backgroundColor: ringColor.withValues(alpha: .22),
                          valueColor:
                              const AlwaysStoppedAnimation<Color>(ringColor),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.all(
                          _gamesHeaderLerp(7, 3.5, collapse),
                        ),
                        child: ClipOval(
                          child: SizedBox(
                            width: avatarSize,
                            height: avatarSize,
                            child: UserAvatar(
                              name: displayName.isNotEmpty
                                  ? displayName
                                  : username,
                              photoUrl: photoUrl,
                              radius: avatarSize / 2,
                              showOnlineIndicator: false,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: nameLeft,
              right: nameRight,
              top: nameTop,
              height: nameHeight,
              child: Align(
                alignment: Alignment.lerp(
                  Alignment.center,
                  Alignment.centerLeft,
                  collapse,
                )!,
                child: Text(
                  displayName.isNotEmpty ? displayName : 'Player',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: collapse < .5 ? TextAlign.center : TextAlign.start,
                  style: TextStyle(
                    color: Color.lerp(ink, content, collapse),
                    fontFamily: 'PlusJakartaSans',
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
              height: _gamesHeaderLerp(20, 16, collapse),
              child: Align(
                alignment: Alignment.lerp(
                  Alignment.topCenter,
                  Alignment.centerLeft,
                  collapse,
                )!,
                child: Opacity(
                  opacity: 1 - collapse,
                  child: Text(
                    '@$username',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: collapse < .5 ? TextAlign.center : TextAlign.start,
                    style: TextStyle(
                      color: Color.lerp(
                        muted,
                        content.withValues(alpha: .76),
                        collapse,
                      ),
                      fontFamily: 'PlusJakartaSans',
                      fontSize: usernameFont,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: infoTop,
              left: (width - infoWidth) / 2,
              width: infoWidth,
              height: infoHeight,
              child: IgnorePointer(
                ignoring: collapse > .9,
                child: Opacity(
                  opacity: infoOpacity,
                  child: Row(
                    children: [
                      infoPill(
                        _levelLabel(),
                        hasSnapshot ? 'LV ${stats.level}' : 'LV —',
                      ),
                      SizedBox(width: infoGap),
                      infoPill(
                        expandedXp,
                        hasSnapshot
                            ? '${stats.xpIntoCurrentLevel} XP'
                            : statsLoading && !cloudUnavailable
                                ? 'SYNC…'
                                : 'XP —',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _GamesHeaderAction extends StatelessWidget {
  const _GamesHeaderAction({
    required this.size,
    required this.child,
    this.onTap,
  });

  final double size;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Theme.of(context).colorScheme.onPrimary;
    return Tooltip(
      message: 'Games action',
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
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

enum _GamesMenuAction { invitations, leaderboard, history, achievements }

class _GamesOverflowMenu extends StatelessWidget {
  const _GamesOverflowMenu({
    required this.pendingInviteCount,
    required this.onInvitations,
    required this.onLeaderboard,
    required this.onHistory,
    required this.onAchievements,
    this.actionIconColor,
  });

  final int pendingInviteCount;
  final Color? actionIconColor;
  final VoidCallback onInvitations;
  final VoidCallback onLeaderboard;
  final VoidCallback onHistory;
  final VoidCallback onAchievements;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.primary;

    Widget menuRow(IconData icon, String title, {int badge = 0}) {
      return SizedBox(
        width: 204,
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .11),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 19, color: accent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
            ),
            if (badge > 0)
              Container(
                constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  badge > 99 ? '99+' : '$badge',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return PopupMenuButton<_GamesMenuAction>(
      tooltip: 'More game options',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 10),
      padding: EdgeInsets.zero,
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: .16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      constraints: const BoxConstraints(minWidth: 232),
      onSelected: (action) {
        switch (action) {
          case _GamesMenuAction.invitations:
            onInvitations();
            break;
          case _GamesMenuAction.leaderboard:
            onLeaderboard();
            break;
          case _GamesMenuAction.history:
            onHistory();
            break;
          case _GamesMenuAction.achievements:
            onAchievements();
            break;
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem<_GamesMenuAction>(
          value: _GamesMenuAction.invitations,
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: menuRow(
            Icons.mail_outline_rounded,
            'Game invitations',
            badge: pendingInviteCount,
          ),
        ),
        PopupMenuItem<_GamesMenuAction>(
          value: _GamesMenuAction.leaderboard,
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: menuRow(Icons.emoji_events_outlined, 'Leaderboard'),
        ),
        PopupMenuItem<_GamesMenuAction>(
          value: _GamesMenuAction.history,
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: menuRow(Icons.history_rounded, 'Match history'),
        ),
        PopupMenuItem<_GamesMenuAction>(
          value: _GamesMenuAction.achievements,
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: menuRow(Icons.military_tech_rounded, 'Achievements'),
        ),
      ],
      child: SizedBox(
        width: 38,
        height: 38,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: Icon(
                Icons.more_horiz_rounded,
                size: 24,
                color: actionIconColor ?? accent,
              ),
            ),
            if (pendingInviteCount > 0)
              Positioned(
                top: 3,
                right: 3,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    pendingInviteCount > 9 ? '9+' : '$pendingInviteCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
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

// ── Filter: sliding segmented control ────────────────────────────────────────
//
// One gradient thumb glides between equal-width segments (480ms, easeOutBack
// for a soft spring overshoot). No per-segment measuring is needed.

class _GamesSegmentedControl extends StatelessWidget {
  const _GamesSegmentedControl({
    required this.labels,
    required this.values,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final List<String> values;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = colors.primary;
    final index = values.indexOf(selected).clamp(0, values.length - 1);

    return Container(
      height: 52,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: dark ? colors.surface : Colors.white,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(
          color: accent.withValues(alpha: dark ? .24 : .18),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: dark ? .04 : .055),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segment = constraints.maxWidth / values.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutBack,
                left: index * segment,
                top: 0,
                bottom: 0,
                width: segment,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(25),
                    color: accent,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        accent,
                        Color.lerp(accent, Colors.white, .16)!,
                      ],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(alpha: dark ? .22 : .20),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < values.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (i == index) return;
                          HapticFeedback.selectionClick();
                          onChanged(values[i]);
                        },
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 250),
                            style: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 13,
                              fontWeight: i == index
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: i == index
                                  ? Colors.white
                                  : (dark
                                      ? colors.onSurfaceVariant
                                      : const Color(0xFF68627F)),
                            ),
                            child: Text(labels[i]),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

// ── Player card ──────────────────────────────────────────────────────────────

class _GameProfileHeroCard extends StatefulWidget {
  const _GameProfileHeroCard({
    required this.displayName,
    required this.username,
    required this.photoUrl,
    required this.stats,
    required this.statsLoading,
    required this.hasSnapshot,
    required this.cloudUnavailable,
    required this.onHistoryTap,
    required this.onLeaderboardTap,
    required this.onAchievementsTap,
  });

  final String displayName;
  final String username;
  final String photoUrl;
  final GameStatsSnapshot stats;
  final bool statsLoading;
  final bool hasSnapshot;
  final bool cloudUnavailable;
  final VoidCallback onHistoryTap;
  final VoidCallback onLeaderboardTap;
  final VoidCallback onAchievementsTap;

  @override
  State<_GameProfileHeroCard> createState() => _GameProfileHeroCardState();
}

class _GameProfileHeroCardState extends State<_GameProfileHeroCard> {
  bool _expanded = false;

  String _v(Object value) => widget.hasSnapshot ? '$value' : '—';

  Widget _quickStats(GameStatsSnapshot stats) {
    final bestStreak = stats.gameBreakdown.fold<int>(
      0,
      (best, g) => g.longestWinStreak > best ? g.longestWinStreak : best,
    );
    return Row(
      children: [
        Expanded(
          child: _GlassStat(
            value: _v(stats.competitiveWins),
            label: 'Wins',
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _GlassStat(
            value: widget.hasSnapshot
                ? '${stats.competitiveWinRate.round()}%'
                : '—',
            label: 'Win rate',
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _GlassStat(
            value: _v(bestStreak),
            label: 'Best streak',
          ),
        ),
      ],
    );
  }

  Widget _expandedContent(GameStatsSnapshot stats) {
    final total = stats.competitiveTotal;
    final wins = stats.competitiveWins;
    final losses = stats.competitiveLosses;
    final draws = stats.competitiveDraws;
    final practiceMatches = stats.practiceMatches;
    final winRate = stats.competitiveWinRate.round();
    const track = Color(0x40FFFFFF);

    ButtonStyle glassButton() => FilledButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.white.withValues(alpha: .2),
          elevation: 0,
          minimumSize: const Size.fromHeight(46),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _GlassStat(value: _v(total), label: 'PvP')),
            const SizedBox(width: 8),
            Expanded(child: _GlassStat(value: _v(wins), label: 'Wins')),
            const SizedBox(width: 8),
            Expanded(child: _GlassStat(value: _v(losses), label: 'Losses')),
            const SizedBox(width: 8),
            Expanded(child: _GlassStat(value: _v(draws), label: 'Draws')),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            const Text(
              'Win rate',
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: 7,
                  child: total == 0
                      ? Container(color: track)
                      : Row(
                          children: [
                            if (wins > 0)
                              Expanded(
                                flex: wins,
                                child: Container(color: const Color(0xFF4ADE80)),
                              ),
                            if (draws > 0)
                              Expanded(
                                flex: draws,
                                child: Container(color: const Color(0xFFDDD6FE)),
                              ),
                            if (losses > 0)
                              Expanded(
                                flex: losses,
                                child: Container(color: const Color(0xFFFB7185)),
                              ),
                          ],
                        ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              widget.hasSnapshot ? '$winRate%' : '—',
              style: const TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Color(0xFFBBF7D0),
              ),
            ),
          ],
        ),
        if (practiceMatches > 0) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(Icons.smart_toy_rounded,
                    size: 17, color: Colors.white70),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Practice matches',
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.white70,
                    ),
                  ),
                ),
                Text(
                  '$practiceMatches',
                  style: const TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (stats.gameBreakdown.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'By game',
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 9),
          for (final game in stats.gameBreakdown) ...[
            _GameBreakdownTile(stats: game),
            const SizedBox(height: 8),
          ],
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: widget.onHistoryTap,
                icon: const Icon(Icons.history_rounded, size: 19),
                label: const Text('Game History'),
                style: glassButton(),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: FilledButton.icon(
                onPressed: widget.onLeaderboardTap,
                icon: const Icon(Icons.emoji_events_rounded, size: 19),
                label: const Text('Leaderboard'),
                style: glassButton(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: widget.onAchievementsTap,
            icon: const Icon(Icons.military_tech_rounded, size: 19),
            label: const Text('Achievements'),
            style: glassButton(),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final stats = widget.stats;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final gradient = <Color>[
      Color.lerp(accent, Colors.black, .14)!,
      accent,
      Color.lerp(accent, Colors.white, .3)!,
    ];

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: .3),
            blurRadius: 26,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -30,
            top: -50,
            child: Container(
              width: 150,
              height: 150,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: .12),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !_expanded),
                    borderRadius: BorderRadius.circular(24),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 56,
                          height: 56,
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.center,
                            children: [
                              SizedBox.expand(
                                child: CircularProgressIndicator(
                                  // Keep the loading state visually neutral; an
                                  // indeterminate animation prevents widget
                                  // tests and low-motion users from ever
                                  // settling.
                                  value: widget.hasSnapshot
                                      ? stats.levelProgress
                                      : 0.0,
                                  strokeWidth: 4,
                                  strokeCap: StrokeCap.round,
                                  backgroundColor:
                                      Colors.white.withValues(alpha: .28),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                    Colors.white,
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(6),
                                child: UserAvatar(
                                  name: widget.displayName.isNotEmpty
                                      ? widget.displayName
                                      : widget.username,
                                  photoUrl: widget.photoUrl,
                                  radius: 22,
                                ),
                              ),
                              Positioned(
                                right: -5,
                                bottom: -2,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    widget.hasSnapshot
                                        ? 'Lv${stats.level}'
                                        : 'Lv—',
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.displayName.isNotEmpty
                                    ? widget.displayName
                                    : 'Player',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 7),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: LinearProgressIndicator(
                                  value: widget.hasSnapshot
                                      ? stats.levelProgress
                                      : 0.0,
                                  minHeight: 7,
                                  backgroundColor:
                                      Colors.white.withValues(alpha: .28),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                    Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                widget.hasSnapshot
                                    ? '${stats.xpIntoCurrentLevel} / ${GameStatsSnapshot.xpPerLevel} XP · ${stats.xpToNextLevel} to Level ${stats.level + 1}'
                                    : widget.statsLoading
                                        ? 'Syncing account progress…'
                                        : widget.cloudUnavailable
                                            ? 'Could not sync cloud progress'
                                            : 'Game progress not loaded',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: widget.cloudUnavailable &&
                                          !widget.hasSnapshot
                                      ? const Color(0xFFFECACA)
                                      : Colors.white.withValues(alpha: .9),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: .2),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            _expanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            color: Colors.white,
                            size: 23,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                AnimatedSize(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeInOutCubic,
                  alignment: Alignment.topCenter,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: KeyedSubtree(
                      key: ValueKey<bool>(_expanded),
                      child: SizedBox(
                        width: double.infinity,
                        child: _expanded
                            ? _expandedContent(stats)
                            : _quickStats(stats),
                      ),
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
}

class _GlassStat extends StatelessWidget {
  const _GlassStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .17),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w900,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: .9),
            ),
          ),
        ],
      ),
    );
  }
}

class _GameBreakdownTile extends StatelessWidget {
  const _GameBreakdownTile({required this.stats});

  final GameTypeStats stats;

  @override
  Widget build(BuildContext context) {
    final title = switch (stats.gameType) {
      'tictactoe' => 'Tic-Tac-Toe',
      'rps' => 'Rock Paper Scissors',
      'chess' => 'Chess',
      'rajamantri' || 'raja_mantri' || 'rmcs' => 'Raja Mantri',
      _ => 'Novyn Game',
    };
    final icon = switch (stats.gameType) {
      'tictactoe' => Icons.tag_rounded,
      'rps' => Icons.content_cut_rounded,
      'rajamantri' || 'raja_mantri' || 'rmcs' => Icons.military_tech_rounded,
      _ => Icons.sports_esports_rounded,
    };
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .2),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 20, color: Colors.white),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${stats.winRate.round()}%',
                      style: const TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFBBF7D0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${stats.total} matches · ${stats.wins}W / ${stats.losses}L / ${stats.draws}D',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: .8),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Streak ${stats.currentWinStreak} · Best ${stats.longestWinStreak}',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: .8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Cards ────────────────────────────────────────────────────────────────────

/// Fade + rise entrance. Each card starts 70ms after the previous one.
/// Re-keyed per filter, so switching filters replays it.
class _Entrance extends StatelessWidget {
  const _Entrance({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final delay = index * 70;
    final total = 480 + delay;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(delay / total, 1, curve: Curves.easeOutCubic),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 16),
          child: child,
        ),
      ),
    );
  }
}

class _GameGridCard extends StatefulWidget {
  const _GameGridCard({
    required this.game,
    required this.streakCount,
    required this.isLastPlayed,
    required this.onOpen,
    required this.onPlay,
  });

  final _GameOption game;
  final int streakCount;
  final bool isLastPlayed;
  final VoidCallback onOpen;
  final VoidCallback onPlay;

  @override
  State<_GameGridCard> createState() => _GameGridCardState();
}

class _GameGridCardState extends State<_GameGridCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final isChess = game.type == 'chess';

    return AnimatedScale(
      scale: _pressed ? .97 : 1,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onOpen,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: game.gradient,
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: game.gradient.last.withValues(alpha: isDark ? 0.34 : 0.28),
                blurRadius: 14,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: -30,
                top: -30,
                child: Container(
                  width: 100,
                  height: 100,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: .12),
                  ),
                ),
              ),
              Positioned(
                right: -8,
                bottom: 40,
                child: Transform.rotate(
                  angle: -.21,
                  child: Text(
                    game.glyph,
                    style: TextStyle(
                      fontSize: 76,
                      height: 1,
                      color: Colors.white.withValues(alpha: .16),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: isChess
                              ? const Text(
                                  '♞',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Color(0xFFF5C451),
                                    fontSize: 25,
                                    height: 1,
                                    fontWeight: FontWeight.w700,
                                  ),
                                )
                              : Icon(game.icon, color: Colors.white, size: 22),
                        ),
                        if (widget.isLastPlayed) ...[
                          Tooltip(
                            message: 'Last played',
                            child: Container(
                              key: ValueKey('last-played-${game.type}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: .2),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Text(
                                'LAST',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: .4,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.local_fire_department_rounded,
                                  color: Color(0xFFFFD166), size: 15),
                              const SizedBox(width: 3),
                              Text(
                                '${widget.streakCount}',
                                key: ValueKey('game-streak-${game.type}'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      game.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      game.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.88),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      child: InkWell(
                        onTap: widget.onPlay,
                        borderRadius: BorderRadius.circular(22),
                        child: Container(
                          width: double.infinity,
                          height: 34,
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.play_arrow_rounded,
                                color: accent,
                                size: 19,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Play',
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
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
    );
  }
}

class _GameComingSoonGridCard extends StatelessWidget {
  const _GameComingSoonGridCard({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.primary;
    return CustomPaint(
      painter: _DashedBorderPainter(
        color: accent.withValues(alpha: isDark ? .38 : .28),
        strokeWidth: 1.5,
        dashWidth: 6,
        dashSpace: 5,
        radius: 24,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: .62),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.add_rounded,
                color: accent,
                size: 24,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Coming soon',
              style: TextStyle(
                color: accent,
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Game info bottom sheet ───────────────────────────────────────────────────

class _GameInfoSheet extends StatelessWidget {
  const _GameInfoSheet({
    required this.game,
    required this.typeStats,
    required this.hasSnapshot,
    required this.streak,
    required this.onPlay,
  });

  final _GameOption game;
  final GameTypeStats? typeStats;
  final bool hasSnapshot;
  final int streak;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final accent = colors.primary;
    final soft = accent.withValues(alpha: isDark ? .18 : .09);
    final isChess = game.type == 'chess';

    String count(int? value) => hasSnapshot ? '${value ?? 0}' : '—';
    final winRate =
        hasSnapshot ? '${(typeStats?.winRate ?? 0).round()}%' : '—';

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * .9,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(
                      color: colors.outlineVariant,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  clipBehavior: Clip.antiAlias,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: game.gradient,
                    ),
                  ),
                  child: Stack(
                    children: [
                      Positioned(
                        right: -6,
                        bottom: -26,
                        child: Transform.rotate(
                          angle: -.21,
                          child: Text(
                            game.glyph,
                            style: TextStyle(
                              fontSize: 110,
                              height: 1,
                              color: Colors.white.withValues(alpha: .16),
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: .22),
                              borderRadius: BorderRadius.circular(17),
                            ),
                            child: isChess
                                ? const Text(
                                    '♞',
                                    style: TextStyle(
                                      color: Color(0xFFF5C451),
                                      fontSize: 31,
                                      height: 1,
                                    ),
                                  )
                                : Icon(game.icon, color: Colors.white, size: 27),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  game.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -.4,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  game.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: .9),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _InfoTag(icon: Icons.groups_rounded, label: game.players),
                    _InfoTag(icon: Icons.timer_outlined, label: game.duration),
                    _InfoTag(icon: Icons.bolt_rounded, label: game.difficulty),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  game.description,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 13.5,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'How to play',
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < game.steps.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            game.steps[i],
                            style: TextStyle(
                              color: colors.onSurface,
                              fontSize: 13,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  'Your stats',
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _SheetStat(
                        value: count(typeStats?.total),
                        label: 'Matches',
                        background: soft,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SheetStat(
                        value: winRate,
                        label: 'Win rate',
                        background: soft,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SheetStat(
                        value: count(streak),
                        label: 'Streak',
                        background: soft,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SheetStat(
                        value: count(typeStats?.longestWinStreak),
                        label: 'Best',
                        background: soft,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Material(
                  color: Colors.transparent,
                  child: Ink(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      gradient: LinearGradient(colors: game.gradient),
                      boxShadow: [
                        BoxShadow(
                          color: game.gradient.last.withValues(alpha: .35),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(26),
                      onTap: onPlay,
                      child: SizedBox(
                        height: 52,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.play_arrow_rounded,
                                color: Colors.white, size: 24),
                            const SizedBox(width: 6),
                            Text(
                              'Play ${game.title}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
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
          ),
        ),
      ),
    );
  }
}

class _InfoTag extends StatelessWidget {
  const _InfoTag({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: dark ? .18 : .09),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: colors.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: colors.primary,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetStat extends StatelessWidget {
  const _SheetStat({
    required this.value,
    required this.label,
    required this.background,
  });

  final String value;
  final String label;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({
    required this.color,
    this.strokeWidth = 1.5,
    this.dashWidth = 6.0,
    this.dashSpace = 5.0,
    this.radius = 24.0,
  });

  final Color color;
  final double strokeWidth;
  final double dashWidth;
  final double dashSpace;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        strokeWidth / 2,
        strokeWidth / 2,
        size.width - strokeWidth,
        size.height - strokeWidth,
      ),
      Radius.circular(radius),
    );

    final path = Path()..addRRect(rrect);
    final metrics = path.computeMetrics();

    for (final metric in metrics) {
      double distance = 0.0;
      while (distance < metric.length) {
        final length = (distance + dashWidth < metric.length)
            ? dashWidth
            : metric.length - distance;
        final extractPath = metric.extractPath(distance, distance + length);
        canvas.drawPath(extractPath, paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.dashWidth != dashWidth ||
      oldDelegate.dashSpace != dashSpace ||
      oldDelegate.radius != radius;
}

class _GameOption {
  const _GameOption({
    required this.type,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.gradient,
    required this.glyph,
    required this.players,
    required this.duration,
    required this.difficulty,
    required this.description,
    required this.steps,
  });

  final String type;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Color> gradient;

  /// Large faded character drawn behind the card.
  final String glyph;
  final String players;
  final String duration;
  final String difficulty;
  final String description;
  final List<String> steps;
}
