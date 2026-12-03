import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:novyn/services/haptic_service.dart';

import '../../../services/settings_service.dart';
import '../../../theme/novyn_theme.dart';

class LanguageRegionScreen extends StatelessWidget {
  const LanguageRegionScreen({super.key});

  static const _regions = <String>[
    'India',
    'United States',
    'United Kingdom',
    'Canada',
    'Australia',
    'Germany',
    'France',
    'Spain',
    'Italy',
    'Japan',
    'South Korea',
    'Russia',
  ];

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final dark = theme.brightness == Brightness.dark;
    final languages = settings.getLanguagesForRegion(settings.region);
    final languageLabel = languages[settings.language] ?? 'English';
    final now = DateTime.now();
    final datePreview = DateFormat('EEE, MMM d').format(now);
    final currentTime = TimeOfDay.now();
    final timePreview = settings.timeFormat == '24h'
        ? '${currentTime.hour.toString().padLeft(2, '0')}:${currentTime.minute.toString().padLeft(2, '0')}'
        : currentTime.format(context);
    final numberPreview =
        settings.region == 'India' ? '1,23,456.78' : '123,456.78';
    final tileWidth = (MediaQuery.sizeOf(context).width - 52) / 2;
    final lightSurface = Colors.white;
    final darkSurface = const Color(0xFF101014);
    final lavender = _tint(theme, dark ? darkSurface : lightSurface, accent, dark ? .20 : .15);
    final mint = _tint(theme, dark ? darkSurface : lightSurface, accent, dark ? .16 : .13);
    final yellow = _tint(theme, dark ? darkSurface : lightSurface, accent, dark ? .22 : .18);
    final pink = _tint(theme, dark ? darkSurface : lightSurface, accent, dark ? .19 : .15);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 36),
          physics: const BouncingScrollPhysics(),
          children: [
            _ScreenHeader(
              title: 'Language & Region',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 10),
            _sectionHeader(context, 'LANGUAGE & REGION'),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _InfoTile(
                  width: tileWidth,
                  height: 148,
                  fill: lavender,
                  icon: Icons.translate_rounded,
                  title: 'App language',
                  value: languageLabel,
                  onTap: () => _showLanguageSheet(context, settings),
                ),
                _InfoTile(
                  width: tileWidth,
                  height: 148,
                  fill: mint,
                  icon: Icons.language_rounded,
                  title: 'Region',
                  value: settings.region,
                  onTap: () => _showRegionSheet(context, settings),
                ),
                _InfoTile(
                  width: double.infinity,
                  height: 94,
                  fill: yellow,
                  icon: Icons.access_time_rounded,
                  title: 'Time zone',
                  value: _getTimeZoneString(),
                  horizontal: true,
                  onTap: () => _showInfo(
                    context,
                    'Time zone is automatic',
                    'Novyn uses the time zone configured on your device. To change it, open Android Settings → System → Date & time.',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            _sectionHeader(context, 'FORMATS'),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _InfoTile(
                  width: tileWidth,
                  height: 148,
                  fill: mint,
                  icon: Icons.calendar_month_rounded,
                  title: 'Date format',
                  value: datePreview,
                  onTap: () => _showInfo(
                    context,
                    'Date format',
                    'Novyn currently follows your device language and regional settings for dates. Custom date formats are not available yet.',
                  ),
                ),
                _InfoTile(
                  width: tileWidth,
                  height: 148,
                  fill: pink,
                  icon: Icons.access_time_rounded,
                  title: 'Time format',
                  value: timePreview,
                  onTap: () => _showTimeFormatSheet(context, settings),
                ),
                _InfoTile(
                  width: double.infinity,
                  height: 94,
                  fill: lavender,
                  icon: Icons.tag_rounded,
                  title: 'Number format',
                  value: numberPreview,
                  horizontal: true,
                  onTap: () => _showInfo(
                    context,
                    'Number format',
                    'Novyn currently follows your device locale for number formatting. Custom number formats are not available yet.',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static Color _tint(
    ThemeData theme,
    Color base,
    Color accent,
    double amount,
  ) =>
      Color.lerp(base, accent, amount)!;

  static Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  String _getTimeZoneString() {
    final now = DateTime.now();
    final offset = now.timeZoneOffset;
    final hours = offset.inHours;
    final minutes = offset.inMinutes.remainder(60).abs();
    final sign = hours >= 0 ? '+' : '-';
    return 'GMT$sign${hours.abs()}:'
        '${minutes.toString().padLeft(2, '0')} (${now.timeZoneName})';
  }

  void _showLanguageSheet(BuildContext context, SettingsService settings) {
    final languages = settings.getLanguagesForRegion(settings.region);
    HapticService.vibrate(NovynHapticType.selection);
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final width = MediaQuery.sizeOf(sheetContext).width - 52;
        final itemWidth = (width - 12) / 2;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * .72,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: _SheetHandle()),
                const SizedBox(height: 16),
                Text(
                  'Choose app language',
                  style: TextStyle(
                    color: theme.colorScheme.onSurface,
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: languages.entries.map((entry) {
                        final selected = settings.language == entry.key;
                        final parts = _languageParts(entry.value);
                        return _ChoiceTile(
                          width: itemWidth,
                          selected: selected,
                          title: parts.$1,
                          subtitle: parts.$2,
                          onTap: () {
                            HapticService.vibrate(NovynHapticType.selection);
                            settings.setLanguage(entry.key);
                            Navigator.pop(sheetContext);
                          },
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  (String, String) _languageParts(String value) {
    final match = RegExp(r'^(.*?)\s*\((.*?)\)$').firstMatch(value);
    if (match == null) return (value, value);
    return (match.group(1)!.trim(), match.group(2)!.trim());
  }

  void _showRegionSheet(BuildContext context, SettingsService settings) {
    HapticService.vibrate(NovynHapticType.selection);
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        final width = MediaQuery.sizeOf(sheetContext).width - 52;
        final itemWidth = (width - 12) / 2;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * .78,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Center(child: _SheetHandle()),
                const SizedBox(height: 16),
                Text(
                  'Select Region',
                  style: TextStyle(
                    color: Theme.of(sheetContext).colorScheme.onSurface,
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: _regions.map((region) {
                        return _ChoiceTile(
                          width: itemWidth,
                          selected: settings.region == region,
                          title: region,
                          onTap: () {
                            HapticService.vibrate(NovynHapticType.selection);
                            settings.setRegion(region);
                            Navigator.pop(sheetContext);
                          },
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showTimeFormatSheet(
    BuildContext context,
    SettingsService settings,
  ) {
    HapticService.vibrate(NovynHapticType.selection);
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Time format',
              style: TextStyle(
                color: Theme.of(sheetContext).colorScheme.onSurface,
                fontSize: 20,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 14),
            _TimeFormatChoice(
              title: '12-hour',
              subtitle: '6:43 PM',
              selected: settings.timeFormat == '12h',
              onTap: () {
                settings.setTimeFormat('12h');
                Navigator.pop(sheetContext);
              },
            ),
            const SizedBox(height: 10),
            _TimeFormatChoice(
              title: '24-hour',
              subtitle: '18:43',
              selected: settings.timeFormat == '24h',
              onTap: () {
                settings.setTimeFormat('24h');
                Navigator.pop(sheetContext);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showInfo(BuildContext context, String title, String message) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Theme.of(dialogContext).colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({
    required this.width,
    required this.height,
    required this.fill,
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
    this.horizontal = false,
  });

  final double width;
  final double height;
  final Color fill;
  final IconData icon;
  final String title;
  final String value;
  final VoidCallback onTap;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final iconBackground = theme.colorScheme.surface.withValues(alpha: .95);
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(25),
        child: InkWell(
          onTap: () {
            HapticService.vibrate(NovynHapticType.selection);
            onTap();
          },
          borderRadius: BorderRadius.circular(25),
          child: Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(25),
              border: Border.all(color: accent.withValues(alpha: .10)),
            ),
            child: horizontal
                ? Row(
                    children: [
                      _TileIcon(icon: icon, background: iconBackground),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: NovynTheme.textPrimary(context),
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      _ValuePill(value: value),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _TileIcon(icon: icon, background: iconBackground),
                      const Spacer(),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: NovynTheme.textPrimary(context),
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 7),
                      _ValuePill(value: value),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _TileIcon extends StatelessWidget {
  const _TileIcon({required this.icon, required this.background});
  final IconData icon;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: background, shape: BoxShape.circle),
        child: Icon(
          icon,
          size: 20,
          color: Theme.of(context).colorScheme.primary,
        ),
      );
}

class _ValuePill extends StatelessWidget {
  const _ValuePill({required this.value});
  final String value;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: NovynTheme.textPrimary(context),
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.width,
    required this.selected,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final double width;
  final bool selected;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return SizedBox(
      width: width,
      child: Material(
        color: selected
            ? Color.lerp(theme.colorScheme.surface, accent, .20)
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(19),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(19),
          child: Container(
            constraints: const BoxConstraints(minHeight: 62),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(19),
              border: Border.all(
                color: selected ? accent : theme.colorScheme.outlineVariant,
                width: selected ? 1.8 : 1.2,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.colorScheme.onSurface,
                          fontSize: 14,
                          height: 1.12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: selected ? accent : theme.colorScheme.onSurfaceVariant,
                  size: 21,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TimeFormatChoice extends StatelessWidget {
  const _TimeFormatChoice({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _ChoiceTile(
        width: double.infinity,
        selected: selected,
        title: title,
        subtitle: subtitle,
        onTap: () {
          HapticService.vibrate(NovynHapticType.selection);
          onTap();
        },
      );
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) => Container(
        width: 44,
        height: 5,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.outlineVariant,
          borderRadius: BorderRadius.circular(5),
        ),
      );
}

class _ScreenHeader extends StatelessWidget {
  const _ScreenHeader({required this.title, required this.onBack});
  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: Row(
        children: [
          Material(
            color: theme.colorScheme.surface,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () {
                HapticService.vibrate(NovynHapticType.light);
                onBack();
              },
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: theme.colorScheme.onSurface,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
