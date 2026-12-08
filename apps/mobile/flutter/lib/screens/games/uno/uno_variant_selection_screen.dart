import 'package:flutter/material.dart';

import '../shared/lobby/game_lobby_screen.dart';

class UnoVariantSelectionScreen extends StatelessWidget {
  const UnoVariantSelectionScreen({super.key, this.playerLevel = 1});

  final int playerLevel;

  static const _variants = <_UnoVariant>[
    _UnoVariant(
      type: 'uno_classic',
      title: 'UNO Classic',
      subtitle: 'The original colour and number matching card game.',
      players: '2–4 players',
      colors: [Color(0xFFE53935), Color(0xFFB71C1C)],
      icon: Icons.style_rounded,
      tag: 'ORIGINAL',
    ),
    _UnoVariant(
      type: 'uno_flip',
      title: 'UNO Flip',
      subtitle: 'Flip to the Dark Side and turn the whole match around.',
      players: '2–4 players',
      colors: [Color(0xFF3949AB), Color(0xFF17133E)],
      icon: Icons.flip_rounded,
      tag: 'DOUBLE SIDED',
    ),
    _UnoVariant(
      type: 'uno_all_wild',
      title: 'UNO All Wild',
      subtitle: 'Every card is wild. No colour or number matching needed.',
      players: '2–4 players',
      colors: [Color(0xFF00897B), Color(0xFF004D40)],
      icon: Icons.auto_awesome_rounded,
      tag: 'CHAOS MODE',
    ),
  ];

  void _openVariant(BuildContext context, _UnoVariant variant) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GameLobbyScreen(
          gameType: variant.type,
          title: variant.title,
          subtitle: variant.players,
          icon: variant.icon,
          playerLevel: playerLevel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text('Choose your UNO'),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Text(
              'Pick a deck, invite your friends, and let the cards decide.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 22),
            for (final variant in _variants) ...[
              _UnoVariantCard(
                variant: variant,
                isDark: isDark,
                onTap: () => _openVariant(context, variant),
              ),
              const SizedBox(height: 14),
            ],
          ],
        ),
      ),
    );
  }
}

class _UnoVariant {
  const _UnoVariant({
    required this.type,
    required this.title,
    required this.subtitle,
    required this.players,
    required this.colors,
    required this.icon,
    required this.tag,
  });

  final String type;
  final String title;
  final String subtitle;
  final String players;
  final List<Color> colors;
  final IconData icon;
  final String tag;
}

class _UnoVariantCard extends StatelessWidget {
  const _UnoVariantCard({
    required this.variant,
    required this.isDark,
    required this.onTap,
  });

  final _UnoVariant variant;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: .65),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 94,
                  height: 112,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: variant.colors,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(17),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.rotate(
                        angle: -.18,
                        child: Container(
                          width: 53,
                          height: 78,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.black.withValues(alpha: .12),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: .22),
                                blurRadius: 8,
                                offset: const Offset(2, 4),
                              ),
                            ],
                          ),
                          child: Center(
                            child: Icon(
                              variant.icon,
                              color: variant.colors.first,
                              size: 32,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 8,
                        top: 8,
                        child: Text(
                          'UNO',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                            shadows: [
                              Shadow(
                                color: Colors.black.withValues(alpha: .3),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: variant.colors.first.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          variant.tag,
                          style: TextStyle(
                            color: variant.colors.first,
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                            letterSpacing: .8,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        variant.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        variant.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            Icons.people_alt_rounded,
                            size: 14,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            variant.players,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 18,
                            color: colors.primary,
                          ),
                        ],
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
}
