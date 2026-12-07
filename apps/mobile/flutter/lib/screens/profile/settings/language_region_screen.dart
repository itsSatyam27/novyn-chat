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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final page = NovynTheme.pageBg(context);
    final surface = NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    final border = NovynTheme.settingsCardOutline(context, lightColor: const Color(0xFFE6E0F3));
    final ink = Theme.of(context).colorScheme.onSurface;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    const lavender = Color(0xFFE4DFFF);
    const mint = Color(0xFFD4F1E7);
    const yellow = Color(0xFFFFEAA8);
    const pink = Color(0xFFF8DDE9);

    Widget rowItem({
      required String title,
      required String value,
      required IconData icon,
      required Color tint,
      required VoidCallback onTap,
    }) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            HapticService.vibrate(NovynHapticType.selection);
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: dark ? tint.withValues(alpha: .2) : tint,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: ink, size: 20),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(title, style: TextStyle(
                    color: ink, fontSize: 14.5, fontWeight: FontWeight.w600)),
                ),
                Container(
                  constraints: const BoxConstraints(maxWidth: 154),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF302D40) : const Color(0xFFF5F1FC),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: dark ? const Color(0xFFE3DCFF) :
                            const Color(0xFF5946C8), fontSize: 13,
                            fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: 5),
                      Icon(Icons.keyboard_arrow_down_rounded,
                        color: dark ? const Color(0xFFE3DCFF) : const Color(0xFF5946C8),
                        size: 18),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget group(List<Widget> rows) => Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(25),
        border: Border.all(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (var i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i != rows.length - 1)
            Divider(height: 1, color: border.withValues(alpha: .5),
              indent: 68, endIndent: 16),
        ],
      ]),
    );

    final zoneLabel = _getTimeZoneString().split(' (').first;

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 30),
          physics: const BouncingScrollPhysics(),
          children: [
            _ScreenHeader(
              title: 'Language & region',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 18, 18, 17),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF30294F) : const Color(0xFFE8E3FF),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(timePreview, style: TextStyle(
                          color: dark ? Colors.white : const Color(0xFF211D35),
                          fontSize: 34, fontWeight: FontWeight.w900,
                          letterSpacing: -1.2)),
                        const SizedBox(height: 1),
                        Text('${datePreview} · ${settings.region}',
                          style: TextStyle(color: dark ? Colors.white70 :
                            const Color(0xFF655B91), fontSize: 14,
                            fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF514A73) : Colors.white,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Text(zoneLabel, style: TextStyle(
                      color: dark ? Colors.white : const Color(0xFF211D35),
                      fontSize: 12.5, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _sectionHeader(context, 'LANGUAGE & REGION'),
            group([
              rowItem(title: 'App language', value: languageLabel,
                icon: Icons.translate_rounded, tint: lavender,
                onTap: () => _showLanguageSheet(context, settings)),
              rowItem(title: 'Region', value: settings.region,
                icon: Icons.language_rounded, tint: mint,
                onTap: () => _showRegionSheet(context, settings)),
              rowItem(title: 'Time zone', value: _getTimeZoneString(),
                icon: Icons.access_time_rounded, tint: yellow,
                onTap: () => _showInfo(context, 'Time zone is automatic',
                  'Novyn uses the time zone configured on your device. To change it, open Android Settings → System → Date & time.')),
            ]),
            const SizedBox(height: 24),
            _sectionHeader(context, 'FORMATS'),
            group([
              rowItem(title: 'Date format', value: datePreview,
                icon: Icons.calendar_month_rounded, tint: mint,
                onTap: () => _showInfo(context, 'Date format',
                  'Novyn currently follows your device language and regional settings for dates. Custom date formats are not available yet.')),
              rowItem(title: 'Time format', value: timePreview,
                icon: Icons.access_time_rounded, tint: pink,
                onTap: () => _showTimeFormatSheet(context, settings)),
              rowItem(title: 'Number format', value: numberPreview,
                icon: Icons.tag_rounded, tint: lavender,
                onTap: () => _showInfo(context, 'Number format',
                  'Novyn currently follows your device locale for number formatting. Custom number formats are not available yet.')),
            ]),
          ],
        ),
      ),
    );
  }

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
                    color: const Color(0xFF211829),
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
                    color: const Color(0xFF211829),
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
    final ink = Theme.of(context).colorScheme.onSurface;
    const iconBackground = Colors.white;
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: NovynTheme.settingsCardSurface(context, lightColor: fill),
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
              border: Border.all(color: NovynTheme.settingsCardOutline(context, lightColor: const Color(0xFFE8DED5))),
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
                            color: ink,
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
                          color: ink,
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
          color: const Color(0xFF211829),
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
          color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF343044) : Colors.white,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurface,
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
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Material(
        color: selected
            ? colors.primary
            : NovynTheme.settingsCardSurface(context, lightColor: Colors.white),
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
                color: selected
                    ? colors.primary
                    : NovynTheme.settingsCardOutline(
                        context,
                        lightColor: const Color(0xFFE8DED5),
                      ),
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
                          color: selected ? colors.onPrimary : colors.onSurface,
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
                            color: selected
                                ? colors.onPrimary.withValues(alpha: .82)
                                : colors.onSurfaceVariant,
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
                  color: selected ? colors.onPrimary : colors.onSurfaceVariant,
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
            color: NovynTheme.settingsCardSurface(context, lightColor: Colors.white),
            shape: CircleBorder(
              side: BorderSide(
                color: NovynTheme.settingsCardOutline(
                  context,
                  lightColor: Colors.transparent,
                ),
              ),
            ),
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
