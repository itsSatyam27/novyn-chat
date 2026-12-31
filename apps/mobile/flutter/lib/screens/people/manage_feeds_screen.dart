import 'package:flutter/material.dart';

import '../../services/discover_feed_preferences.dart';
import '../../services/haptic_service.dart';
import '../../theme/novyn_theme.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class ManageFeedsScreen extends StatefulWidget {
  const ManageFeedsScreen({super.key, required this.accountKey});

  final String accountKey;

  @override
  State<ManageFeedsScreen> createState() => _ManageFeedsScreenState();
}

class _ManageFeedsScreenState extends State<ManageFeedsScreen> {
  late Map<String, bool> _enabled = {
    ...DiscoverFeedPreferences.defaults,
  };
  final Set<String> _saving = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final values =
          await DiscoverFeedPreferences.loadForAccount(widget.accountKey);
      if (mounted) setState(() => _enabled = values);
    } catch (error) {
      debugPrint('[DiscoverFeeds] Could not load feed preferences: $error');
    }
  }

  Future<void> _setEnabled(String id, bool value) async {
    if (_saving.contains(id)) return;
    final previous = _enabled[id] ?? true;
    setState(() {
      _enabled[id] = value;
      _saving.add(id);
    });
    try {
      await DiscoverFeedPreferences.saveForAccount(
        widget.accountKey,
        id,
        value,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _enabled[id] = previous);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save this feed setting.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
          children: [
            Row(
              children: [
                Material(
                  color: NovynTheme.cardBg(context),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      HapticService.vibrate(NovynHapticType.light);
                      Navigator.maybePop(context);
                    },
                    child: SizedBox(
                      width: 42,
                      height: 42,
                      child: NovynIcon(
                        Icons.arrow_back_rounded,
                        color: scheme.onSurface,
                        size: 21,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Manage feeds',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.5,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              'Choose what appears on your Discover screen.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 19),
            _sectionLabel(context, 'FEED SECTIONS'),
            _panel(
              context,
              [
                _FeedToggleRow(
                  icon: Icons.article_outlined,
                  title: 'For You',
                  subtitle: 'Posts and updates from the community',
                  value: _enabled['forYou'] ?? true,
                  saving: _saving.contains('forYou'),
                  onChanged: (value) => _setEnabled('forYou', value),
                ),
                _FeedToggleRow(
                  icon: Icons.groups_outlined,
                  title: 'Communities',
                  subtitle: 'Public and private community spaces',
                  value: _enabled['communities'] ?? true,
                  saving: _saving.contains('communities'),
                  onChanged: (value) => _setEnabled('communities', value),
                ),
              ],
            ),
            const SizedBox(height: 19),
            _sectionLabel(context, 'GLOBAL ROOMS'),
            _panel(
              context,
              [
                _FeedToggleRow(
                  icon: Icons.public_rounded,
                  title: 'Global Lounge',
                  subtitle: 'The shared Novyn community room',
                  value: _enabled['global'] ?? true,
                  saving: _saving.contains('global'),
                  onChanged: (value) => _setEnabled('global', value),
                ),
                _FeedToggleRow(
                  icon: Icons.sports_esports_outlined,
                  title: 'Gaming Live',
                  subtitle: 'Games, squads and recommendations',
                  value: _enabled['gaming'] ?? true,
                  saving: _saving.contains('gaming'),
                  onChanged: (value) => _setEnabled('gaming', value),
                ),
                _FeedToggleRow(
                  icon: Icons.code_rounded,
                  title: 'Tech Talk',
                  subtitle: 'Technology and programming',
                  value: _enabled['tech'] ?? true,
                  saving: _saving.contains('tech'),
                  onChanged: (value) => _setEnabled('tech', value),
                ),
                _FeedToggleRow(
                  icon: Icons.forum_outlined,
                  title: 'Casual Talks',
                  subtitle: 'Open conversations about anything',
                  value: _enabled['casual'] ?? true,
                  saving: _saving.contains('casual'),
                  onChanged: (value) => _setEnabled('casual', value),
                ),
              ],
            ),
            const SizedBox(height: 13),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: dark ? .12 : .07),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NovynIcon(
                    Icons.info_outline_rounded,
                    color: scheme.primary,
                    size: 18,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'Hiding a feed only changes your Discover view. It does not remove communities or messages.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.35,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _sectionLabel(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
            ),
      ),
    );
  }

  static Widget _panel(BuildContext context, List<Widget> rows) {
    return Container(
      decoration: BoxDecoration(
        color: NovynTheme.settingsCardSurface(
          context,
          lightColor: const Color(0xFFF7F3FE),
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: NovynTheme.settingsCardOutline(
            context,
            lightColor: const Color(0xFFE8E2F2),
          ),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    );
  }
}

class _FeedToggleRow extends StatelessWidget {
  const _FeedToggleRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.saving,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final bool saving;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: NovynIcon(icon, color: scheme.primary, size: 20),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          if (saving)
            SizedBox(
              width: 19,
              height: 19,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary,
              ),
            )
          else
            Switch.adaptive(
              value: value,
              activeColor: Colors.white,
              activeTrackColor: scheme.primary,
              inactiveThumbColor: Colors.white,
              inactiveTrackColor: theme.brightness == Brightness.dark
                  ? const Color(0xFF3B394E)
                  : const Color(0xFFD8D2E7),
              trackOutlineColor: MaterialStateProperty.all(Colors.transparent),
              onChanged: (next) {
                HapticService.vibrate(NovynHapticType.selection);
                onChanged(next);
              },
            ),
        ],
      ),
    );
  }
}
