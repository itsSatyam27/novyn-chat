import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:novyn/services/haptic_service.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:novyn/widgets/novyn_alert.dart';

import '../../../services/settings_service.dart';
import '../../../services/socket_service.dart';
import '../../../theme/novyn_theme.dart';
import '../../../widgets/novyn_page_route.dart';
import 'muted_chats_screen.dart';
import 'sound_vibration_screen.dart';
import 'notification_simulator_screen.dart';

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
    if (value && NovynAlert.guardMessagePreviewEnable(context)) return;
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

  Future<void> _showCategorySheet(
    String title,
    List<Map<String, Object>> items,
  ) async {
    final settings = context.read<SettingsService>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: .42),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * .72,
          ),
          decoration: BoxDecoration(
            color: NovynTheme.pageBg(sheetContext),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: StatefulBuilder(
            builder: (context, setSheetState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.4,
                      ),
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                    child: Container(
                      decoration: BoxDecoration(
                        color: NovynTheme.settingsCardSurface(
                          context,
                          lightColor: Colors.white,
                        ),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var index = 0; index < items.length; index++)
                            Builder(builder: (context) {
                              final item = items[index];
                              final key = item['key']! as String;
                              final label = item['title']! as String;
                              final subtitle = item['subtitle']! as String;
                              final icon = item['icon']! as IconData;
                              final bg = item['color']! as Color;
                              final value = settings.notificationPreference(key);
                              final saving = _savingKeys.contains(key);
                              return _SheetPreferenceRow(
                                icon: icon,
                                iconBackground: bg,
                                title: label,
                                subtitle: subtitle,
                                value: value,
                                saving: saving,
                                enabled: settings.notificationsOn,
                                onChanged: (next) async {
                                  setSheetState(() {});
                                  await _saveServerToggle(
                                    key,
                                    next,
                                    (v) => settings.setNotificationPreference(key, v),
                                  );
                                  if (mounted) setSheetState(() {});
                                },
                              );
                            }),
                        ],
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

  Future<void> _showQuietHoursSheet() async {
    final settings = context.read<SettingsService>();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          decoration: BoxDecoration(
            color: NovynTheme.pageBg(sheetContext),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: StatefulBuilder(
            builder: (context, setSheetState) {
              final active = settings.notificationPreference('quietHoursEnabled');
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _NotificationToggleRow(
                    icon: LucideIcons.moon,
                    iconColor: Theme.of(context).colorScheme.primary,
                    iconBgColor: Theme.of(context).colorScheme.primaryContainer,
                    title: 'Quiet hours',
                    subtitle: 'Silence non-call notifications',
                    value: active,
                    saving: _savingKeys.contains('quietHoursEnabled'),
                    onChanged: (next) async {
                      await _saveQuietHoursToggle(next);
                      if (mounted) setSheetState(() {});
                    },
                  ),
                  if (active) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _QuietHoursTimeCard(
                            title: 'START',
                            value: settings.quietHoursStart,
                            onTap: () async {
                              await _pickQuietHours(true);
                              if (mounted) setSheetState(() {});
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _QuietHoursTimeCard(
                            title: 'END',
                            value: settings.quietHoursEnd,
                            onTap: () async {
                              await _pickQuietHours(false);
                              if (mounted) setSheetState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _toggleQuickPreference(String key, bool value) async {
    if (key == 'quietHoursEnabled') {
      if (value) {
        await _saveQuietHoursToggle(true);
      } else {
        await _showQuietHoursSheet();
      }
    } else {
      final settings = context.read<SettingsService>();
      await _saveServerToggle(
        key,
        value,
        (v) => settings.setNotificationPreference(key, v),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final theme = Theme.of(context);
    final enabled = settings.notificationsOn;
    final previews = settings.messagePreview;
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    // Category pastels follow the selected accent gently, while retaining
    // the distinct colours shown in the full-screen reference.
    Color pastel(Color base) => dark
        ? Color.lerp(base, NovynTheme.settingsDarkCard, .76)!
        : Color.lerp(base, accent, .10)!;
    Color iconInk(Color base) => dark
        ? Color.lerp(base, Colors.white, .22)!
        : base;
    final lavender = pastel(const Color(0xFFE6DFFF));
    final pink = pastel(const Color(0xFFF7D6E3));
    final blue = pastel(const Color(0xFFDCE7FF));
    final mint = pastel(const Color(0xFFD2F0E3));
    final yellow = pastel(const Color(0xFFFFE9B8));
    final vibration = settings.notificationPreference('notificationVibrationEnabled');
    final quietHours = settings.notificationPreference('quietHoursEnabled');

    Widget categoryRow({
      required String title,
      required String? subtitle,
      required IconData icon,
      required Color color,
      required Color iconColor,
      required VoidCallback onTap,
    }) => _NavigationRow(
      icon: icon,
      iconColor: iconInk(iconColor),
      iconBgColor: color,
      title: title,
      subtitle: subtitle,
      onTap: onTap,
    );

    Widget sectionLabel(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(
        title,
        style: TextStyle(
          color: theme.colorScheme.onSurfaceVariant,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          letterSpacing: .1,
        ),
      ),
    );

    Widget surface(List<Widget> children) => Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: NovynTheme.settingsCardSurface(context, lightColor: Colors.white),
        borderRadius: BorderRadius.circular(26),
        boxShadow: dark ? null : [
          BoxShadow(
            color: const Color(0xFF211829).withValues(alpha: .035),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          children: [
            _ScreenHeader(
              title: 'Notifications',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 8),
            _MasterNotificationCard(
              value: enabled,
              saving: _savingKeys.contains('notificationsEnabled'),
              onChanged: _saveMasterToggle,
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _QuickNotificationTile(
                    icon: LucideIcons.eye,
                    iconColor: iconInk(const Color(0xFF315FC2)),
                    title: 'Previews',
                    valueLabel: previews ? 'On' : 'Off',
                    value: previews,
                    saving: _savingKeys.contains('messagePreviewEnabled'),
                    background: accent,
                    iconBackground: blue,
                    enabled: enabled,
                    onTap: () => _savePreviewToggle(!previews),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _QuickNotificationTile(
                    icon: LucideIcons.moon,
                    iconColor: iconInk(const Color(0xFF6952C9)),
                    title: 'Quiet hours',
                    valueLabel: quietHours ? 'On' : 'Off',
                    value: quietHours,
                    saving: _savingKeys.contains('quietHoursEnabled'),
                    background: accent,
                    iconBackground: lavender,
                    enabled: enabled,
                    onTap: () => quietHours
                        ? _showQuietHoursSheet()
                        : _toggleQuickPreference('quietHoursEnabled', true),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _QuickNotificationTile(
                    icon: LucideIcons.vibrate,
                    iconColor: iconInk(const Color(0xFFB52D63)),
                    title: 'Vibration',
                    valueLabel: vibration ? 'On' : 'Off',
                    value: vibration,
                    saving: _savingKeys.contains('notificationVibrationEnabled'),
                    background: accent,
                    iconBackground: pink,
                    enabled: enabled,
                    onTap: () => _toggleQuickPreference('notificationVibrationEnabled', !vibration),
                  ),
                ),
              ],
            ),
            sectionLabel('What notifies you'),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: 1,
              child: IgnorePointer(
                ignoring: !enabled,
                child: surface([
                  categoryRow(
                    title: 'Messages',
                    subtitle: 'Direct, groups, mentions',
                    icon: LucideIcons.messageCircle,
                    color: lavender,
                    iconColor: const Color(0xFF6651C7),
                    onTap: () => _showCategorySheet('Messages', [
                      {'key':'directMessagesEnabled','title':'Direct messages','subtitle':'One-to-one chats','icon':LucideIcons.messageCircle,'color':lavender},
                      {'key':'groupMessagesEnabled','title':'Group messages','subtitle':'All your groups','icon':LucideIcons.users,'color':mint},
                      {'key':'mentionsRepliesEnabled','title':'Mentions & replies','subtitle':'When someone tags or answers you','icon':LucideIcons.atSign,'color':yellow},
                    ]),
                  ),
                  categoryRow(
                    title: 'Social',
                    subtitle: 'Friend requests, group invites',
                    icon: LucideIcons.userPlus,
                    color: mint,
                    iconColor: const Color(0xFF168563),
                    onTap: () => _showCategorySheet('Social', [
                      {'key':'friendRequestsEnabled','title':'Friend requests','subtitle':'When someone sends you a request','icon':LucideIcons.userPlus,'color':mint},
                      {'key':'friendRequestAcceptedEnabled','title':'Request accepted','subtitle':'When a friend request is accepted','icon':LucideIcons.userRoundPlus,'color':lavender},
                      {'key':'groupInvitationsEnabled','title':'Group invitations','subtitle':'Invites to join a group','icon':LucideIcons.userRoundPlus,'color':pink},
                    ]),
                  ),
                  categoryRow(
                    title: 'Calls',
                    subtitle: 'Voice, video, missed',
                    icon: LucideIcons.phone,
                    color: yellow,
                    iconColor: const Color(0xFF98670B),
                    onTap: () => _showCategorySheet('Calls', [
                      {'key':'voiceCallsEnabled','title':'Voice calls','subtitle':'Incoming voice calls','icon':LucideIcons.phone,'color':mint},
                      {'key':'videoCallsEnabled','title':'Video calls','subtitle':'Incoming video calls','icon':LucideIcons.video,'color':lavender},
                      {'key':'missedCallsEnabled','title':'Missed calls','subtitle':'Calls you could not answer','icon':LucideIcons.phoneMissed,'color':yellow},
                    ]),
                  ),
                  categoryRow(
                    title: 'Games',
                    subtitle: 'Invitations, results',
                    icon: LucideIcons.gamepad2,
                    color: pink,
                    iconColor: const Color(0xFFB52C64),
                    onTap: () => _showCategorySheet('Games', [
                      {'key':'gameInvitationsEnabled','title':'Game invitations','subtitle':'When friends invite you to play','icon':LucideIcons.gamepad2,'color':pink},
                      {'key':'gameResultsEnabled','title':'Game results','subtitle':'Results from your games','icon':LucideIcons.trophy,'color':yellow},
                    ]),
                  ),
                  categoryRow(
                    title: 'Discover',
                    subtitle: 'Posts, comments, mentions',
                    icon: LucideIcons.compass,
                    color: blue,
                    iconColor: const Color(0xFF315FC2),
                    onTap: () => _showCategorySheet('Discover', [
                      {'key':'discoverPostsEnabled','title':'Posts','subtitle':'New posts in your feed','icon':LucideIcons.fileText,'color':blue},
                      {'key':'discoverCommentsEnabled','title':'Comments & replies','subtitle':'Replies to posts and comments','icon':LucideIcons.messageCircle,'color':lavender},
                      {'key':'discoverMentionsEnabled','title':'Mentions','subtitle':'When someone mentions you','icon':LucideIcons.atSign,'color':yellow},
                      {'key':'communityActivityEnabled','title':'Community activity','subtitle':'Updates from your communities','icon':LucideIcons.users,'color':mint},
                    ]),
                  ),
                ]),
              ),
            ),
            sectionLabel('Sound and display'),
            surface([
              categoryRow(
                title: 'Sound & vibration',
                subtitle: 'Sound on, choose tones',
                icon: LucideIcons.volume2,
                color: blue,
                iconColor: const Color(0xFF315FC2),
                onTap: () => _open(context, const SoundVibrationScreen()),
              ),
              FutureBuilder<int>(
                future: _mutedCountFuture,
                builder: (context, snapshot) => categoryRow(
                  title: 'Muted chats',
                  subtitle: snapshot.hasData ? '${snapshot.data} muted' : 'Manage muted conversations',
                  icon: LucideIcons.bellOff,
                    color: pink,
                    iconColor: const Color(0xFFB52C64),
                  onTap: () => _open(context, const MutedChatsScreen()),
                ),
              ),
              categoryRow(
                title: 'In-app alert style',
                subtitle: null,
                icon: LucideIcons.panelTop,
                color: yellow,
                iconColor: const Color(0xFF98670B),
                onTap: () => _open(context, const NotificationSimulatorScreen()),
              ),
            ]),
            const SizedBox(height: 12),
          ],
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
              child: Icon(LucideIcons.chevronLeft, color: ink, size: 18),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 22,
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

class _QuickNotificationTile extends StatelessWidget {
  const _QuickNotificationTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.saving,
    required this.background,
    required this.iconBackground,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String valueLabel;
  final bool value;
  final bool saving;
  final Color background;
  final Color iconBackground;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = value;
    final theme = Theme.of(context);
    final baseSurface =
        NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    final fill = active ? background : baseSurface;
    final foreground = active
        ? (fill.computeLuminance() > .30
            ? const Color(0xFF211829)
            : Colors.white)
        : theme.colorScheme.onSurface;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: enabled ? 1 : .72,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(21),
        child: InkWell(
          onTap: enabled && !saving ? () {
            HapticService.vibrate(NovynHapticType.selection);
            onTap();
          } : null,
          borderRadius: BorderRadius.circular(21),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(11, 11, 7, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: iconBackground,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, color: iconColor, size: 21),
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.2,
                  ),
                ),
                Text(
                  saving ? 'Saving…' : valueLabel,
                  maxLines: 1,
                  style: TextStyle(
                    color: foreground.withValues(alpha: active ? .95 : .72),
                    fontSize: 12,
                    height: 1.2,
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

class _SheetPreferenceRow extends StatelessWidget {
  const _SheetPreferenceRow({
    required this.icon,
    required this.iconBackground,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.saving,
    required this.enabled,
    required this.onChanged,
  });

  final IconData icon;
  final Color iconBackground;
  final String title;
  final String subtitle;
  final bool value;
  final bool saving;
  final bool enabled;
  final ValueChanged<bool> onChanged;


  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : .42,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: iconBackground,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Icon(
                icon,
                color: Theme.of(context).brightness == Brightness.dark
                    ? Color.lerp(iconBackground, Colors.white, .56)
                    : Color.lerp(iconBackground, const Color(0xFF211829), .54),
                size: 20,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: ink,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (saving)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Switch.adaptive(
                value: value,
                activeColor: Colors.white,
                activeTrackColor: Theme.of(context).colorScheme.primary,
                inactiveThumbColor: Colors.white,
                inactiveTrackColor: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF3B394E)
                    : const Color(0xFFE2E0EC),
                trackOutlineColor: MaterialStateProperty.all(Colors.transparent),
                onChanged: enabled ? (next) {
                  HapticService.vibrate(NovynHapticType.selection);
                  onChanged(next);
                } : null,
              ),
          ],
        ),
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
    final cardBackground = NovynTheme.settingsDarkCard;
    final foreground = Colors.white;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
      decoration: BoxDecoration(
        color: cardBackground,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: NovynTheme.settingsDarkCardBorder,
          width: dark ? 1 : 0,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Color.lerp(accent, Colors.white, .82),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              LucideIcons.bell,
              color: accent,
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
                  value ? 'On for all Novyn alerts' : 'Off for all Novyn alerts',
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
              activeTrackColor: Theme.of(context).colorScheme.primary,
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
              Icon(LucideIcons.chevronRight, color: accent, size: 17),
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
  final bool saving;

  const _NotificationToggleRow({
    required this.icon,
    required this.iconColor,
    required this.iconBgColor,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.saving = false,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: iconBgColor,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(icon, color: iconColor, size: 19),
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
          if (saving)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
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
  final String? subtitle;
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: iconBgColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: iconColor, size: 19),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 13,
                          ),
                    ),
                  ],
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

