import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../models/user_model.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/novyn_toast.dart';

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
  final bool chatProtected;
  final Future<Map<String, dynamic>> Function()? loadBuddyStats;
  final bool initiallyDisappearingMessages;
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
    this.chatProtected = false,
    this.loadBuddyStats,
    this.initiallyDisappearingMessages = false,
    this.onDisappearingMessagesChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final online = user.isOnline;
    final mutedText = scheme.onSurfaceVariant;
    final isDark = theme.brightness == Brightness.dark;
    final pageBackground = isDark ? scheme.surface : const Color(0xFFF7F4FD);
    var isMuted = initiallyMuted;
    var isDisappearing = initiallyDisappearingMessages;

    return Scaffold(
      backgroundColor: pageBackground,
      appBar: AppBar(
        backgroundColor: pageBackground,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Back to chat',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        toolbarHeight: 68,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Profile info',
              style: TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w700, fontSize: 18),
            ),
            Text(
              '@${user.username}',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        centerTitle: false,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
        children: [
          Container(
            clipBehavior: Clip.antiAlias,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
            decoration: BoxDecoration(
              color: isDark ? scheme.surfaceContainerLow : Colors.white,
              borderRadius: BorderRadius.circular(26),
              boxShadow: [
                BoxShadow(
                  color: scheme.primary.withValues(alpha: .08),
                  blurRadius: 26,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              children: [
                SizedBox(
                  height: 140,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        top: 0, left: 0, right: 0,
                        child: Container(
                          height: 100,
                          clipBehavior: Clip.hardEdge,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                const Color(0xFFE9E3FA),
                                Color.lerp(scheme.primaryContainer, const Color(0xFFF2EEFC), .35)!,
                              ],
                            ),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(27)),
                          ),
                          child: CustomPaint(
                            painter: _ProfileCoverRingsPainter(
                              color: scheme.primary.withValues(alpha: .12),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 43, left: 0, right: 0,
                        child: Center(
                          child: Stack(
                            alignment: Alignment.bottomRight,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isDark ? scheme.surfaceContainerLow : Colors.white,
                                  border: Border.all(color: scheme.surface.withValues(alpha: .95), width: 2),
                                  boxShadow: [
                                    BoxShadow(color: scheme.shadow.withValues(alpha: .16), blurRadius: 18, offset: const Offset(0, 7)),
                                  ],
                                ),
                                child: Hero(
                                  tag: 'avatar_${user.uid}',
                                  child: UserAvatar(
                                    name: user.name, photoUrl: user.photoUrl, radius: 44,
                                    showOnlineIndicator: false, isOnline: online, presence: user.status,
                                  ),
                                ),
                              ),
                              Container(
                                width: 24, height: 24,
                                decoration: BoxDecoration(
                                  color: online ? const Color(0xFF10B981) : mutedText,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: isDark ? scheme.surfaceContainerLow : Colors.white, width: 3),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Column(children: [
                Text(
                  user.name,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 23,
                    letterSpacing: -.45,
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: '@${user.username}'));
                    if (context.mounted) {
                      NovynToast.show(context, 'Username copied');
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: scheme.surface.withValues(alpha: .72),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: scheme.outlineVariant.withValues(alpha: .55)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.alternate_email_rounded, size: 15, color: scheme.primary),
                        const SizedBox(width: 5),
                        Text(
                          user.username,
                          style: TextStyle(fontFamily: 'PlusJakartaSans', color: scheme.primary, fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 7),
                        Icon(Icons.copy_rounded, size: 12, color: scheme.onSurfaceVariant),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                Text(
                  user.bio.trim().isEmpty ? 'No bio added yet.' : user.bio,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 13, height: 1.35, fontStyle: user.bio.trim().isEmpty ? FontStyle.italic : FontStyle.normal, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: (online ? const Color(0xFF10B981) : mutedText).withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Container(width: 7, height: 7, decoration: BoxDecoration(color: online ? const Color(0xFF10B981) : mutedText, shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        Text(online ? 'Online now' : (user.status.isNotEmpty ? user.status : 'Offline'),
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: online ? const Color(0xFF059669) : mutedText)),
                      ]),
                    ),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.calendar_today_outlined, size: 15, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Text('Joined Novyn ${_date(user.createdAt)}',
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500)),
                    ]),
                  ],
                ),
                if (onVoiceCall != null || onVideoCall != null) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (onVoiceCall != null)
                        Expanded(child: _ActionButton(icon: Icons.call_rounded, label: 'Audio call', onTap: onVoiceCall!, primary: true)),
                      if (onVoiceCall != null && onVideoCall != null) const SizedBox(width: 10),
                      if (onVideoCall != null)
                        Expanded(child: _ActionButton(icon: Icons.videocam_rounded, label: 'Video call', onTap: onVideoCall!)),
                    ],
                  ),
                ],
                ]),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            decoration: BoxDecoration(
              color: isDark ? scheme.surfaceContainerLow : Colors.white,
              borderRadius: BorderRadius.circular(22),
              boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: .05), blurRadius: 18, offset: const Offset(0, 6))],
            ),
            child: Row(children: [
              Expanded(child: _CompactFeature(icon: Icons.image_outlined, title: 'Media', subtitle: 'Shared', tint: const Color(0xFFE0F0FF), accent: const Color(0xFF2563A7), onTap: onSharedMedia)),
              Expanded(child: _CompactFeature(icon: Icons.push_pin_outlined, title: 'Pinned', subtitle: 'Saved', tint: const Color(0xFFFFF0D2), accent: const Color(0xFF9A5B00), onTap: onPinnedMessages)),
              Expanded(child: _CompactFeature(icon: Icons.palette_outlined, title: 'Themes', subtitle: 'Default', tint: const Color(0xFFFCE3EF), accent: const Color(0xFFB42368), onTap: onWallpaper)),
              Expanded(child: _CompactFeature(icon: Icons.qr_code_2_rounded, title: 'QR code', subtitle: 'Share', tint: const Color(0xFFE9E4FF), accent: const Color(0xFF5B4AE6), onTap: () => _showContactQr(context))),
            ]),
          ),
          const SizedBox(height: 22),
          if (loadBuddyStats != null) ...[
            const _SectionHeading(title: 'BUDDY SYSTEM', color: Color(0xFF6554D9)),
            _BuddySystemCard(loadStats: loadBuddyStats!),
            const SizedBox(height: 22),
          ],
 _SectionHeading(title: 'BUDDY SYSTEM', color: Color(0xFF6554D9)),
            _BuddySystemCard(loadStats: loadBuddyStats!),
            const SizedBox(height: 22),
          ],
          const SizedBox(height: 26),
          const _SectionHeading(title: 'CHAT SETTINGS', color: Color(0xFF6554D9)),
          _SettingsCard(children: [
            if (onMute != null)
              StatefulBuilder(
                builder: (context, refreshMute) {
                  void toggleMute() {
                    refreshMute(() => isMuted = !isMuted);
                    onMute!();
                  }
                  return _SettingsTile(
                    icon: isMuted ? Icons.notifications_off_rounded : Icons.notifications_active_outlined,
                    title: 'Mute notifications',
                    subtitle: isMuted ? 'Notifications are muted for this contact' : 'Silence alerts from this contact',
                    tint: const Color(0xFFFFF0D9), accent: const Color(0xFFB87512),
                    trailing: Switch.adaptive(value: isMuted, onChanged: (_) => toggleMute()),
                    onTap: toggleMute,
                  );
                },
              ),
            StatefulBuilder(
              builder: (context, refreshDisappearing) {
                Future<void> chooseDisappearing() async {
                  final enabled = await showModalBottomSheet<bool>(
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
                          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.timer_off_outlined), title: const Text('Off'), onTap: () => Navigator.pop(sheetContext, false)),
                          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.timer_outlined), title: const Text('24 hours'), onTap: () => Navigator.pop(sheetContext, true)),
                        ]),
                      ),
                    ),
                  );
                  if (enabled == null || onDisappearingMessagesChanged == null) return;
                  try {
                    final result = await onDisappearingMessagesChanged!(enabled);
                    if (!context.mounted) return;
                    if (result['ok'] == true) {
                      refreshDisappearing(() => isDisappearing = enabled);
                    } else {
                      NovynToast.show(context, result['message']?.toString() ?? 'Could not update disappearing messages.');
                    }
                  } catch (_) {
                    if (context.mounted) NovynToast.show(context, 'Could not update disappearing messages.');
                  }
                }
                return _SettingsTile(
                  icon: Icons.timer_outlined,
                  title: 'Disappearing messages',
                  subtitle: isDisappearing ? '24 hours' : 'Off',
                  tint: const Color(0xFFEAE5FF),
                  accent: const Color(0xFF6554D9),
                  onTap: chooseDisappearing,
                );
              },
            ),
            const _SettingsDivider(),
            StatefulBuilder(
              builder: (context, refreshDisappearing) {
                Future<void> chooseDisappearing() async {
                  final enabled = await showModalBottomSheet<bool>(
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
                          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.timer_off_outlined), title: const Text('Off'), onTap: () => Navigator.pop(sheetContext, false)),
                          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.timer_outlined), title: const Text('24 hours'), onTap: () => Navigator.pop(sheetContext, true)),
                        ]),
                      ),
                    ),
                  );
                  if (enabled == null || onDisappearingMessagesChanged == null) return;
                  try {
                    final result = await onDisappearingMessagesChanged!(enabled);
                    if (!context.mounted) return;
                    if (result['ok'] == true) {
                      refreshDisappearing(() => isDisappearing = enabled);
                    } else {
                      NovynToast.show(context, result['message']?.toString() ?? 'Could not update disappearing messages.');
                    }
                  } catch (_) {
                    if (context.mounted) NovynToast.show(context, 'Could not update disappearing messages.');
                  }
                }
                return _SettingsTile(
                  icon: Icons.timer_outlined,
                  title: 'Disappearing messages',
                  subtitle: isDisappearing ? '24 hours' : 'Off',
                  tint: const Color(0xFFEAE5FF),
                  accent: const Color(0xFF6554D9),
                  onTap: chooseDisappearing,
                );
              },
            ),
            const _SettingsDivider(),
            if (onMute != null && onExportChat != null)
              const _SettingsDivider(),
            if (onExportChat != null)
              _SettingsTile(icon: Icons.ios_share_rounded, title: 'Export chat',
                subtitle: chatProtected
                    ? 'Only your messages will be included'
                    : 'Export as HTML or text file',
                tint: const Color(0xFFE0F4ED), accent: const Color(0xFF168B61),
                onTap: onExportChat!),
          ]),
          const SizedBox(height: 26),
          const _SectionHeading(title: 'DANGER ZONE', color: Color(0xFFC52D25)),
          _SettingsCard(danger: true, children: [
            if (onBlock != null)
              _SettingsTile(icon: initiallyBlocked ? Icons.lock_open_rounded : Icons.block_rounded,
                title: initiallyBlocked ? 'Unblock contact' : 'Block contact',
                subtitle: initiallyBlocked ? 'Allow this contact to reach you' : 'Stop messages and calls from this contact',
                tint: const Color(0xFFFCE8E8), accent: const Color(0xFFC52D25), danger: true,
                onTap: () => _confirmContactAction(
                  context,
                  initiallyBlocked ? 'Unblock ${user.name}?' : 'Block ${user.name}?',
                  initiallyBlocked
                      ? 'This contact will be able to message and call you again.'
                      : 'This contact will no longer be able to message or call you.',
                  initiallyBlocked ? 'Unblock' : 'Block',
                  onBlock!,
                )),
            if (onBlock != null && onClearChat != null) const _SettingsDivider(danger: true),
            if (onClearChat != null)
              _SettingsTile(icon: Icons.delete_outline_rounded, title: 'Clear chat history',
                subtitle: 'Remove messages from this conversation',
                tint: const Color(0xFFFCE8E8), accent: const Color(0xFFC52D25), danger: true,
                onTap: () => _confirmContactAction(context, 'Clear chat history?', 'This clears the conversation with ${user.name} from this device and cannot be undone.', 'Clear chat', onClearChat!)),
            if ((onBlock != null || onClearChat != null) && onRemoveFriend != null) const _SettingsDivider(danger: true),
            if (onRemoveFriend != null)
              _SettingsTile(icon: Icons.person_remove_alt_1_rounded, title: 'Remove contact',
                subtitle: 'Remove this person from your friends',
                tint: const Color(0xFFFCE8E8), accent: const Color(0xFFC52D25), danger: true,
                onTap: () => _confirmContactAction(context, 'Remove contact?', 'You will need to send a new friend request to chat again.', 'Remove', onRemoveFriend!)),
          ]),

        ],
      ),
    );
  }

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
      icon: Icon(icon, size: 18),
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
            Container(width: 44, height: 44, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(15)), child: Icon(icon, color: accent, size: 23)),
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
        Container(width: 46, height: 46, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(15)), child: Icon(icon, color: accent, size: 25)),
        const SizedBox(width: 13),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: danger ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.onSurface)),
          const SizedBox(height: 4),
          Text(subtitle, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.25)),
        ])),
        trailing ?? Icon(Icons.chevron_right_rounded, color: Theme.of(context).colorScheme.onSurfaceVariant, size: 22),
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
        Container(width: 42, height: 42, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(14)), child: Icon(icon, color: accent, size: 22)),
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
        final progress = ((stats['progress'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0);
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
              Container(width: 31, height: 31, decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(10)), child: Icon(icon, size: 18, color: accent)),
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
              child: Icon(unlocked ? icon : Icons.lock_outline_rounded, size: 20, color: unlocked ? const Color(0xFF8C5A00) : scheme.onSurfaceVariant),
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
              Container(width: 45, height: 45, decoration: BoxDecoration(color: const Color(0xFFFCE3EE), borderRadius: BorderRadius.circular(15)), child: const Icon(Icons.favorite_border_rounded, color: Color(0xFFC12B6F), size: 24)),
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
                Icon(Icons.people_alt_outlined, color: scheme.primary, size: 19),
                const SizedBox(width: 8),
                Text((stats['mutualFriends'] as num?)?.toInt().toString() ?? '0' + ' mutual friends', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface)),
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
