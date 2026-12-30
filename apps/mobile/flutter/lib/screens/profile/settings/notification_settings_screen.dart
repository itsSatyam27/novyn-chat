import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:novyn/services/haptic_service.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../services/settings_service.dart';
import '../../../services/socket_service.dart';
import '../../../services/notification_service.dart';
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

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen> with WidgetsBindingObserver {
  final Set<String> _savingKeys = <String>{};
  late Future<int> _mutedCountFuture;
  bool _devicePermissionGranted = false;
  bool _permissionStatusLoaded = false;
  bool _requestingDevicePermission = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _mutedCountFuture = MutedChatsScreen.countMutedChats(
      context.read<SocketService>(),
    );
    _refreshDevicePermissionStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshDevicePermissionStatus();
    }
  }

  Future<void> _refreshDevicePermissionStatus() async {
    try {
      final status =
          await NotificationService.deviceNotificationPermissionStatus();
      if (!mounted) return;
      setState(() {
        _devicePermissionGranted = status.isGranted;
        _permissionStatusLoaded = true;
      });
      if (status.isGranted &&
          context.read<SettingsService>().notificationsOn) {
        await NotificationService.syncDeviceTokenIfPermitted();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _devicePermissionGranted = false;
          _permissionStatusLoaded = true;
        });
      }
    }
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
    if (!value) {
      await _saveServerToggle(
        'notificationsEnabled',
        false,
        context.read<SettingsService>().setNotifications,
      );
      return;
    }

    if (_requestingDevicePermission) return;
    setState(() => _requestingDevicePermission = true);
    PermissionStatus status;
    try {
      status = await NotificationService.requestDeviceNotificationPermission();
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(content: Text('Could not request notification permission: $error')),
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _requestingDevicePermission = false);
    }

    if (!mounted) return;
    setState(() {
      _devicePermissionGranted = status.isGranted;
      _permissionStatusLoaded = true;
    });
    if (!status.isGranted) {
      if (status.isPermanentlyDenied || status.isRestricted) {
        final openSettings = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Allow notifications'),
            content: const Text(
              'Novyn needs notification permission from your device to show push alerts. Open system settings and allow notifications for Novyn.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Not now'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Open settings'),
              ),
            ],
          ),
        );
        if (openSettings == true) {
          await openAppSettings();
        }
      } else {
        context.showNovynAlert(
          const SnackBar(
            content: Text('Notification permission was not granted. Push notifications remain off.'),
          ),
        );
      }
      return;
    }

    await _saveServerToggle(
      'notificationsEnabled',
      true,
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
      await _saveQuietHoursToggle(value);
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
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);
    final page = dark ? NovynTheme.pageBg(context) : const Color(0xFFF3F1FC);
    final card = NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    final enabled = settings.notificationsOn && _devicePermissionGranted;
    final previews = settings.messagePreview;
    final quietHours = settings.notificationPreference('quietHoursEnabled');
    final vibration =
        settings.notificationPreference('notificationVibrationEnabled');
    final masterBusy = _savingKeys.contains('notificationsEnabled') ||
        _requestingDevicePermission ||
        !_permissionStatusLoaded;

    Color pastel(Color base) => dark
        ? Color.lerp(base, NovynTheme.settingsDarkCard, .76)!
        : Color.lerp(base, accent, .10)!;
    final lavender = pastel(const Color(0xFFE6DFFF));
    final pink = pastel(const Color(0xFFF7D6E3));
    final blue = pastel(const Color(0xFFDCE7FF));
    final mint = pastel(const Color(0xFFD2F0E3));
    final yellow = pastel(const Color(0xFFFFE9B8));

    Widget sectionLabel(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(6, 18, 6, 11),
      child: Text(
        title,
        style: TextStyle(
          color: muted,
          fontSize: 14.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -.15,
        ),
      ),
    );

    Widget groupedCard(List<Widget> children, {EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 6)}) {
      return Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: card,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      );
    }

    Widget toggleRow({
      required IconData icon,
      required String title,
      String? subtitle,
      required bool value,
      required ValueChanged<bool> onChanged,
      bool busy = false,
      bool enabled = true,
      double height = 66,
    }) {
      return SizedBox(
        height: height,
        child: Row(
          children: [
            SizedBox(
              width: 38,
              child: Icon(icon, color: accent, size: 25),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.3,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: muted,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (busy)
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: accent,
                ),
              )
            else
              Transform.scale(
                scale: .98,
                child: Switch.adaptive(
                  value: value,
                  onChanged: enabled ? (next) {
                    HapticService.vibrate(NovynHapticType.selection);
                    onChanged(next);
                  } : null,
                  activeColor: Colors.white,
                  activeTrackColor: accent,
                  inactiveThumbColor: Colors.white,
                  inactiveTrackColor:
                      dark ? const Color(0xFF45415A) : const Color(0xFFDCD9ED),
                  trackOutlineColor:
                      WidgetStateProperty.all(Colors.transparent),
                ),
              ),
          ],
        ),
      );
    }

    Widget categoryRow({
      required String title,
      required String subtitle,
      required IconData icon,
      required Color color,
      required VoidCallback onTap,
    }) => _NavigationRow(
      icon: icon,
      iconColor: Color.lerp(accent, color, .10)!,
      iconBgColor: color,
      title: title,
      subtitle: subtitle,
      onTap: onTap,
    );

    Widget timeCard(String title, String value, VoidCallback onTap) {
      final pieces = value.split(':');
      final hour = int.tryParse(pieces.first) ?? 22;
      final minute = pieces.length > 1 ? int.tryParse(pieces[1]) ?? 0 : 0;
      final label = TimeOfDay(hour: hour, minute: minute).format(context);
      return Expanded(
        child: Material(
          color: page,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            onTap: enabled && quietHours ? onTap : null,
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: muted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: accent,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.access_time_rounded, color: ink, size: 22),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
          children: [
            _ScreenHeader(
              title: 'Notifications',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 10),
            _MasterNotificationCard(
              value: enabled,
              saving: masterBusy,
              subtitle: !_devicePermissionGranted
                  ? 'Allow device permission to receive alerts'
                  : settings.notificationsOn
                      ? 'All Novyn alerts'
                      : 'Turn on to receive all Novyn alerts',
              onChanged: _saveMasterToggle,
            ),
            const SizedBox(height: 16),
            groupedCard([
              toggleRow(
                icon: LucideIcons.eye,
                title: 'Previews',
                value: previews,
                busy: _savingKeys.contains('messagePreviewEnabled'),
                enabled: enabled,
                onChanged: _savePreviewToggle,
              ),
              toggleRow(
                icon: LucideIcons.moon,
                title: 'Quiet hours',
                value: quietHours,
                busy: _savingKeys.contains('quietHoursEnabled'),
                enabled: enabled,
                onChanged: _saveQuietHoursToggle,
              ),
              Padding(
                padding: const EdgeInsets.only(left: 0, right: 0, bottom: 8),
                child: Row(
                  children: [
                    timeCard(
                      'Start',
                      settings.quietHoursStart,
                      () => _pickQuietHours(true),
                    ),
                    const SizedBox(width: 12),
                    timeCard(
                      'End',
                      settings.quietHoursEnd,
                      () => _pickQuietHours(false),
                    ),
                  ],
                ),
              ),
              toggleRow(
                icon: LucideIcons.smartphone,
                title: 'Vibration',
                value: vibration,
                busy: _savingKeys.contains('notificationVibrationEnabled'),
                enabled: enabled,
                onChanged: (value) => _toggleQuickPreference(
                  'notificationVibrationEnabled',
                  value,
                ),
              ),
            ]),
            sectionLabel('What notifies you'),
            IgnorePointer(
              ignoring: !enabled,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: enabled ? 1 : .46,
                child: groupedCard([
                  categoryRow(
                    title: 'Messages',
                    subtitle: 'Direct, groups, mentions',
                    icon: LucideIcons.messageCircle,
                    color: lavender,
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
                    color: blue,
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
                    onTap: () => _showCategorySheet('Games', [
                      {'key':'gameInvitationsEnabled','title':'Game invitations','subtitle':'When friends invite you to play','icon':LucideIcons.gamepad2,'color':pink},
                      {'key':'gameResultsEnabled','title':'Game results','subtitle':'Results from your games','icon':LucideIcons.trophy,'color':yellow},
                    ]),
                  ),
                  categoryRow(
                    title: 'Discover',
                    subtitle: 'Posts, comments, mentions',
                    icon: LucideIcons.compass,
                    color: lavender,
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
            groupedCard([
              categoryRow(
                title: 'Sound & vibration',
                subtitle: '',
                icon: LucideIcons.volume2,
                color: blue,
                onTap: () => _open(context, const SoundVibrationScreen()),
              ),
              FutureBuilder<int>(
                future: _mutedCountFuture,
                builder: (context, snapshot) => categoryRow(
                  title: 'Muted chats',
                  subtitle: snapshot.hasData
                      ? '${snapshot.data} muted'
                      : 'Loading muted chats',
                  icon: LucideIcons.bellOff,
                  color: pink,
                  onTap: () => _open(context, const MutedChatsScreen()),
                ),
              ),
              categoryRow(
                title: 'In-app alert style',
                subtitle: '',
                icon: LucideIcons.panelTop,
                color: yellow,
                onTap: () => _open(context, const NotificationSimulatorScreen()),
              ),
            ]),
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
      padding: const EdgeInsets.only(top: 3, bottom: 8),
      child: Row(
        children: [
          Material(
            color: NovynTheme.settingsCardSurface(context, lightColor: Colors.white),
            borderRadius: BorderRadius.circular(17),
            child: InkWell(
              onTap: () {
                HapticService.vibrate(NovynHapticType.light);
                onBack();
              },
              borderRadius: BorderRadius.circular(17),
              child: SizedBox(
                width: 56,
                height: 56,
                child: Icon(Icons.arrow_back_rounded, color: ink, size: 23),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 25,
                fontWeight: FontWeight.w800,
                letterSpacing: -.65,
              ),
            ),
          ),
        ],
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
    required this.subtitle,
    required this.onChanged,
  });

  final bool value;
  final bool saving;
  final String subtitle;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Theme.of(context).colorScheme.onSurface;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final surface =
        NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 17, 20),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Icon(
              Icons.notifications_none_rounded,
              color: ink,
              size: 34,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Push notifications',
                  style: TextStyle(
                    color: ink,
                    fontSize: 17.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.3,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: muted,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (saving)
            SizedBox(
              width: 23,
              height: 23,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: accent,
              ),
            )
          else
            Transform.scale(
              scale: .98,
              child: Switch.adaptive(
                value: value,
                onChanged: onChanged,
                activeColor: Colors.white,
                activeTrackColor: accent,
                inactiveThumbColor: Colors.white,
                inactiveTrackColor: dark
                    ? const Color(0xFF45415A)
                    : const Color(0xFFDCD9ED),
                trackOutlineColor:
                    WidgetStateProperty.all(Colors.transparent),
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
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticService.vibrate(NovynHapticType.light);
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          child: Row(
            children: [
              SizedBox(
                width: 38,
                child: Icon(
                  icon,
                  color: Color.lerp(colors.primary, iconBgColor, .10)!,
                  size: 25,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                        letterSpacing: -.3,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing ?? Icon(
                Icons.chevron_right_rounded,
                color: colors.onSurfaceVariant,
                size: 23,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
