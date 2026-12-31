import 'package:flutter/material.dart';

import '../../../services/game_achievement_rewards_service.dart';
import '../../../services/game_achievements_service.dart';
import '../../../services/game_history_service.dart';
import '../../../theme/novyn_theme.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class GameAchievementsScreen extends StatefulWidget {
  const GameAchievementsScreen({
    super.key,
    required this.matches,
    this.username = '',
    this.onPlayNow,
  });

  final List<GameHistoryEntry> matches;
  final String username;
  final ValueChanged<String>? onPlayNow;

  @override
  State<GameAchievementsScreen> createState() => _GameAchievementsScreenState();
}

class _GameAchievementsScreenState extends State<GameAchievementsScreen> {
  static const _gameFilters = <(String, String)>[
    ('all', 'All games'),
    ('tictactoe', 'Tic-Tac-Toe'),
    ('rps', 'RPS'),
    ('chess', 'Chess'),
    ('rajamantri', 'Raja Mantri'),
  ];

  String _statusFilter = 'All';
  String _gameFilter = 'all';
  Set<String> _claimedIds = <String>{};
  bool _loadingClaims = false;
  String? _claimingId;

  @override
  void initState() {
    super.initState();
    _loadClaims();
  }

  @override
  void didUpdateWidget(covariant GameAchievementsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.username != widget.username) _loadClaims();
  }

  Future<void> _loadClaims() async {
    if (widget.username.trim().isEmpty) return;
    setState(() => _loadingClaims = true);
    final snapshot = await GameAchievementRewardsService.load(widget.username);
    if (!mounted) return;
    setState(() {
      _claimedIds = snapshot.claimedIds;
      _loadingClaims = false;
    });
  }

  Future<void> _claim(GameAchievement achievement) async {
    if (_claimingId != null || _claimedIds.contains(achievement.id)) return;
    if (widget.username.trim().isEmpty) {
      _showMessage('Sign in to claim achievement rewards.');
      return;
    }
    setState(() => _claimingId = achievement.id);
    final claimed = await GameAchievementRewardsService.claim(
      username: widget.username,
      achievementId: achievement.id,
    );
    if (!mounted) return;
    setState(() {
      _claimingId = null;
      if (claimed) _claimedIds = {..._claimedIds, achievement.id};
    });
    if (claimed) {
      GameHistoryService.revision.value++;
      _showMessage('+${GameAchievementRewardsService.rewardXp[achievement.id] ?? 0} XP added to your game level.');
    } else {
      _showMessage('Reward could not be claimed. Reconnect and try again.');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  List<GameHistoryEntry> get _scopedMatches {
    if (_gameFilter == 'all') return widget.matches;
    return widget.matches
        .where((match) => _normalizeGame(match.gameType) == _gameFilter)
        .toList(growable: false);
  }

  String _normalizeGame(String value) {
    final normalized = value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return switch (normalized) {
      'rockpaperscissors' => 'rps',
      'rmcs' => 'rajamantri',
      _ => normalized,
    };
  }

  int _dailyPlayStreak(List<GameHistoryEntry> matches) {
    final days = matches
        .where((match) => !match.isBotMatch)
        .map((match) {
          final local = match.playedAt.toLocal();
          return DateTime(local.year, local.month, local.day);
        })
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
    if (days.isEmpty) return 0;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final latest = days.first;
    if (latest.isAfter(today) || today.difference(latest).inDays > 1) return 0;

    var streak = 1;
    for (var index = 1; index < days.length; index++) {
      if (days[index - 1].difference(days[index]).inDays != 1) break;
      streak++;
    }
    return streak;
  }

  String _suggestedGame(List<GameHistoryEntry> matches) {
    if (_gameFilter != 'all') return _gameFilter;
    final counts = <String, int>{};
    for (final match in matches.where((item) => !item.isBotMatch)) {
      final game = _normalizeGame(match.gameType);
      if (_gameFilters.any((filter) => filter.$1 == game)) {
        counts[game] = (counts[game] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return 'tictactoe';
    return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  int _goalPriority(String id) => switch (id) {
        'unstoppable' => 8,
        'hat_trick' => 7,
        'first_victory' => 6,
        'five_wins' => 5,
        'all_rounder' => 4,
        'game_regular' => 3,
        'getting_started' => 2,
        'first_match' => 1,
        _ => 0,
      };

  String _nudgeText(GameAchievement achievement) {
    final remaining = (achievement.target - achievement.safeProgress).clamp(1, 999);
    switch (achievement.id) {
      case 'unstoppable':
        return '$remaining more win${remaining == 1 ? '' : 's'} in a row to unlock Unstoppable!';
      case 'hat_trick':
        return '$remaining more consecutive win${remaining == 1 ? '' : 's'} to unlock Hat Trick!';
      case 'game_regular':
        return 'Complete $remaining more human match${remaining == 1 ? '' : 'es'} to unlock Game Regular!';
      case 'five_wins':
        return 'Win $remaining more human match${remaining == 1 ? '' : 'es'} to unlock On the Board!';
      case 'all_rounder':
        return 'Play $remaining more game type${remaining == 1 ? '' : 's'} to unlock All-Rounder!';
      case 'first_victory':
        return 'Win your first human match to unlock First Victory!';
      case 'first_match':
        return 'Complete your first human match to unlock First Match!';
      default:
        return 'Complete $remaining more match${remaining == 1 ? '' : 'es'} to unlock ${achievement.title}!';
    }
  }

  String _rarity(String id) => switch (id) {
        'first_match' || 'getting_started' => 'BRONZE',
        'unstoppable' || 'all_rounder' => 'GOLD',
        _ => 'SILVER',
      };

  Color _rarityColor(String id, bool dark) => switch (_rarity(id)) {
        'BRONZE' => const Color(0xFFB7793E),
        'GOLD' => const Color(0xFFD99A16),
        _ => dark ? const Color(0xFF9A8CF7) : const Color(0xFF6654D9),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final page = dark ? const Color(0xFF08090D) : const Color(0xFFF6F4FF);
    final snapshot = GameAchievementsService.evaluate(_scopedMatches);
    final allItems = snapshot.achievements
        .where((item) => _gameFilter == 'all' || item.id != 'all_rounder')
        .toList(growable: false);
    final unlocked = allItems.where((item) => item.isUnlocked).toList();
    final inProgress = allItems.where((item) => !item.isUnlocked).toList();
    final hasAnyProgress = inProgress.any((item) => item.safeProgress > 0);
    final nextGoal = !hasAnyProgress
        ? inProgress.firstWhere(
            (item) => item.id == 'first_match',
            orElse: () => inProgress.first,
          )
        : inProgress.fold<GameAchievement?>(null, (best, item) {
            if (best == null) return item;
            if (item.progressFraction > best.progressFraction) return item;
            if (item.progressFraction < best.progressFraction) return best;
            return _goalPriority(item.id) > _goalPriority(best.id) ? item : best;
          });
    final dailyStreak = _dailyPlayStreak(widget.matches);
    final shownUnlocked = _statusFilter == 'In progress' ? <GameAchievement>[] : unlocked;
    final shownProgress = _statusFilter == 'Unlocked' ? <GameAchievement>[] : inProgress;

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 22),
                child: Row(
                  children: [
                    Material(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => Navigator.of(context).pop(),
                        child: SizedBox(
                          width: 52,
                          height: 52,
                          child: NovynIcon(Icons.arrow_back_rounded, color: colors.onSurface, size: 25),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        'Achievements',
                        style: TextStyle(
                          fontFamily: NovynTheme.fontFamily,
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.7,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _AchievementSummary(
                  unlocked: snapshot.unlocked,
                  total: allItems.length,
                  completion: allItems.isEmpty ? 0 : snapshot.unlocked / allItems.length,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: _DailyStreakCard(streak: dailyStreak),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
                child: _FilterRow(
                  selected: _statusFilter,
                  onSelected: (value) => setState(() => _statusFilter = value),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 42,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  itemCount: _gameFilters.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final filter = _gameFilters[index];
                    final selected = _gameFilter == filter.$1;
                    return ChoiceChip(
                      label: Text(filter.$2),
                      selected: selected,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _gameFilter = filter.$1),
                      labelStyle: TextStyle(
                        color: selected ? colors.primary : colors.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                      backgroundColor: colors.surface,
                      selectedColor: colors.primary.withValues(alpha: .13),
                      side: BorderSide(
                        color: selected ? colors.primary.withValues(alpha: .45) : colors.outlineVariant,
                      ),
                    );
                  },
                ),
              ),
            ),
            if (nextGoal != null && _statusFilter != 'Unlocked')
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                  child: _AlmostThereCard(
                    achievement: nextGoal,
                    rarity: _rarity(nextGoal.id),
                    rarityColor: _rarityColor(nextGoal.id, dark),
                    message: _nudgeText(nextGoal),
                    onPlayNow: () {
                      final game = _suggestedGame(widget.matches);
                      Navigator.of(context).pop();
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        widget.onPlayNow?.call(game);
                      });
                    },
                  ),
                ),
              ),
            if (shownProgress.isNotEmpty)
              SliverToBoxAdapter(
                child: _SectionHeading(
                  title: nextGoal == null ? 'In progress' : 'More to unlock',
                  count: shownProgress.length - (nextGoal == null ? 0 : 1),
                ),
              ),
            if (shownProgress.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.separated(
                  itemCount: shownProgress
                      .where((item) => nextGoal == null || item.id != nextGoal.id)
                      .length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final items = shownProgress
                        .where((item) => nextGoal == null || item.id != nextGoal.id)
                        .toList(growable: false);
                    final item = items[index];
                    return _AchievementProgressTile(
                      achievement: item,
                      rarity: _rarity(item.id),
                      rarityColor: _rarityColor(item.id, dark),
                      rewardXp: GameAchievementRewardsService.rewardXp[item.id] ?? 0,
                    );
                  },
                ),
              ),
            if (shownUnlocked.isNotEmpty)
              SliverToBoxAdapter(
                child: _SectionHeading(
                  title: 'Unlocked',
                  count: shownUnlocked.length,
                ),
              ),
            if (shownUnlocked.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    mainAxisExtent: 178,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final item = shownUnlocked[index];
                      final xp = GameAchievementRewardsService.rewardXp[item.id] ?? 0;
                      final claimed = _claimedIds.contains(item.id);
                      return _UnlockedAchievementCard(
                        achievement: item,
                        rarity: _rarity(item.id),
                        rarityColor: _rarityColor(item.id, dark),
                        rewardXp: xp,
                        claimed: claimed,
                        loading: _claimingId == item.id || _loadingClaims,
                        onClaim: () => _claim(item),
                      );
                    },
                    childCount: shownUnlocked.length,
                  ),
                ),
              ),
            if (_statusFilter != 'Unlocked')
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
                  child: const _SecretAchievementCard(),
                ),
              ),
            if (allItems.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No achievements in this category yet.'),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        ),
      ),
    );
  }
}

class _AchievementSummary extends StatelessWidget {
  const _AchievementSummary({
    required this.unlocked,
    required this.total,
    required this.completion,
  });

  final int unlocked;
  final int total;
  final double completion;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF4D37E8), Color(0xFF7955F5)],
        ),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 104,
            height: 104,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: completion,
                    strokeWidth: 9,
                    backgroundColor: Colors.white.withValues(alpha: .22),
                    valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
                Text(
                  '${(completion * 100).round()}%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 22),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Game milestones',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .9),
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$unlocked / $total',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 31,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -.8,
                  ),
                ),
                Text(
                  '${total - unlocked} more to complete the set',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .92),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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

class _DailyStreakCard extends StatelessWidget {
  const _DailyStreakCard({required this.streak});

  final int streak;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .7)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFFFF8A35).withValues(alpha: .13),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const NovynIcon(Icons.local_fire_department_rounded, color: Color(0xFFFF8736), size: 25),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Daily play streak',
                  style: TextStyle(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
                Text(
                  streak == 0 ? 'Play today to start your streak' : 'Keep it going — play again tomorrow',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '$streak day${streak == 1 ? '' : 's'}',
            style: TextStyle(
              color: dark ? const Color(0xFFFFB65C) : const Color(0xFFE87924),
              fontSize: 16,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.selected, required this.onSelected});

  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final label in const ['All', 'Unlocked', 'In progress'])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Material(
                color: selected == label ? colors.primary : colors.surface,
                borderRadius: BorderRadius.circular(18),
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => onSelected(label),
                  child: Container(
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: selected == label ? colors.primary : colors.outlineVariant,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        color: selected == label ? Colors.white : colors.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 20, 12),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontFamily: NovynTheme.fontFamily,
              color: colors.onSurface,
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
          const Spacer(),
          Text(
            '$count',
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _AlmostThereCard extends StatelessWidget {
  const _AlmostThereCard({
    required this.achievement,
    required this.rarity,
    required this.rarityColor,
    required this.message,
    required this.onPlayNow,
  });

  final GameAchievement achievement;
  final String rarity;
  final Color rarityColor;
  final String message;
  final VoidCallback onPlayNow;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    final segments = achievement.target.clamp(1, 8).toInt();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: accent.withValues(alpha: .28), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  achievement.safeProgress == 0 ? 'NEXT GOAL' : 'ALMOST THERE',
                  style: TextStyle(color: accent, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: .4),
                ),
              ),
              const Spacer(),
              Text(
                '${achievement.safeProgress} / ${achievement.target}',
                style: TextStyle(color: accent, fontSize: 14, fontWeight: FontWeight.w900),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: NovynIcon(_achievementIcon(achievement.iconKey), color: accent, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      achievement.title,
                      style: TextStyle(
                        color: colors.onSurface,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      achievement.description,
                      style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12, height: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: List.generate(segments, (index) {
              final filled = index < achievement.safeProgress;
              return Expanded(
                child: Container(
                  height: 8,
                  margin: EdgeInsets.only(right: index == segments - 1 ? 0 : 6),
                  decoration: BoxDecoration(
                    color: filled ? accent : colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _RarityPill(label: rarity, color: rarityColor),
              const SizedBox(width: 8),
              _RewardPill(xp: GameAchievementRewardsService.rewardXp[achievement.id] ?? 0),
              const Spacer(),
              FilledButton.icon(
                onPressed: onPlayNow,
                icon: const NovynIcon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Play now'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                  textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AchievementProgressTile extends StatelessWidget {
  const _AchievementProgressTile({
    required this.achievement,
    required this.rarity,
    required this.rarityColor,
    required this.rewardXp,
  });

  final GameAchievement achievement;
  final String rarity;
  final Color rarityColor;
  final int rewardXp;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(21),
      ),
      child: Row(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: NovynIcon(_achievementIcon(achievement.iconKey), color: accent, size: 25),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        achievement.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.onSurface, fontSize: 14, fontWeight: FontWeight.w900),
                      ),
                    ),
                    Text(
                      '${achievement.safeProgress}/${achievement.target}',
                      style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  achievement.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11, height: 1.25),
                ),
                const SizedBox(height: 9),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    value: achievement.progressFraction,
                    minHeight: 6,
                    backgroundColor: colors.surfaceContainerHighest,
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _RarityPill(label: rarity, color: rarityColor),
                    const SizedBox(width: 7),
                    _RewardPill(xp: rewardXp),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UnlockedAchievementCard extends StatelessWidget {
  const _UnlockedAchievementCard({
    required this.achievement,
    required this.rarity,
    required this.rarityColor,
    required this.rewardXp,
    required this.claimed,
    required this.loading,
    required this.onClaim,
  });

  final GameAchievement achievement;
  final String rarity;
  final Color rarityColor;
  final int rewardXp;
  final bool claimed;
  final bool loading;
  final VoidCallback onClaim;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 9),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            child: NovynIcon(_achievementIcon(achievement.iconKey), color: Colors.white, size: 24),
          ),
          Text(
            achievement.title,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: colors.onSurface, fontSize: 11.5, fontWeight: FontWeight.w900, height: 1.2),
          ),
          _RarityPill(label: rarity, color: rarityColor),
          Text(
            '+$rewardXp XP',
            style: TextStyle(color: accent, fontSize: 10.5, fontWeight: FontWeight.w900),
          ),
          SizedBox(
            width: double.infinity,
            height: 30,
            child: claimed
                ? OutlinedButton(
                    onPressed: null,
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: accent.withValues(alpha: .28)),
                    ),
                    child: const Text('Claimed', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
                  )
                : FilledButton(
                    onPressed: loading ? null : onClaim,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(
                      loading ? '...' : 'Claim',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _SecretAchievementCard extends StatelessWidget {
  const _SecretAchievementCard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: .7),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: accent.withValues(alpha: .35), width: 1.5),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(15),
            ),
            child: NovynIcon(Icons.help_outline_rounded, color: accent, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('???', style: TextStyle(color: colors.onSurface, fontSize: 16, fontWeight: FontWeight.w900)),
                Text(
                  'A secret achievement is waiting to be discovered.',
                  style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11.5),
                ),
              ],
            ),
          ),
          Text(
            '??? XP',
            style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w900),
          ),
        ],
      ),
    );
  }
}

class _RarityPill extends StatelessWidget {
  const _RarityPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 8.5, fontWeight: FontWeight.w900, letterSpacing: .35),
      ),
    );
  }
}

class _RewardPill extends StatelessWidget {
  const _RewardPill({required this.xp});

  final int xp;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '+$xp XP',
        style: TextStyle(color: accent, fontSize: 9, fontWeight: FontWeight.w900),
      ),
    );
  }
}

IconData _achievementIcon(String key) => switch (key) {
      'first_match' => Icons.sports_esports_rounded,
      'getting_started' => Icons.play_circle_outline_rounded,
      'game_regular' => Icons.calendar_month_rounded,
      'first_victory' => Icons.emoji_events_outlined,
      'five_wins' => Icons.workspace_premium_rounded,
      'hat_trick' => Icons.local_fire_department_rounded,
      'unstoppable' => Icons.whatshot_rounded,
      'all_rounder' => Icons.diversity_3_rounded,
      _ => Icons.military_tech_rounded,
    };
