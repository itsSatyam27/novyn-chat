import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_service.dart';
import '../../services/friend_service.dart';
import '../../services/notification_inbox_service.dart';
import '../../services/notification_service.dart';
import '../../theme/novyn_theme.dart';
import '../calls/calls_screen.dart';
import '../profile/settings/active_sessions_screen.dart';
import '../profile/settings/notification_settings_screen.dart';
import 'package:novyn/widgets/novyn_icon.dart';

enum _InboxFilter { all, messages, calls, requests }

class NotificationInboxScreen extends StatefulWidget {
  const NotificationInboxScreen({super.key});

  @override
  State<NotificationInboxScreen> createState() =>
      _NotificationInboxScreenState();
}

class _NotificationInboxScreenState extends State<NotificationInboxScreen>
    with WidgetsBindingObserver {
  _InboxFilter _filter = _InboxFilter.all;
  final Set<String> _processing = <String>{};
  bool _loading = true;
  String _account = '';

  NotificationInboxService get _inbox => NotificationInboxService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _account = context.read<AuthService>().user?.username.trim() ?? '';
    _inbox.addListener(_onInboxChanged);
    _activateInbox();
  }

  Future<void> _activateInbox() async {
    if (_account.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    await _inbox.activate(_account);
    if (mounted) setState(() => _loading = false);
  }

  void _onInboxChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _account.isNotEmpty) {
      unawaited(_inbox.activate(_account));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _inbox.removeListener(_onInboxChanged);
    super.dispose();
  }

  List<InboxNotification> _filteredItems(List<InboxNotification> items) {
    switch (_filter) {
      case _InboxFilter.messages:
        return items.where((item) =>
            item.category == InboxNotificationCategory.message).toList();
      case _InboxFilter.calls:
        return items.where((item) =>
            item.category == InboxNotificationCategory.call).toList();
      case _InboxFilter.requests:
        return items.where((item) =>
            item.category == InboxNotificationCategory.request).toList();
      case _InboxFilter.all:
        return items;
    }
  }

  Future<void> _openItem(InboxNotification item) async {
    await _inbox.markRead(item.id);
    if (!mounted) return;
    switch (item.category) {
      case InboxNotificationCategory.message:
        if (item.chatId.isNotEmpty) {
          await NotificationService.openInboxChat(
            item.chatId, context, isGroup: item.isGroup);
        }
        return;
      case InboxNotificationCategory.call:
        Navigator.of(context, rootNavigator: true)
            .popUntil((route) => route.isFirst);
        await Navigator.of(context, rootNavigator: true).push<void>(
          MaterialPageRoute<void>(builder: (_) => const CallsScreen()),
        );
        return;
      case InboxNotificationCategory.request:
        return;
      case InboxNotificationCategory.activity:
        if (item.type == 'group_invite') {
          NotificationService.openSocialInboxNotification('group_invite');
          Navigator.of(context, rootNavigator: true)
              .popUntil((route) => route.isFirst);
        } else if (item.chatId.isNotEmpty) {
          await NotificationService.openInboxChat(
            item.chatId, context, isGroup: item.isGroup);
        }
        return;
      case InboxNotificationCategory.security:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const ActiveSessionsScreen(),
          ),
        );
        return;
    }
  }

  Future<void> _respondToRequest(
    InboxNotification item, {
    required bool accept,
  }) async {
    if (_account.isEmpty || item.username.isEmpty ||
        !_processing.add(item.id)) return;
    setState(() {});
    try {
      final friends = context.read<FriendService>();
      if (accept) {
        await friends.acceptRequest(item.username, _account, item.username);
        await _inbox.markActionHandled(
          item.id, body: 'You are now friends with @${item.username}.');
      } else {
        await friends.declineRequest(item.username);
        await _inbox.markActionHandled(
          item.id, body: 'Friend request declined.');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(accept
              ? 'Could not accept this request. Please try again.'
              : 'Could not decline this request. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _processing.remove(item.id));
    }
  }

  Future<void> _clearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear all notifications?'),
        content: const Text(
          'This removes the notifications from this device’s inbox.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _inbox.clearAll();
  }

  String _relativeTime(DateTime value) {
    final local = value.toLocal();
    final difference = DateTime.now().difference(local);
    if (difference.inSeconds < 45) return 'now';
    if (difference.inMinutes < 60) return '${difference.inMinutes} min';
    if (difference.inHours < 24) return '${difference.inHours} hr';
    if (difference.inDays == 1) return 'Yesterday';
    if (difference.inDays < 7) return '${difference.inDays} days';
    return '${local.day}/${local.month}/${local.year}';
  }

  bool _isToday(DateTime value) {
    final now = DateTime.now();
    final local = value.toLocal();
    return local.year == now.year &&
        local.month == now.month && local.day == now.day;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = _filteredItems(_inbox.items);
    final today = items.where((item) => _isToday(item.createdAt)).toList();
    final earlier = items.where((item) => !_isToday(item.createdAt)).toList();

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Notifications',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1,
                      ),
                    ),
                  ),
                  _roundHeaderButton(
                    context,
                    icon: Icons.done_all_rounded,
                    tooltip: 'Mark all as read',
                    onTap: _inbox.markAllRead,
                  ),
                  const SizedBox(width: 8),
                  _roundHeaderButton(
                    context,
                    icon: Icons.tune_rounded,
                    tooltip: 'Notification settings',
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => const NotificationSettingsScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  _filterChip('All', _InboxFilter.all),
                  _filterChip('Messages', _InboxFilter.messages),
                  _filterChip('Calls', _InboxFilter.calls),
                  _filterChip('Requests', _InboxFilter.requests),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : items.isEmpty
                      ? _emptyState(context)
                      : ListView(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
                          children: [
                            if (today.isNotEmpty) ...[
                              _sectionLabel('TODAY', colors.onSurfaceVariant),
                              const SizedBox(height: 10),
                              for (final item in today) ...[
                                _notificationCard(item),
                                const SizedBox(height: 12),
                              ],
                            ],
                            if (earlier.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              _sectionLabel('EARLIER', colors.onSurfaceVariant),
                              const SizedBox(height: 10),
                              for (final item in earlier) ...[
                                _notificationCard(item),
                                const SizedBox(height: 12),
                              ],
                            ],
                          ],
                        ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: .55)),
                ),
              ),
              child: SizedBox(
                width: double.infinity,
                height: 58,
                child: OutlinedButton.icon(
                  onPressed: _inbox.items.isEmpty ? null : _clearAll,
                  icon: const NovynIcon(Icons.delete_outline_rounded),
                  label: const Text('Clear all'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.primary,
                    backgroundColor: colors.surface,
                    side: BorderSide.none,
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roundHeaderButton(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 46, height: 46,
            child: NovynIcon(icon, color: colors.primary, size: 22),
          ),
        ),
      ),
    );
  }

  Widget _filterChip(String label, _InboxFilter filter) {
    final selected = _filter == filter;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 9),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _filter = filter),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        labelStyle: TextStyle(
          color: selected ? colors.onPrimary : colors.onSurface,
          fontSize: 14, fontWeight: FontWeight.w600),
        backgroundColor: colors.surface,
        selectedColor: colors.primary,
        shape: const StadiumBorder(),
        side: BorderSide.none,
      ),
    );
  }

  Widget _sectionLabel(String title, Color color) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(title, style: TextStyle(
          color: color, fontSize: 13,
          fontWeight: FontWeight.w800, letterSpacing: .7)),
      );

  Widget _notificationCard(InboxNotification item) {
    final colors = Theme.of(context).colorScheme;
    final content = switch (item.category) {
      InboxNotificationCategory.message => _messageContent(item),
      InboxNotificationCategory.call => _callContent(item),
      InboxNotificationCategory.request => _requestContent(item),
      InboxNotificationCategory.activity => _activityContent(item),
      InboxNotificationCategory.security => _securityContent(item),
    };

    return Dismissible(
      key: ValueKey(item.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        decoration: BoxDecoration(
          color: colors.error, borderRadius: BorderRadius.circular(24)),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            NovynIcon(Icons.delete_outline_rounded, color: Colors.white, size: 24),
            SizedBox(height: 3),
            Text('Clear', style: TextStyle(
              color: Colors.white, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
      onDismissed: (_) => _inbox.clear(item.id),
      child: Material(
        color: colors.surface,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () => _openItem(item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 15, 14, 15),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _leading(item),
                const SizedBox(width: 14),
                Expanded(child: content),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(_relativeTime(item.createdAt), style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12, fontWeight: FontWeight.w500)),
                    const SizedBox(height: 12),
                    if (!item.isRead)
                      Container(width: 9, height: 9, decoration: BoxDecoration(
                        color: colors.primary, shape: BoxShape.circle)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _leading(InboxNotification item) {
    switch (item.category) {
      case InboxNotificationCategory.message:
      case InboxNotificationCategory.request:
        final initials = item.title.trim().isEmpty
            ? '?'
            : item.title.trim().split(RegExp(r'\s+')).take(2)
                .map((part) => part.isNotEmpty ? part[0] : '')
                .join().toUpperCase();
        return CircleAvatar(
          radius: 27,
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,
          child: Text(initials, style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontSize: 16, fontWeight: FontWeight.w700)),
        );
      case InboxNotificationCategory.call:
        return _iconAvatar(Icons.call_missed_rounded,
            Theme.of(context).colorScheme.error);
      case InboxNotificationCategory.activity:
        return _iconAvatar(Icons.groups_rounded,
            Theme.of(context).colorScheme.primary);
      case InboxNotificationCategory.security:
        return _iconAvatar(Icons.verified_user_outlined, Colors.green.shade700);
    }
  }

  Widget _iconAvatar(IconData icon, Color color) => CircleAvatar(
        radius: 27,
        backgroundColor: color.withValues(alpha: .12),
        child: NovynIcon(icon, color: color, size: 25),
      );

  Widget _messageContent(InboxNotification item) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(children: [
            TextSpan(text: item.title,
                style: const TextStyle(fontWeight: FontWeight.w800)),
            const TextSpan(text: ' sent you a message'),
          ]), style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 5),
          Text(item.body, maxLines: 3, overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.35)),
        ],
      );

  Widget _callContent(InboxNotification item) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(children: [
            TextSpan(text: item.title,
                style: const TextStyle(fontWeight: FontWeight.w800)),
            TextSpan(text: ' – ${item.body}'),
          ]), style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 5),
          Text('${item.type == 'missed_video_call' ? 'Video' : 'Voice'} call · ${TimeOfDay.fromDateTime(item.createdAt.toLocal()).format(context)}',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      );

  Widget _requestContent(InboxNotification item) {
    final handled = item.actionHandled;
    final busy = _processing.contains(item.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(TextSpan(children: [
          TextSpan(text: item.title,
              style: const TextStyle(fontWeight: FontWeight.w800)),
          TextSpan(text: item.type == 'friend_request'
              ? ' sent you a friend request'
              : item.type == 'friend_request_accepted'
                  ? ' accepted your friend request'
                  : ' declined your friend request'),
        ]), style: Theme.of(context).textTheme.bodyLarge),
        if (item.type == 'friend_request' && !handled) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 9, runSpacing: 8, children: [
            FilledButton(
              onPressed: busy ? null : () => _respondToRequest(item, accept: true),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15))),
              child: busy
                  ? const SizedBox(width: 17, height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Accept'),
            ),
            OutlinedButton(
              onPressed: busy ? null : () => _respondToRequest(item, accept: false),
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.primary,
                backgroundColor: Theme.of(context).colorScheme.primaryContainer
                    .withValues(alpha: .5),
                side: BorderSide.none,
                padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15))),
              child: const Text('Decline'),
            ),
          ]),
        ] else ...[
          const SizedBox(height: 5),
          Text(item.body, style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ],
    );
  }

  Widget _activityContent(InboxNotification item) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 5),
          Text(item.body, style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      );

  Widget _securityContent(InboxNotification item) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 5),
          Text(item.body, style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      );

  Widget _emptyState(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = switch (_filter) {
      _InboxFilter.messages => 'No messages yet',
      _InboxFilter.calls => 'No call notifications',
      _InboxFilter.requests => 'No friend requests',
      _InboxFilter.all => 'You’re all caught up',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          NovynIcon(Icons.notifications_none_rounded, size: 54,
              color: colors.onSurfaceVariant.withValues(alpha: .65)),
          const SizedBox(height: 14),
          Text(label, style: TextStyle(
            color: colors.onSurface, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('New activity from your Novyn contacts will appear here.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.onSurfaceVariant, height: 1.4)),
        ]),
      ),
    );
  }
}
