import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:novyn/services/haptic_service.dart';

import 'backup_restore_screen.dart';
import '../../../services/settings_service.dart';
import '../../../services/socket_service.dart';
import '../../../theme/novyn_theme.dart';
import '../../../utils/quick_reaction_preferences.dart';
import '../../../widgets/custom_emoji.dart';
import '../../../widgets/novyn_alert.dart';
import '../../../widgets/settings_feature_tile.dart';

class ChatSettingsScreen extends StatefulWidget {
  const ChatSettingsScreen({super.key});

  @override
  State<ChatSettingsScreen> createState() => _ChatSettingsScreenState();
}

class _ChatSettingsScreenState extends State<ChatSettingsScreen> {
  List<String> _quickReactionEmojis =
      List<String>.from(defaultQuickReactionEmojis);
  int _retentionDays = 7;

  @override
  void initState() {
    super.initState();
    _loadQuickReactionEmojis();
    _loadRetentionDays();
  }

  Future<void> _loadRetentionDays() async {
    try {
      final result = await context.read<SocketService>().fetchAccountSettings();
      final settings = result['settings'];
      final raw = settings is Map ? settings['retentionDays'] : null;
      final days = raw is num ? raw.toInt() : 7;
      if (mounted && [7, 15, 30].contains(days)) setState(() => _retentionDays = days);
    } catch (_) {
      // The seven-day default remains visible while offline.
    }
  }

  Future<void> _loadQuickReactionEmojis() async {
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getStringList(quickReactionEmojisPreferenceKey);
    if (!mounted) return;
    setState(
      () => _quickReactionEmojis = normalizeQuickReactionEmojis(saved),
    );
  }

  Future<void> _showMessageRetentionInfo() async {
    final socket = context.read<SocketService>();
    try {
      final result = await socket.fetchAccountSettings();
      final settings = result['settings'];
      final raw = settings is Map ? settings['retentionDays'] : null;
      final days = raw is num ? raw.toInt() : 7;
      if (mounted && [7, 15, 30].contains(days)) {
        setState(() => _retentionDays = days);
      }
    } catch (_) {
      // Keep the seven-day default visible when the server is unavailable.
    }
    if (!mounted) return;
    var selectedDays = _retentionDays;
    final selected = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: NovynTheme.cardBg(context),
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: StatefulBuilder(
          builder: (sheetContext, refresh) => Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Message retention', style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text('Messages are automatically removed after the selected period.', style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant)),
                const SizedBox(height: 12),
                for (final days in const [7, 15, 30])
                  RadioListTile<int>(
                    value: days,
                    groupValue: selectedDays,
                    contentPadding: EdgeInsets.zero,
                    title: Text('$days days', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: days == 7 ? const Text('Default') : null,
                    onChanged: (value) => refresh(() => selectedDays = value ?? 7),
                  ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(sheetContext, selectedDays),
                    child: const Text('Save retention'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    final result = await socket.updateAccountSettings({'retentionDays': selected});
    if (!mounted) return;
    if (result['ok'] == true) {
      setState(() => _retentionDays = selected);
    } else {
      NovynAlert.show(
        context,
        result['message']?.toString() ?? 'Could not update message retention.',
        isError: true,
      );
    }
  }

  Future<void> _showQuickReactionSettings() async {
    final selected = Set<String>.from(_quickReactionEmojis);
    final next = await showModalBottomSheet<List<String>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        final isDark = Theme.of(sheetContext).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (context, refresh) => SafeArea(
            child: Container(
              height: MediaQuery.of(context).size.height * .75,
              margin: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              decoration: BoxDecoration(
                color: NovynTheme.cardBg(context),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: .7),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.08),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: scheme.outlineVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Quick reaction emojis',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Choose up to $maxQuickReactionEmojiCount emojis for one-tap reactions in the chat composer.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: GridView.builder(
                      itemCount: novynCustomEmojiNames.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 6,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                      ),
                      itemBuilder: (_, index) {
                        final emoji = novynCustomEmojiNames[index];
                        final active = selected.contains(emoji);
                        return Material(
                          color: active
                              ? scheme.primary.withValues(alpha: .18)
                              : scheme.surfaceContainerHighest
                                  .withValues(alpha: .5),
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              HapticService.vibrate(NovynHapticType.selection);
                              if (active) {
                                refresh(() => selected.remove(emoji));
                              } else if (selected.length <
                                  maxQuickReactionEmojiCount) {
                                refresh(() => selected.add(emoji));
                              } else {
                                NovynAlert.show(
                                  context,
                                  'You can select up to $maxQuickReactionEmojiCount quick emojis.',
                                  isError: true,
                                  title: 'Emoji limit reached',
                                  icon: Icons.emoji_emotions_rounded,
                                );
                              }
                            },
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Text(
                                  novynCustomEmojis[emoji] ?? '',
                                  style: TextStyle(fontSize: 26),
                                ),
                                if (active)
                                  Positioned(
                                    right: 4,
                                    top: 4,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Icons.check_circle_rounded,
                                        size: 14,
                                        color: scheme.primary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: selected.isEmpty
                          ? null
                          : () {
                              HapticService.vibrate(NovynHapticType.medium);
                              Navigator.pop(sheetContext, selected.toList());
                            },
                      child: Text(
                        'Save ${selected.length}/$maxQuickReactionEmojiCount emojis',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (next == null) return;

    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setStringList(quickReactionEmojisPreferenceKey, next);
      if (!mounted) return;
      setState(
        () => _quickReactionEmojis = normalizeQuickReactionEmojis(next),
      );
    } catch (error) {
      if (mounted) {
        NovynAlert.show(
          context,
          'Could not save quick reaction emojis: $error',
          isError: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? const Color(0xFFF0EFFF) : const Color(0xFF211D2B);
    const blue = Color(0xFFD6E2FF);
    const lavender = Color(0xFFDCD5FF);
    const periwinkle = Color(0xFFC9D4FF);

    Widget toggle(bool value, ValueChanged<bool> onChanged) =>
        Transform.scale(
          scale: .82,
          alignment: Alignment.topRight,
          child: _purpleSwitch(
            value: value,
            onChanged: onChanged,
            context: context,
          ),
        );

    Widget valuePill(String value) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xFF5143CF),
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        );

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 36),
          physics: const BouncingScrollPhysics(),
          children: [
            _ScreenHeader(
              title: 'Chat Settings',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 10),

            _sectionHeader('CHAT BEHAVIOR'),
            Row(
              children: [
                Expanded(
                  child: SettingsFeatureTile(
                    title: 'Enter to send',
                    icon: Icons.send_rounded,
                    tint: blue,
                    trailing: toggle(settings.chatEnterToSend, settings.setChatEnterToSend),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SettingsFeatureTile(
                    title: 'Message preview',
                    icon: Icons.visibility_outlined,
                    tint: const Color(0xFFC5F0E5),
                    trailing: toggle(settings.messagePreview, settings.setMessagePreview),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            _sectionHeader('HISTORY & QUICK REACTIONS'),
            Row(
              children: [
                Expanded(
                  child: SettingsFeatureTile(
                    title: 'Message retention',
                    icon: Icons.history_rounded,
                    tint: const Color(0xFFDCD5FF),
                    trailing: valuePill('$_retentionDays days'),
                    onTap: _showMessageRetentionInfo,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SettingsFeatureTile(
                    title: 'Quick reaction emojis',
                    icon: Icons.sentiment_satisfied_alt_rounded,
                    tint: const Color(0xFFC9D4FF),
                    trailing: valuePill('${_quickReactionEmojis.length}/$maxQuickReactionEmojiCount'),
                    onTap: _showQuickReactionSettings,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            _sectionHeader('CHAT DISPLAY & TYPOGRAPHY'),
            _surfacePanel(
              context,
              _SettingsRow(
                leading: _iconBox(
                  Icons.link_rounded,
                  const Color(0xFF5143CF),
                  isDark ? const Color(0xFF302B50) : const Color(0xFFD6E2FF),
                ),
                title: 'Link previews',
                trailing: toggle(settings.chatLinkPreviews, settings.setChatLinkPreviews),
              ),
            ),
            const SizedBox(height: 12),
            _surfacePanel(
              context,
              _ChatTypographySliderRow(
                icon: Icons.text_fields_rounded,
                iconColor: const Color(0xFF5143CF),
                iconBgColor: isDark ? const Color(0xFF302B50) : const Color(0xFFDCD5FF),
                title: 'Message text size',
                value: settings.messageTextSize,
                min: 0.85,
                max: 1.25,
                divisions: 8,
                onChanged: settings.setMessageTextSize,
              ),
            ),
            const SizedBox(height: 12),
            _surfacePanel(
              context,
              _ChatTypographySliderRow(
                icon: Icons.format_size_rounded,
                iconColor: const Color(0xFF5143CF),
                iconBgColor: isDark ? const Color(0xFF302B50) : const Color(0xFFC9D4FF),
                title: 'Chat labels size',
                value: settings.chatLabelSize,
                min: 0.8,
                max: 1.4,
                divisions: 6,
                onChanged: settings.setChatLabelSize,
              ),
            ),
            const SizedBox(height: 24),

            _sectionHeader('CHAT BACKUP & ENCRYPTION'),
            SettingsFeatureTile(
              title: 'Chat backup & encryption',
              icon: Icons.cloud_upload_outlined,
              tint: lavender,
              height: 132,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BackupRestoreScreen()),
              ),
            ),

            const SizedBox(height: 32),
            Center(
              child: Text(
                'NOVYN · YOUR SPACE, YOUR PEOPLE',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                  color: isDark ? const Color(0xFFAAA8C6) : const Color(0xFF918BAF),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _surfacePanel(BuildContext context, Widget child) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF201E2C) : Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: dark ? const Color(0xFF3A3554) : const Color(0xFFE6E1F2),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  static Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 9),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: Color(0xFF6246EA),
        ),
      ),
    );
  }

  static Widget _iconBox(IconData icon, Color color, Color bg) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Icon(icon, color: color, size: 21),
    );
  }

  static Widget _purpleSwitch({
    required bool value,
    required ValueChanged<bool> onChanged,
    required BuildContext context,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Switch.adaptive(
      value: value,
      activeColor: Colors.white,
      activeTrackColor: Theme.of(context).colorScheme.primary,
      inactiveThumbColor: Colors.white,
      inactiveTrackColor: dark ? const Color(0xFF3B394E) : const Color(0xFFE2E0EC),
      trackOutlineColor: MaterialStateProperty.all(Colors.transparent),
      onChanged: (next) {
        HapticService.vibrate(NovynHapticType.selection);
        onChanged(next);
      },
    );
  }

  static Widget _groupedCard(BuildContext context, {required List<Widget> children}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E1C2E) : Colors.white;
    final border = isDark ? const Color(0xFF2C2844) : const Color(0xFFEDE9F6);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.03),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i != children.length - 1)
              Divider(
                height: 1,
                thickness: 1,
                indent: 68,
                endIndent: 16,
                color: isDark ? const Color(0xFF28253E) : const Color(0xFFF3F0F8),
              ),
          ],
        ],
      ),
    );
  }

}

class _ScreenHeader extends StatelessWidget {
  final String title;
  final VoidCallback onBack;

  const _ScreenHeader({required this.title, required this.onBack});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D2B);

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: Row(
        children: [
          Material(
            color: dark ? const Color(0xFF211F35) : Colors.white,
            shape: const CircleBorder(),
            child: InkWell(
              onTap: () {
                HapticService.vibrate(NovynHapticType.light);
                onBack();
              },
              customBorder: const CircleBorder(),
              child: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: dark ? const Color(0xFF49435F) : const Color(0xFFE5E0F0),
                  ),
                ),
                child: Icon(Icons.chevron_left_rounded, color: ink, size: 27),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 23,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}


class _SettingsRow extends StatelessWidget {
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SettingsRow({
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xFF1A1730);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap != null
            ? () {
                HapticService.vibrate(NovynHapticType.selection);
                onTap!();
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: ink,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.3,
                          color: dark ? Colors.white60 : const Color(0xFF77738A),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatTypographySliderRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBgColor;
  final String title;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  const _ChatTypographySliderRow({
    required this.icon,
    required this.iconColor,
    required this.iconBgColor,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? Colors.white : const Color(0xFF1A1730);
    final percent = '${(value * 100).round()}%';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: iconBgColor,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: iconColor, size: 21),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF28234B) : const Color(0xFFECE9FB),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  percent,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const SizedBox(width: 56),
              Text(
                'A',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isDark ? const Color(0xFF8F8BA0) : const Color(0xFF7A768E),
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 5,
                    activeTrackColor: Theme.of(context).colorScheme.primary,
                    inactiveTrackColor: isDark ? const Color(0xFF2C2844) : const Color(0xFFECE9FB),
                    thumbColor: Theme.of(context).colorScheme.primary,
                    overlayColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                  ),
                  child: Slider(
                    value: value,
                    min: min,
                    max: max,
                    divisions: divisions,
                    onChanged: (v) {
                      HapticService.vibrate(NovynHapticType.selection);
                      onChanged(v);
                    },
                  ),
                ),
              ),
              Text(
                'A',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
