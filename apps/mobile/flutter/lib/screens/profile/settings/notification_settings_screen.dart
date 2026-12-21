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
            maxHeight: MediaQuery.of(sheetContext).size.height * .78,
          ),
          decoration: BoxDecoration(
            color: NovynTheme.pageBg(sheetContext),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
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
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.4,
                      ),
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    child: Container(
                      decoration: BoxDecoration(
                        color: NovynTheme.settingsCardSurface(
                          context,
                          lightColor: Colors.white,
                        ),
                        borderRadius: BorderRadius.circular(25),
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
                    icon: Icons.nightlight_round,
                    iconColor: const Color(0xFF5C45C8),
                    iconBgColor: const Color(0xFFDEDBFF),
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
    const lavender = Color(0xFFDEDBFF);
    const pink = Color(0xFFF7D3DE);
    const blue = Color(0xFFCEDFFF);
    const mint = Color(0xFFC6EFDE);
    const yellow = Color(0xFFFFE79C);
    final vibration = settings.notificationPreference('notificationVibrationEnabled');
    final quietHours = settings.notificationPreference('quietHoursEnabled');

    Widget categoryRow({
      required String title,
      required String subtitle,
      required IconData icon,
      required Color color,
      required VoidCallback onTap,
    }) => _NavigationRow(
      icon: icon,
      iconColor: _iconInk(color),
      iconBgColor: color,
      title: title,
      subtitle: subtitle,
      onTap: onTap,
    );

    Widget sectionLabel(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 9),
      child: Text(
        title,
        style: TextStyle(
          color: theme.colorScheme.onSurfaceVariant,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    Widget surface(List<Widget> children) => Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: NovynTheme.settingsCardSurface(context, lightColor: Colors.white),
        borderRadius: BorderRadius.circular(25),
        border: Border.all(
          color: NovynTheme.settingsCardOutline(
            context,
            lightColor: const Color(0xFFE8E2F2),
          ),
        ),
        boxShadow: dark ? null : [
          BoxShadow(
            color: const Color(0xFF211829).withValues(alpha: .035),
            blurRadius: 16,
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
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 30),
          physics: const BouncingScrollPhysics(),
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _QuickNotificationTile(
                    icon: Icons.visibility_outlined,
                    title: 'Previews',
                    valueLabel: previews ? 'On' : 'Off',
                    value: previews,
                    saving: _savingKeys.contains('messagePreviewEnabled'),
                    background: theme.colorScheme.primary,
                    iconBackground: blue,
                    iconColor: const Color(0xFF2858B9),
                    enabled: enabled,
                    onTap: () => _savePreviewToggle(!previews),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickNotificationTile(
                    icon: Icons.nightlight_round,
                    title: 'Quiet hours',
                    valueLabel: quietHours ? 'On' : 'Off',
                    value: quietHours,
                    saving: _savingKeys.contains('quietHoursEnabled'),
                    background: theme.colorScheme.primary,
                    iconBackground: lavender,
                    iconColor: const Color(0xFF5C45C8),
                    enabled: enabled,
                    onTap: () => quietHours
                        ? _showQuietHoursSheet()
                        : _toggleQuickPreference('quietHoursEnabled', true),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickNotificationTile(
                    icon: Icons.vibration_rounded,
                    title: 'Vibration',
                    valueLabel: vibration ? 'On' : 'Off',
                    value: vibration,
                    saving: _savingKeys.contains('notificationVibrationEnabled'),
                    background: theme.colorScheme.primary,
                    iconBackground: pink,
                    iconColor: const Color(0xFFB41450),
                    enabled: enabled,
                    onTap: () => _toggleQuickPreference('notificationVibrationEnabled', !vibration),
                  ),
                ),
              ],
            ),
            sectionLabel('What notifies you'),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: enabled ? 1 : .45,
              child: IgnorePointer(
                ignoring: !enabled,
                child: surface([
                  categoryRow(
                    title: 'Messages',
                    subtitle: 'Direct, groups, mentions',
                    icon: Icons.chat_bubble_outline_rounded,
                    color: lavender,
                    onTap: () => _showCategorySheet('Messages', [
                      {'key':'directMessagesEnabled','title':'Direct messages','subtitle':'One-to-one chats','icon':Icons.chat_bubble_outline_rounded,'color':lavender},
                      {'key':'groupMessagesEnabled','title':'Group messages','subtitle':'All your groups','icon':Icons.groups_outlined,'color':mint},
                      {'key':'mentionsRepliesEnabled','title':'Mentions & replies','subtitle':'When someone tags or answers you','icon':Icons.alternate_email_rounded,'color':yellow},
                    ]),
                  ),
                  categoryRow(
                    title: 'Social',
                    subtitle: 'Friend requests, group invites',
                    icon: Icons.person_add_alt_1_rounded,
                    color: mint,
                    onTap: () => _showCategorySheet('Social', [
                      {'key':'friendRequestsEnabled','title':'Friend requests','subtitle':'When someone sends you a request','icon':Icons.person_add_alt_1_rounded,'color':mint},
                      {'key':'friendRequestAcceptedEnabled','title':'Request accepted','subtitle':'When a friend request is accepted','icon':Icons.person_add_alt_rounded,'color':lavender},
                      {'key':'groupInvitationsEnabled','title':'Group invitations','subtitle':'Invites to join a group','icon':Icons.group_add_outlined,'color':pink},
                    ]),
                  ),
                  categoryRow(
                    title: 'Calls',
                    subtitle: 'Voice, video, missed',
                    icon: Icons.call_outlined,
                    color: yellow,
                    onTap: () => _showCategorySheet('Calls', [
                      {'key':'voiceCallsEnabled','title':'Voice calls','subtitle':'Incoming voice calls','icon':Icons.call_outlined,'color':mint},
                      {'key':'videoCallsEnabled','title':'Video calls','subtitle':'Incoming video calls','icon':Icons.videocam_outlined,'color':lavender},
                      {'key':'missedCallsEnabled','title':'Missed calls','subtitle':'Calls you could not answer','icon':Icons.call_missed_outgoing_rounded,'color':yellow},
                    ]),
                  ),
                  categoryRow(
                    title: 'Games',
                    subtitle: 'Invitations, results',
                    icon: Icons.sports_esports_outlined,
                    color: pink,
                    onTap: () => _showCategorySheet('Games', [
                      {'key':'gameInvitationsEnabled','title':'Game invitations','subtitle':'When friends invite you to play','icon':Icons.sports_esports_outlined,'color':pink},
                      {'key':'gameResultsEnabled','title':'Game results','subtitle':'Results from your games','icon':Icons.emoji_events_outlined,'color':yellow},
                    ]),
                  ),
                  categoryRow(
                    title: 'Discover',
                    subtitle: 'Posts, comments, mentions',
                    icon: Icons.explore_outlined,
                    color: blue,
                    onTap: () => _showCategorySheet('Discover', [
                      {'key':'discoverPostsEnabled','title':'Posts','subtitle':'New posts in your feed','icon':Icons.article_outlined,'color':blue},
                      {'key':'discoverCommentsEnabled','title':'Comments & replies','subtitle':'Replies to posts and comments','icon':Icons.mode_comment_outlined,'color':lavender},
                      {'key':'discoverMentionsEnabled','title':'Mentions','subtitle':'When someone mentions you','icon':Icons.alternate_email_rounded,'color':yellow},
                      {'key':'communityActivityEnabled','title':'Community activity','subtitle':'Updates from your communities','icon':Icons.groups_outlined,'color':mint},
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
                icon: Icons.volume_up_outlined,
                color: blue,
                onTap: () => _open(context, const SoundVibrationScreen()),
              ),
              FutureBuilder<int>(
                future: _mutedCountFuture,
                builder: (context, snapshot) => categoryRow(
                  title: 'Muted chats',
                  subtitle: snapshot.hasData ? '${snapshot.data} muted' : 'Manage muted conversations',
                  icon: Icons.notifications_off_outlined,
                  color: pink,
                  onTap: () => _open(context, const MutedChatsScreen()),
                ),
              ),
              categoryRow(
                title: 'In-app alert style',
                subtitle: 'Preview notification appearance',
                icon: Icons.web_asset_outlined,
                color: yellow,
                onTap: () => _open(context, const NotificationSimulatorScreen()),
              ),
            ]),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Color _iconInk(Color background) {
    if (background == const Color(0xFFC6EFDE)) return const Color(0xFF08795C);
    if (background == const Color(0xFFFFE79C)) return const Color(0xFF8B5A00);
    if (background == const Color(0xFFF7D3DE)) return const Color(0xFFB41450);
    if (background == const Color(0xFFCEDFFF)) return const Color(0xFF2858B9);
    return const Color(0xFF5C45C8);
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
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.saving,
    required this.background,
    required this.iconBackground,
    required this.iconColor,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String valueLabel;
  final bool value;
  final bool saving;
  final Color background;
  final Color iconBackground;
  final Color iconColor;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = value;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = active
        ? background
        : NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    final foreground = active ? Colors.white : Theme.of(context).colorScheme.onSurface;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: enabled ? 1 : .42,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(25),
        child: InkWell(
          onTap: enabled && !saving ? () {
            HapticService.vibrate(NovynHapticType.selection);
            onTap();
          } : null,
          borderRadius: BorderRadius.circular(25),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 39,
                  height: 39,
                  decoration: BoxDecoration(
                    color: iconBackground,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, color: iconColor, size: 22),
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.2,
                  ),
                ),
                Text(
                  saving ? 'Saving…' : valueLabel,
                  maxLines: 1,
                  style: TextStyle(
                    color: foreground.withValues(alpha: active ? .95 : .72),
                    fontSize: 12.5,
                    height: 1.25,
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

  Color get _iconColor {
    if (iconBackground == const Color(0xFFC6EFDE)) return const Color(0xFF08795C);
    if (iconBackground == const Color(0xFFFFE79C)) return const Color(0xFF8B5A00);
    if (iconBackground == const Color(0xFFF7D3DE)) return const Color(0xFFB41450);
    if (iconBackground == const Color(0xFFCEDFFF)) return const Color(0xFF2858B9);
    return const Color(0xFF5C45C8);
  }

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : .42,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: iconBackground,
                borderRadius: BorderRadius.circular(14),
              ),
              alignment: Alignment.center,
              child: Icon(icon, color: _iconColor, size: 21),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: ink,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12.5,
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
            width: 38,
            height: 38,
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
                    fontSize: 14.5,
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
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
            trailing ?? const Icon(Icons.chevron_right_rounded, color: Color(0xFF9B96A2)),
          ],
        ),
      ),
    );
  }
}

