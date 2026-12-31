import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../models/user_model.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/novyn_toast.dart';
import '../../theme/novyn_theme.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class ProfileInfoScreen extends StatelessWidget {
  final UserModel user;
  final VoidCallback? onVoiceCall;
  final VoidCallback? onVideoCall;
  final VoidCallback? onSharedMedia;
  final VoidCallback? onPinnedMessages;
  final VoidCallback? onWallpaper;
  final bool initiallyBlocked;
  final bool initiallyMuted;
  final VoidCallback? onMute;
  final VoidCallback? onBlock;
  final VoidCallback? onClearChat;
  final VoidCallback? onRemoveFriend;
  final VoidCallback? onExportChat;
  final Future<Map<String, dynamic>> Function()? loadBuddyStats;
  final Future<Map<String, dynamic>> Function(bool enabled)? onDisappearingMessagesChanged;

  const ProfileInfoScreen({
    super.key,
    required this.user,
    this.onVoiceCall,
    this.onVideoCall,
    this.onSharedMedia,
    this.onPinnedMessages,
    this.onWallpaper,
    this.initiallyBlocked = false,
    this.initiallyMuted = false,
    this.onMute,
    this.onBlock,
    this.onClearChat,
    this.onRemoveFriend,
    this.onExportChat,
    this.loadBuddyStats,
    this.onDisappearingMessagesChanged,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final online = user.isOnline;
    final bg = dark ? scheme.surface : const Color(0xFFF3F1FC);
    final card = dark ? scheme.surfaceContainerLow : Colors.white;
    final accent = const Color(0xFF5B4BDB);
    final danger = const Color(0xFFB7193B);
    final muted = scheme.onSurfaceVariant;
    var isMuted = initiallyMuted;

    Widget action(IconData icon, String label, VoidCallback? onTap, {bool primary = false}) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: Container(
            height: 82,
            decoration: BoxDecoration(
              color: primary ? accent : card,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              NovynIcon(icon, size: 24, color: primary ? Colors.white : accent),
              const SizedBox(height: 8),
              Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: primary ? Colors.white : accent)),
            ]),
          ),
        ),
      );
    }

    Widget sectionCard(List<Widget> children) => Container(
      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(27)),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );

    Widget rowTile(IconData icon, String label, {String? value, VoidCallback? onTap, bool isDanger = false}) {
      final color = isDanger ? danger : accent;
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(children: [
            NovynIcon(icon, size: 23, color: color),
            const SizedBox(width: 18),
            Expanded(child: Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: isDanger ? danger : scheme.onSurface))),
            if (value != null) Text(value, style: TextStyle(fontSize: 13, color: muted)),
            const SizedBox(width: 5),
            NovynIcon(Icons.chevron_right_rounded, size: 18, color: muted),
          ]),
        ),
      );
    }

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              _roundProfileButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.pop(context)),
              _roundProfileButton(icon: Icons.qr_code_2_rounded, onTap: () => _showContactQr(context)),
            ]),
            const SizedBox(height: 22),
            Row(children: [
              UserAvatar(name: user.name, photoUrl: user.photoUrl, radius: 42, showOnlineIndicator: false, isOnline: online, presence: user.status),
              const SizedBox(width: 16),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(user.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 23, fontWeight: FontWeight.w800, color: scheme.onSurface)),
                const SizedBox(height: 2),
                Text('@${user.username}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: accent)),
                const SizedBox(height: 4),
                Text('${online ? 'Online' : 'Offline'} · Joined ${user.createdAt.isAfter(DateTime(2000)) ? _date(user.createdAt) : 'Novyn'}', style: TextStyle(fontSize: 12, color: muted)),
              ])),
            ]),
            const SizedBox(height: 20),
            Row(children: [
              action(Icons.chat_bubble_outline_rounded, 'Message', () => Navigator.pop(context), primary: true),
              const SizedBox(width: 10),
              action(Icons.call_outlined, 'Audio', onVoiceCall),
              const SizedBox(width: 10),
              action(Icons.videocam_outlined, 'Video', onVideoCall),
              const SizedBox(width: 10),
              action(Icons.notifications_off_outlined, 'Mute', onMute),
            ]),
            const SizedBox(height: 16),
            if (loadBuddyStats != null) ...[
              _BuddySystemCard(loadStats: loadBuddyStats!),
              const SizedBox(height: 16),
            ],
            sectionCard([
              Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 10), child: Align(alignment: Alignment.centerLeft, child: Text('Milestones', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: scheme.onSurface)))),
              Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Wrap(spacing: 8, runSpacing: 8, children: [
                _milestoneChip('First chat', Icons.lock_outline_rounded, muted),
                _milestoneChip('100 messages', Icons.lock_outline_rounded, muted),
                _milestoneChip('7-day streak', Icons.lock_outline_rounded, muted),
                _milestoneChip('30 days', Icons.lock_outline_rounded, muted),
                SizedBox(width: double.infinity, child: Text('0 mutual friends', style: TextStyle(fontSize: 12, color: muted))),
              ])),
            ]),
            const SizedBox(height: 16),
            sectionCard([
              Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 12), child: Row(children: [
                Expanded(child: Text('Shared media', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: scheme.onSurface))),
                InkWell(onTap: onSharedMedia, child: Text('See all', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: accent))),
              ])),
              Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Row(children: List.generate(4, (index) => Expanded(child: Padding(
                padding: EdgeInsets.only(right: index == 3 ? 0 : 8),
                child: AspectRatio(aspectRatio: 1, child: Container(
                  decoration: BoxDecoration(color: accent.withValues(alpha: .13), borderRadius: BorderRadius.circular(18)),
                  child: Center(child: Text('Photo', style: TextStyle(fontSize: 11, color: muted))),
                )),
              ))))),
            ]),
            const SizedBox(height: 16),
            sectionCard([
              rowTile(Icons.push_pin_outlined, 'Pinned messages', onTap: onPinnedMessages),
              rowTile(Icons.palette_outlined, 'Chat theme', value: 'Default', onTap: onWallpaper),
              StatefulBuilder(builder: (context, refresh) => InkWell(
                onTap: onMute == null ? null : () { refresh(() => isMuted = !isMuted); onMute!(); },
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18), child: Row(children: [
                  NovynIcon(isMuted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, size: 23, color: accent),
                  const SizedBox(width: 18),
                  Expanded(child: Text('Mute notifications', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface))),
                  Switch.adaptive(value: isMuted, onChanged: onMute == null ? null : (_) { refresh(() => isMuted = !isMuted); onMute!(); }),
                ])),
              )),
              _DisappearingMessagesTile(loadStats: loadBuddyStats, onChanged: onDisappearingMessagesChanged),
              rowTile(Icons.ios_share_outlined, 'Export chat', onTap: onExportChat),
            ]),
            const SizedBox(height: 16),
            sectionCard([
              if (onClearChat != null) rowTile(Icons.delete_outline_rounded, 'Clear chat history', isDanger: true, onTap: () => _confirmContactAction(context, 'Clear chat history?', 'This clears the conversation with ${user.name} from this device and cannot be undone.', 'Clear chat', onClearChat!)),
              if (onRemoveFriend != null) rowTile(Icons.person_remove_alt_1_rounded, 'Remove contact', isDanger: true, onTap: () => _confirmContactAction(context, 'Remove contact?', 'You will need to send a new friend request to chat again.', 'Remove', onRemoveFriend!)),
              if (onBlock != null) rowTile(initiallyBlocked ? Icons.lock_open_rounded : Icons.block_rounded, initiallyBlocked ? 'Unblock contact' : 'Block contact', isDanger: true, onTap: () => _confirmContactAction(context, initiallyBlocked ? 'Unblock ${user.name}?' : 'Block ${user.name}?', initiallyBlocked ? 'This contact will be able to message and call you again.' : 'This contact will no longer be able to message or call you.', initiallyBlocked ? 'Unblock' : 'Block', onBlock!)),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _roundProfileButton({required IconData icon, required VoidCallback onTap}) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(18), child: SizedBox(width: 54, height: 54, child: Center(child: NovynIcon(icon, size: 20, color: const Color(0xFF5B4BDB))))),
  );

  Widget _milestoneChip(String label, IconData icon, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(color: const Color(0xFFF3F1FC), borderRadius: BorderRadius.circular(22)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [NovynIcon(icon, size: 14, color: color), const SizedBox(width: 7), Text(label, style: TextStyle(fontSize: 11, color: color))]),
  );

  void _showContactQr(BuildContext context) {
    final profileUrl = Uri(
      scheme: 'novyn',
      host: 'user',
      pathSegments: [user.username.trim()],
    ).toString();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Contact QR code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(data: profileUrl, size: 220, backgroundColor: Colors.white),
            const SizedBox(height: 12),
            Text('@${user.username}', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 5),
            const Text('Scan to identify this Novyn account', textAlign: TextAlign.center),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: profileUrl));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            child: const Text('Copy profile link'),
          ),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _confirmContactAction(BuildContext context, String title, String message, String action, VoidCallback callback) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            child: Text(action),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) callback();
  }

  static String _date(DateTime value) => '${value.day.toString().padLeft(2, '0')} ${_month(value.month)} ${value.year}';
  static String _month(int month) => const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][month - 1];
}

class _SectionTitle extends StatelessWidget {
  final String title;
  const _SectionTitle({required this.title});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 9),
    child: Text(title, style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 11, letterSpacing: 1.15, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurfaceVariant)),
  );
}

class _InfoCard extends StatelessWidget {
  final Widget child;
  const _InfoCard({required this.child});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Theme.of(context).brightness == Brightness.dark ? Theme.of(context).colorScheme.surfaceContainerLow : Colors.white,
      borderRadius: BorderRadius.circular(22),
    ),
    child: child,
  );
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;
  const _ActionButton({required this.icon, required this.label, required this.onTap, this.primary = false});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton.tonalIcon(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: primary ? scheme.primary : scheme.primary.withValues(alpha: .12),
        foregroundColor: primary ? scheme.onPrimary : scheme.primary,
        padding: const EdgeInsets.symmetric(vertical: 12),
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      icon: NovynIcon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

class _FeatureTile extends StatelessWidget {
  final IconData icon; final String title; final String subtitle;
  final Color tint; final Color accent; final VoidCallback onTap;
  const _FeatureTile({required this.icon, required this.title, required this.subtitle, required this.tint, required this.accent, required this.onTap});
  @override Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap, borderRadius: BorderRadius.circular(22),
      child: Container(
        constraints: const BoxConstraints(minHeight: 126),
        padding: const EdgeInsets.fromLTRB(14, 13, 12, 12),
        decoration: BoxDecoration(
          color: theme.brightness == Brightness.dark ? theme.colorScheme.surfaceContainerLow : Colors.white,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(width: 44, height: 44, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(15)), child: NovynIcon(icon, color: accent, size: 23)),
            const SizedBox(height: 9),
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
            const SizedBox(height: 3),
            Text(subtitle, maxLines: 2, textAlign: TextAlign.left, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, height: 1.25, color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String title; final Color color;
  const _SectionHeading({required this.title, required this.color});
  @override Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
    child: Text(title, style: TextStyle(fontSize: 12, letterSpacing: 1.15, fontWeight: FontWeight.w700, color: color)),
  );
}

class _SettingsCard extends StatelessWidget {
  final List<Widget> children; final bool danger;
  const _SettingsCard({required this.children, this.danger = false});
  @override Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark ? scheme.surfaceContainerLow : Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: danger ? Border.all(color: scheme.error.withValues(alpha: .16)) : null,
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  final bool danger; const _SettingsDivider({this.danger = false});
  @override Widget build(BuildContext context) => Divider(height: 1, thickness: 1, indent: 76, color: danger ? Theme.of(context).colorScheme.error.withValues(alpha: .18) : Theme.of(context).colorScheme.outlineVariant.withValues(alpha: .55));
}

class _SettingsTile extends StatelessWidget {
  final IconData icon; final String title; final String subtitle;
  final Color tint; final Color accent; final Widget? trailing;
  final VoidCallback onTap; final bool danger;
  const _SettingsTile({required this.icon, required this.title, required this.subtitle, required this.tint, required this.accent, required this.onTap, this.trailing, this.danger = false});
  @override Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(children: [
        Container(width: 46, height: 46, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(15)), child: NovynIcon(icon, color: accent, size: 25)),
        const SizedBox(width: 13),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: danger ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.onSurface)),
          const SizedBox(height: 4),
          Text(subtitle, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.25)),
        ])),
        trailing ?? NovynIcon(Icons.chevron_right_rounded, color: Theme.of(context).colorScheme.onSurfaceVariant, size: 22),
      ]),
    ),
  );
}

class _ProfileCoverRingsPainter extends CustomPainter {
  const _ProfileCoverRingsPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * .2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final maxRadius = size.width * .56;
    for (var index = 1; index <= 5; index++) {
      canvas.drawCircle(center, maxRadius * index / 5, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ProfileCoverRingsPainter oldDelegate) =>
      oldDelegate.color != color;
}


class _DisappearingMessagesTile extends StatefulWidget {
  const _DisappearingMessagesTile({required this.loadStats, required this.onChanged});
  final Future<Map<String, dynamic>> Function()? loadStats;
  final Future<Map<String, dynamic>> Function(bool enabled)? onChanged;

  @override
  State<_DisappearingMessagesTile> createState() => _DisappearingMessagesTileState();
}

class _DisappearingMessagesTileState extends State<_DisappearingMessagesTile> {
  bool _enabled = false;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await widget.loadStats?.call();
      final stats = result?['stats'];
      if (!mounted) return;
      setState(() {
        _enabled = stats is Map && stats['disappearingEnabled'] == true;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _choose() async {
    if (_saving || widget.onChanged == null) return;
    final next = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: NovynTheme.cardBg(context),
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Disappearing messages', style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('New messages disappear 24 hours after they are sent.', style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 10),
            ListTile(contentPadding: EdgeInsets.zero, leading: const NovynIcon(Icons.timer_off_outlined), title: const Text('Off'), onTap: () => Navigator.pop(sheetContext, false)),
            ListTile(contentPadding: EdgeInsets.zero, leading: const NovynIcon(Icons.timer_outlined), title: const Text('24 hours'), onTap: () => Navigator.pop(sheetContext, true)),
          ]),
        ),
      ),
    );
    if (next == null || !mounted) return;
    setState(() => _saving = true);
    try {
      final result = await widget.onChanged!(next);
      if (!mounted) return;
      if (result['ok'] == true) {
        setState(() => _enabled = next);
      } else {
        NovynToast.show(context, result['message']?.toString() ?? 'Could not update disappearing messages.');
      }
    } catch (_) {
      if (mounted) NovynToast.show(context, 'Could not update disappearing messages.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _SettingsTile(
    icon: Icons.timer_outlined,
    title: 'Disappearing messages',
    subtitle: _loading ? 'Loading…' : _saving ? 'Updating…' : _enabled ? '24 hours' : 'Off',
    tint: const Color(0xFFEAE5FF),
    accent: const Color(0xFF6554D9),
    onTap: _choose,
  );
}

class _CompactFeature extends StatelessWidget {
  const _CompactFeature({required this.icon, required this.title, required this.subtitle, required this.tint, required this.accent, required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final Color tint;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(16),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      child: Column(children: [
        Container(width: 42, height: 42, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(14)), child: NovynIcon(icon, color: accent, size: 22)),
        const SizedBox(height: 7),
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface)),
        const SizedBox(height: 2),
        Text(subtitle, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
    ),
  );
}

class _BuddySystemCard extends StatelessWidget {
  const _BuddySystemCard({required this.loadStats});
  final Future<Map<String, dynamic>> Function() loadStats;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FutureBuilder<Map<String, dynamic>>(
      future: loadStats(),
      builder: (context, snapshot) {
        final response = snapshot.data ?? const <String, dynamic>{};
        final raw = response['stats'];
        final stats = raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
        final days = (stats['daysOfFriendship'] as num?)?.toInt() ?? 0;
        final level = (stats['level'] as num?)?.toInt() ?? 1;
        final progress = ((stats['progress'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0).toDouble();
        final remaining = (stats['daysToBestBuddies'] as num?)?.toInt() ?? (30 - days).clamp(0, 30);
        final streak = (stats['dayStreak'] as num?)?.toInt() ?? 0;
        final messages = (stats['messageCount'] as num?)?.toInt() ?? 0;
        final reels = (stats['reelsShared'] as num?)?.toInt() ?? 0;
        final milestones = stats['milestones'] is Map ? Map<String, dynamic>.from(stats['milestones'] as Map) : const <String, dynamic>{};
        final connected = response['ok'] == true;

        Widget statBox(IconData icon, String value, String label, Color tint, Color accent) => Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(9, 9, 7, 9),
            decoration: BoxDecoration(color: scheme.primary.withValues(alpha: dark ? .10 : .055), borderRadius: BorderRadius.circular(17)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(width: 31, height: 31, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(10)), child: NovynIcon(icon, size: 18, color: accent)),
              const SizedBox(height: 6),
              Text(value, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: scheme.onSurface)),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
            ]),
          ),
        );
        Widget milestone(IconData icon, String label, bool unlocked) => Expanded(
          child: Column(children: [
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(
                color: unlocked ? const Color(0xFFFFE8AA) : scheme.primary.withValues(alpha: .08),
                shape: BoxShape.circle,
                border: unlocked ? null : Border.all(color: scheme.onSurfaceVariant.withValues(alpha: .35), width: 1.5),
              ),
              child: NovynIcon(unlocked ? icon : Icons.lock_outline_rounded, size: 20, color: unlocked ? const Color(0xFF8C5A00) : scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 5),
            Text(label, textAlign: TextAlign.center, maxLines: 2, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
          ]),
        );

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: dark ? scheme.surfaceContainerLow : Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: .055), blurRadius: 20, offset: const Offset(0, 7))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 45, height: 45, decoration: BoxDecoration(color: const Color(0xFFFCE3EE), borderRadius: BorderRadius.circular(15)), child: const NovynIcon(Icons.favorite_border_rounded, color: Color(0xFFC12B6F), size: 24)),
              const SizedBox(width: 11),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Buddy bond', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: scheme.onSurface)),
                Text(connected ? 'Friends since ' + _buddyDate(stats['friendsSince']) : snapshot.connectionState == ConnectionState.waiting ? 'Loading your bond...' : 'Your friendship stats', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
              ])),
              Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7), decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .10), borderRadius: BorderRadius.circular(18)), child: Text('Lv ' + level.toString() + ' · ' + (level >= 3 ? 'Best Buddies' : level == 2 ? 'Buddies' : 'Friends'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: scheme.primary))),
            ]),
            const SizedBox(height: 14),
            if (snapshot.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator(minHeight: 4)
            else if (!connected)
              Text('Buddy details will appear here as your friendship grows.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))
            else ...[
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(days.toString(), style: TextStyle(fontSize: 30, height: 1, fontWeight: FontWeight.w800, color: scheme.onSurface)),
                const SizedBox(width: 7),
                Padding(padding: const EdgeInsets.only(bottom: 3), child: Text('days of friendship', style: TextStyle(fontSize: 13, color: scheme.onSurface))),
              ]),
              const SizedBox(height: 9),
              ClipRRect(borderRadius: BorderRadius.circular(20), child: LinearProgressIndicator(value: progress, minHeight: 8, backgroundColor: scheme.primary.withValues(alpha: .10))),
              const SizedBox(height: 6),
              Text(remaining > 0 ? remaining.toString() + ' more days to reach Best Buddies' : 'Best Buddies unlocked', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
              const SizedBox(height: 14),
              Row(children: [
                statBox(Icons.local_fire_department_rounded, streak.toString(), 'day streak', const Color(0xFFFFE4CC), const Color(0xFFC05A12)),
                const SizedBox(width: 8),
                statBox(Icons.chat_bubble_outline_rounded, messages.toString(), 'messages', const Color(0xFFE0F0FF), const Color(0xFF2563A7)),
                const SizedBox(width: 8),
                statBox(Icons.video_library_outlined, reels.toString(), 'reels shared', const Color(0xFFDDF5E8), const Color(0xFF208652)),
              ]),
              const SizedBox(height: 14),
              Text('MILESTONES', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1, color: scheme.onSurfaceVariant)),
              const SizedBox(height: 9),
              Row(children: [
                milestone(Icons.chat_bubble_outline_rounded, 'First chat', milestones['firstChat'] == true),
                milestone(Icons.star_outline_rounded, '100 messages', milestones['hundredMessages'] == true),
                milestone(Icons.local_fire_department_rounded, '7-day streak', milestones['sevenDayStreak'] == true),
                milestone(Icons.lock_outline_rounded, '30 days', milestones['thirtyDays'] == true),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                SizedBox(
                  width: 52,
                  height: 28,
                  child: Stack(children: [
                    for (var index = 0; index < ((stats['mutualFriendNames'] is List) ? (stats['mutualFriendNames'] as List).length.clamp(0, 3) : 0); index++)
                      Positioned(
                        left: index * 16,
                        child: Container(
                          width: 27,
                          height: 27,
                          decoration: BoxDecoration(
                            color: index.isEven ? const Color(0xFFD8EBFF) : const Color(0xFFD9F5E6),
                            shape: BoxShape.circle,
                            border: Border.all(color: dark ? scheme.surfaceContainerLow : Colors.white, width: 2),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            (stats['mutualFriendNames'] as List)[index].toString().trim().isEmpty
                                ? '?'
                                : (stats['mutualFriendNames'] as List)[index].toString().trim()[0].toUpperCase(),
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF28638E)),
                          ),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(width: 6),
                Text(((stats['mutualFriends'] as num?)?.toInt() ?? 0).toString() + ' mutual friends', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface)),
              ]),
            ],
          ]),
        );
      },
    );
  }

  static String _buddyDate(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return 'recently';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return date.day.toString() + ' ' + months[date.month - 1] + ' ' + date.year.toString();
  }
}
