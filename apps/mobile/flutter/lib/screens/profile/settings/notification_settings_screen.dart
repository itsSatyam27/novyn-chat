import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:novyn/services/haptic_service.dart';
import 'package:novyn/widgets/novyn_alert.dart';

import '../../../services/settings_service.dart';
import '../../../services/socket_service.dart';
import '../../../theme/novyn_theme.dart';
import '../../../widgets/novyn_page_route.dart';
import 'muted_chats_screen.dart';
import 'sound_vibration_screen.dart';

class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen> {
  final Set<String> _savingKeys = <String>{};
  late Future<int> _mutedCountFuture;

  @override
  void initState() {
    super.initState();
    _mutedCountFuture = MutedChatsScreen.countMutedChats(
      context.read<SocketService>(),
    );
  }

  Future<void> _saveServerToggle(
    String key,
    bool value,
    Future<void> Function(bool) saveLocal,
  ) async {
    if (_savingKeys.contains(key)) return;
    setState(() => _savingKeys.add(key));
    try {
      final payload = <String, dynamic>{key: value};
      if (key == 'groupMessagesEnabled') {
        // Retain compatibility with older Novyn clients and the previous
        // Group notifications preference.
        payload['groupNotificationsEnabled'] = value;
      }
      final result = await context
          .read<SocketService>()
          .updateAccountSettings(payload);
      if (result['ok'] != true) {
        throw StateError(
          result['message']?.toString() ?? 'Setting update was not confirmed.',
        );
      }
      await saveLocal(value);
      if (key == 'groupMessagesEnabled') {
        await context.read<SettingsService>().setGroupNotifications(value);
      }
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(content: Text('Could not save notification setting: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingKeys.remove(key));
    }
  }

  Future<void> _saveMasterToggle(bool value) async {
    await _saveServerToggle(
      'notificationsEnabled',
      value,
      context.read<SettingsService>().setNotifications,
    );
  }

  Future<void> _savePreviewToggle(bool value) async {
    final settings = context.read<SettingsService>();
    if (value && settings.appLockEnabled) {
      NovynAlert.show(
        context,
        'Turn off App Lock before enabling message previews.',
        title: 'App Lock is on',
        icon: Icons.lock_outline_rounded,
        tone: NovynAlertTone.neutral,
      );
      return;
    }
    await _saveServerToggle(
      'messagePreviewEnabled',
      value,
      settings.setMessagePreview,
    );
  }

  Future<void> _pickQuietHours(bool isStart) async {
    final settings = context.read<SettingsService>();
    final current = isStart ? settings.quietHoursStart : settings.quietHoursEnd;
    final pieces = current.split(':');
    final initial = TimeOfDay(
      hour: int.tryParse(pieces.first) ?? (isStart ? 22 : 7),
      minute: pieces.length > 1 ? int.tryParse(pieces[1]) ?? 0 : 0,
    );
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: isStart ? 'QUIET HOURS START' : 'QUIET HOURS END',
    );
    if (picked == null || !mounted) return;
    final start = isStart ? _formatTime(picked) : settings.quietHoursStart;
    final end = isStart ? settings.quietHoursEnd : _formatTime(picked);
    setState(() => _savingKeys.add('quietHoursSchedule'));
    try {
      final result = await context.read<SocketService>().updateAccountSettings({
        'quietHoursStart': start,
        'quietHoursEnd': end,
        'quietHoursOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
      });
      if (result['ok'] != true) {
        throw StateError(result['message']?.toString() ?? 'Quiet hours were not saved.');
      }
      await settings.setQuietHoursSchedule(
        start: start,
        end: end,
        offsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
      );
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(content: Text('Could not save quiet hours: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingKeys.remove('quietHoursSchedule'));
    }
  }

  String _formatTime(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  Future<void> _saveQuietHoursToggle(bool value) async {
    final settings = context.read<SettingsService>();
    setState(() => _savingKeys.add('quietHoursEnabled'));
    try {
      final result = await context.read<SocketService>().updateAccountSettings({
        'quietHoursEnabled': value,
        'quietHoursStart': settings.quietHoursStart,
        'quietHoursEnd': settings.quietHoursEnd,
        'quietHoursOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
      });
      if (result['ok'] != true) {
        throw StateError(result['message']?.toString() ?? 'Quiet hours were not saved.');
      }
      await settings.setNotificationPreference('quietHoursEnabled', value);
      await settings.setQuietHoursSchedule(
        offsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
      );
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(content: Text('Could not save quiet hours: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingKeys.remove('quietHoursEnabled'));
    }
  }

  Future<void> _open(BuildContext context, Widget screen) async {
    HapticService.vibrate(NovynHapticType.light);
    await Navigator.of(context).push(
      NovynPageRoute<void>(child: screen, settingsPage: true),
    );
    if (mounted) {
      setState(() {
        _mutedCountFuture = MutedChatsScreen.countMutedChats(
          context.read<SocketService>(),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final theme = Theme.of(context);
    final enabled = settings.notificationsOn;
    final previews = settings.messagePreview;
    final appLockEnabled = settings.appLockEnabled;
    final accent = theme.colorScheme.primary;
    final dark = theme.brightness == Brightness.dark;
    final contentWidth = MediaQuery.of(context).size.width - 40;
    final halfWidth = (contentWidth - 12) / 2;
    final fullWidth = contentWidth;

    Widget category({
      required String key,
      required IconData icon,
      required String title,
      bool wide = false,
    }) {
      final value = settings.notificationPreference(key);
      final lightFill = switch (key) {
        'directMessagesEnabled' => const Color(0xFFDEDBFF),
        'groupMessagesEnabled' => const Color(0xFFC6EFDE),
        'mentionsRepliesEnabled' => const Color(0xFFFFE79C),
        'friendRequestsEnabled' => const Color(0xFFC6EFDE),
        'friendRequestAcceptedEnabled' => const Color(0xFFDEDBFF),
        'groupInvitationsEnabled' => const Color(0xFFF7D3DE),
        'voiceCallsEnabled' => const Color(0xFFC6EFDE),
        'videoCallsEnabled' => const Color(0xFFDEDBFF),
        'missedCallsEnabled' => const Color(0xFFFFE79C),
        'gameInvitationsEnabled' => const Color(0xFFF7D3DE),
        'gameResultsEnabled' => const Color(0xFFFFE79C),
        'notificationSoundEnabled' => const Color(0xFFCEDFFF),
        'notificationVibrationEnabled' => const Color(0xFFFFE79C),
        _ => Colors.white,
      };
      final fill = dark ? NovynTheme.settingsDarkCard : lightFill;
      return SizedBox(
        width: wide ? fullWidth : halfWidth,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          opacity: enabled ? 1 : .42,
          child: IgnorePointer(
            ignoring: !enabled || _savingKeys.contains(key),
            child: _NotificationCategoryTile(
              icon: icon,
              title: title,
              value: value,
              fill: fill,
              saving: _savingKeys.contains(key),
              onChanged: (next) => _saveServerToggle(
                key,
                next,
                (v) => settings.setNotificationPreference(key, v),
              ),
            ),
          ),
        ),
      );
    }

    Widget groupedSurface(
      Widget child, {
      Color fill = Colors.white,
      EdgeInsets padding = EdgeInsets.zero,
    }) {
      return Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: dark ? NovynTheme.settingsDarkCard : fill,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: NovynTheme.settingsCardOutline(context, lightColor: const Color(0xFFE8DED5))),
          boxShadow: dark ? null : [
            BoxShadow(
              color: const Color(0xFF211829).withValues(alpha: .035),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      );
    }

    Widget categoryWrap(List<Widget> children) => Wrap(
          spacing: 12,
          runSpacing: 12,
          children: children,
        );

    const subtleAccent = Colors.white;
    const lavender = Color(0xFFDEDBFF);
    const pink = Color(0xFFF7D3DE);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 36),
          physics: const BouncingScrollPhysics(),
          children: [
            _ScreenHeader(
              title: 'Notifications',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 10),

            _sectionHeader('NOTIFICATION CONTROLS'),
            _MasterNotificationCard(
              value: enabled,
              saving: _savingKeys.contains('notificationsEnabled'),
              onChanged: _saveMasterToggle,
            ),
            const SizedBox(height: 10),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: enabled ? 1 : .42,
              child: IgnorePointer(
                ignoring: !enabled || _savingKeys.contains('messagePreviewEnabled'),
                child: groupedSurface(
                  _NotificationToggleRow(
                    icon: Icons.remove_red_eye_outlined,
                    iconColor: accent,
                    iconBgColor: subtleAccent,
                    title: 'Message previews',
                    subtitle: appLockEnabled
                        ? 'Hidden while App Lock is on'
                        : 'Show message content in alerts',
                    value: previews,
                    onChanged: _savePreviewToggle,
                  ),
                  fill: lavender,
                ),
              ),
            ),
            const SizedBox(height: 22),

            _sectionHeader('MESSAGES'),
            categoryWrap([
              category(key: 'directMessagesEnabled', icon: Icons.chat_bubble_outline_rounded, title: 'Direct messages'),
              category(key: 'groupMessagesEnabled', icon: Icons.groups_rounded, title: 'Group messages'),
              category(key: 'mentionsRepliesEnabled', icon: Icons.alternate_email_rounded, title: 'Mentions & replies', wide: true),
            ]),
            const SizedBox(height: 22),

            _sectionHeader('SOCIAL ALERTS'),
            categoryWrap([
              category(key: 'friendRequestsEnabled', icon: Icons.person_add_alt_1_rounded, title: 'Friend requests'),
              category(key: 'friendRequestAcceptedEnabled', icon: Icons.person_add_alt_rounded, title: 'Request accepted'),
              category(key: 'groupInvitationsEnabled', icon: Icons.group_add_outlined, title: 'Group invitations', wide: true),
            ]),
            const SizedBox(height: 22),

            _sectionHeader('CALLS'),
            categoryWrap([
              category(key: 'voiceCallsEnabled', icon: Icons.call_outlined, title: 'Voice calls'),
              category(key: 'videoCallsEnabled', icon: Icons.videocam_outlined, title: 'Video calls'),
              category(key: 'missedCallsEnabled', icon: Icons.call_missed_outgoing_rounded, title: 'Missed calls', wide: true),
            ]),
            const SizedBox(height: 22),

            _sectionHeader('NOVYN GAMES'),
            categoryWrap([
              category(key: 'gameInvitationsEnabled', icon: Icons.sports_esports_outlined, title: 'Game invitations'),
              category(key: 'gameResultsEnabled', icon: Icons.emoji_events_outlined, title: 'Game results'),
            ]),
            const SizedBox(height: 22),

            _sectionHeader('SCHEDULE'),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: enabled ? 1 : .42,
              child: IgnorePointer(
                ignoring: !enabled || _savingKeys.contains('quietHoursEnabled') || _savingKeys.contains('quietHoursSchedule'),
                child: groupedSurface(
                  Column(
                    children: [
                      _NotificationToggleRow(
                        icon: Icons.bedtime_outlined,
                        iconColor: accent,
                        iconBgColor: subtleAccent,
                        title: 'Quiet hours',
                        subtitle: 'Silence message, social and game alerts',
                        value: settings.notificationPreference('quietHoursEnabled'),
                        onChanged: _saveQuietHoursToggle,
                      ),
                      if (settings.notificationPreference('quietHoursEnabled')) ...[
                        Divider(
                          height: 1,
                          indent: 72,
                          endIndent: 16,
                          color: const Color(0xFFE8DED5),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                          child: Row(
                            children: [
                              Expanded(
                                child: _QuietHoursTimeCard(
                                  title: 'START',
                                  value: settings.quietHoursStart,
                                  onTap: () => _pickQuietHours(true),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _QuietHoursTimeCard(
                                  title: 'END',
                                  value: settings.quietHoursEnd,
                                  onTap: () => _pickQuietHours(false),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Uses this device’s current time zone. Incoming calls remain available.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  fill: lavender,
                ),
              ),
            ),
            const SizedBox(height: 22),

            _sectionHeader('CHAT NOTIFICATIONS'),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: enabled ? 1 : .42,
              child: IgnorePointer(
                ignoring: !enabled,
                child: groupedSurface(
                  FutureBuilder<int>(
                    future: _mutedCountFuture,
                    builder: (context, snapshot) => _NavigationRow(
                      icon: Icons.notifications_off_outlined,
                      iconColor: accent,
                      iconBgColor: subtleAccent,
                      title: 'Muted chats',
                      subtitle: snapshot.hasData
                          ? '${snapshot.data} muted conversations'
                          : 'Manage muted conversations',
                      onTap: () => _open(context, const MutedChatsScreen()),
                    ),
                  ),
                  fill: pink,
                ),
              ),
            ),
            const SizedBox(height: 22),

            _sectionHeader('SOUND & VIBRATION'),
            categoryWrap([
              category(key: 'notificationSoundEnabled', icon: Icons.volume_up_outlined, title: 'Notification sound'),
              category(key: 'notificationVibrationEnabled', icon: Icons.vibration_rounded, title: 'Vibration'),
            ]),
            const SizedBox(height: 10),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: enabled ? 1 : .42,
              child: IgnorePointer(
                ignoring: !enabled,
                child: groupedSurface(
                  _NavigationRow(
                    icon: Icons.tune_rounded,
                    iconColor: accent,
                    iconBgColor: subtleAccent,
                    title: 'Customize tones & haptics',
                    subtitle: 'Choose notification sounds and vibration patterns',
                    onTap: () => _open(context, const SoundVibrationScreen()),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 9),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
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
    final ink = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: Row(
        children: [
          InkWell(
            onTap: () {
              HapticService.vibrate(NovynHapticType.light);
              onBack();
            },
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: NovynTheme.cardBg(context),
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Icon(Icons.arrow_back_ios_new_rounded, color: ink, size: 18),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MasterNotificationCard extends StatelessWidget {
  const _MasterNotificationCard({
    required this.value,
    required this.saving,
    required this.onChanged,
  });

  final bool value;
  final bool saving;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final cardBackground = NovynTheme.settingsCardSurface(
      context,
      lightColor: value ? const Color(0xFF211829) : Colors.white,
    );
    // The enabled light-mode master card uses a dark plum surface; keep
    // both title and supporting copy high-contrast against that surface.
    final foreground = value && !dark
        ? Colors.white
        : theme.colorScheme.onSurface;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
      decoration: BoxDecoration(
        color: cardBackground,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: NovynTheme.settingsCardOutline(context, lightColor: const Color(0xFF211829)),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFFF7D3DE),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              Icons.notifications_none_rounded,
              color: const Color(0xFF211829),
              size: 22,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Push notifications',
                  style: TextStyle(
                    color: foreground,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Master control for all Novyn alerts',
                  style: TextStyle(
                    color: foreground.withValues(alpha: .82),
                    fontSize: 11.5,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          if (saving)
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: accent,
              ),
            )
          else
            Switch.adaptive(
              value: value,
              activeColor: Colors.white,
              activeTrackColor: accent,
              inactiveThumbColor: Colors.white,
              inactiveTrackColor: dark ? const Color(0xFF454252) : const Color(0xFFCFCBD4),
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

class _NotificationCategoryTile extends StatelessWidget {
  const _NotificationCategoryTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.fill,
    required this.saving,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final bool value;
  final Color fill;
  final bool saving;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      height: 98,
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: NovynTheme.settingsCardSurface(context, lightColor: fill),
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: NovynTheme.settingsCardOutline(context, lightColor: const Color(0xFFE8DED5))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: const Color(0xFF211829), size: 18),
              ),
              const Spacer(),
              if (saving)
                SizedBox(
                  width: 19,
                  height: 19,
                  child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                )
              else
                Transform.scale(
                  scale: .82,
                  alignment: Alignment.centerRight,
                  child: Switch.adaptive(
                    value: value,
                    activeColor: Colors.white,
                    activeTrackColor: accent,
                    inactiveThumbColor: Colors.white,
                    inactiveTrackColor: dark ? const Color(0xFF454252) : const Color(0xFFCFCBD4),
                    trackOutlineColor: MaterialStateProperty.all(Colors.transparent),
                    onChanged: (next) {
                      HapticService.vibrate(NovynHapticType.selection);
                      onChanged(next);
                    },
                  ),
                ),
            ],
          ),
          const Spacer(),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: theme.colorScheme.onSurface,
              fontSize: 13,
              height: 1.14,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuietHoursTimeCard extends StatelessWidget {
  const _QuietHoursTimeCard({
    required this.title,
    required this.value,
    required this.onTap,
  });

  final String title;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .8,
                  ),
                ),
              ),
              Text(
                value,
                style: TextStyle(
                  color: accent,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, color: accent, size: 17),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotificationToggleRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBgColor;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _NotificationToggleRow({
    required this.icon,
    required this.iconColor,
    required this.iconBgColor,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                    letterSpacing: -.2,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch.adaptive(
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
          ),
        ],
      ),
    );
  }
}

class _NavigationRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBgColor;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback onTap;

  const _NavigationRow({
    required this.icon,
    required this.iconColor,
    required this.iconBgColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface)),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            trailing ?? const Icon(Icons.chevron_right_rounded, color: Color(0xFF9B96A2)),
          ],
        ),
      ),
    );
  }
}

