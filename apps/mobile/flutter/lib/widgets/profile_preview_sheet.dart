import 'package:flutter/material.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/user_model.dart';
import '../services/api_service.dart';
import '../services/socket_service.dart';
import '../widgets/user_avatar.dart';
import 'package:novyn/services/haptic_service.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class ProfilePreviewSheet extends StatefulWidget {
  final UserModel user;
  final VoidCallback? onVoiceCall;
  final VoidCallback? onVideoCall;
  final VoidCallback? onSharedMedia;
  final VoidCallback? onWallpaper;
  final bool showActions;
  final bool discoverStyle;
  final String requestStatus;
  final bool canMessage;
  final String messageUnavailableReason;
  final VoidCallback? onOpenMessage;
  final Future<bool> Function()? onSendFriendRequest;

  const ProfilePreviewSheet({
    super.key,
    required this.user,
    this.onVoiceCall,
    this.onVideoCall,
    this.onSharedMedia,
    this.onWallpaper,
    this.showActions = true,
    this.discoverStyle = false,
    this.requestStatus = 'Available',
    this.canMessage = false,
    this.messageUnavailableReason = '',
    this.onOpenMessage,
    this.onSendFriendRequest,
  });

  @override
  State<ProfilePreviewSheet> createState() => _ProfilePreviewSheetState();
}

class _ProfilePreviewSheetState extends State<ProfilePreviewSheet> {
  bool _muted = false;
  bool _requestSending = false;
  bool _requestSent = false;
  Future<Map<String, dynamic>?>? _discoverProfile;

  @override
  void initState() {
    super.initState();
    if (widget.discoverStyle) {
      _discoverProfile = ApiService.getPublicProfile(widget.user.username);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final socket = context.watch<SocketService>();
    final isBlocked = socket.blockedUsers.any(
      (username) => username.toLowerCase() == user.username.toLowerCase(),
    );
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = Theme.of(context).colorScheme.primary;
    final statusColor = user.isOnline
        ? const Color(0xFF10B981)
        : const Color(0xFF94A3B8);

    if (widget.discoverStyle) {
      return _buildDiscoverPreview(context, user, accent);
    }

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: theme.colorScheme.outlineVariant,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Text(
                  'USER PROFILE',
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    color: theme.colorScheme.outline,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: theme.colorScheme.outlineVariant),
                    ),
                    child: NovynIcon(Icons.close_rounded,
                        size: 18, color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF13141D) : Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: theme.colorScheme.outlineVariant),
              gradient: const RadialGradient(
                center: Alignment(-0.7, -1),
                radius: 1.1,
                colors: [Color(0x406D5DFC), Color(0x006D5DFC)],
              ),
            ),
            child: Row(
              children: [
                UserAvatar(
                  name: user.name,
                  photoUrl: user.photoUrl,
                  radius: 36,
                  showOnlineIndicator: true,
                  isOnline: user.isOnline,
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.name,
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '@${user.username}',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 14,
                          color: accent,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        user.isOnline ? 'Online' : 'Offline',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          if (widget.showActions) ...[
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  _QuickAction(
                    icon: Icons.call_rounded,
                    label: 'Voice\ncall',
                    color: accent,
                    onTap: widget.onVoiceCall ?? () {},
                  ),
                  const SizedBox(width: 10),
                  _QuickAction(
                    icon: Icons.videocam_rounded,
                    label: 'Video\ncall',
                    color: const Color(0xFF0EA5E9),
                    onTap: widget.onVideoCall ?? () {},
                  ),
                  const SizedBox(width: 10),
                  _QuickAction(
                    icon: _muted
                        ? Icons.notifications_off_rounded
                        : Icons.notifications_rounded,
                    label: _muted ? 'Unmute' : 'Mute',
                    color: _muted
                        ? const Color(0xFFF59E0B)
                        : theme.colorScheme.onSurfaceVariant,
                    onTap: () {
                      HapticService.vibrate(NovynHapticType.selection);
                      setState(() => _muted = !_muted);
                    },
                  ),
                  const SizedBox(width: 10),
                  _QuickAction(
                    icon: Icons.block_rounded,
                    label: isBlocked ? 'Unblock' : 'Block',
                    color: const Color(0xFFEF4444),
                    onTap: () => _confirmBlock(context, isBlocked),
                  ),
                ],
              ),
            ),
          ],

          if (widget.onSharedMedia != null || widget.onWallpaper != null) ...[
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                children: [
                  if (widget.onSharedMedia != null)
                    _InfoTile(
                      icon: Icons.perm_media_outlined,
                      label: 'Shared media',
                      onTap: widget.onSharedMedia!,
                    ),
                  if (widget.onWallpaper != null)
                    _InfoTile(
                      icon: Icons.wallpaper_rounded,
                      label: 'Chat themes',
                      onTap: widget.onWallpaper!,
                    ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 20),
          Divider(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              height: 1,
              thickness: 1),

          if (user.bio.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BIO',
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                      color: theme.colorScheme.outline,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    user.bio,
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 14,
                      color: theme.colorScheme.onSurface,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Divider(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                height: 1,
                thickness: 1),
          ],
          
          const SizedBox(height: 32),
        ],
      ),
    );
  }


  Future<void> _sendDiscoverRequest() async {
    final callback = widget.onSendFriendRequest;
    if (callback == null || _requestSending || _requestSent) return;
    setState(() => _requestSending = true);
    var sent = false;
    try {
      sent = await callback();
    } catch (_) {
      sent = false;
    }
    if (!mounted) return;
    setState(() {
      _requestSending = false;
      _requestSent = sent;
    });
  }


  String _mutualInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return parts.length > 1
        ? '${parts.first[0]}${parts[1][0]}'.toUpperCase()
        : parts.first[0].toUpperCase();
  }

  Widget _buildDiscoverMutualFriends(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<Map<String, dynamic>?>(
      future: _discoverProfile,
      builder: (context, snapshot) {
        final profile = snapshot.data;
        final count = (profile?['mutualFriends'] as num?)?.toInt() ?? 0;
        final names = profile?['mutualFriendNames'] is List
            ? (profile!['mutualFriendNames'] as List)
                .map((item) => item.toString())
                .take(2)
                .toList()
            : <String>[];
        if (count <= 0) return const SizedBox.shrink();

        return Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: names.isEmpty ? 0 : 42,
                  height: 27,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (var index = 0; index < names.length; index++)
                        Positioned(
                          left: index * 18,
                          child: CircleAvatar(
                            radius: 13,
                            backgroundColor: index.isEven
                                ? const Color(0xFFD8EBFF)
                                : const Color(0xFFD9F5E6),
                            child: Text(
                              _mutualInitials(names[index]),
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF28638E),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (names.isNotEmpty) const SizedBox(width: 7),
                Text(
                  '$count mutual friends',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _joinedDate(DateTime date) {
    const months = <String>[
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${date.day} ${months[date.month - 1]}';
  }

  Widget _buildDiscoverPreview(
    BuildContext context,
    UserModel user,
    Color accent,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = widget.requestStatus.toLowerCase();
    final isFriend = status == 'friends';
    final isPending = status == 'pending' || status == 'requested' || _requestSent;
    final canSend = !isFriend && !isPending && widget.onSendFriendRequest != null;
    final buttonLabel = _requestSending
        ? 'Sending request...'
        : isFriend
            ? 'Already friends'
            : isPending
                ? 'Request sent'
                : 'Send friend request';

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .88,
      ),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: accent.withValues(alpha: .75), width: 2),
                    ),
                    child: UserAvatar(
                      name: user.name,
                      photoUrl: user.photoUrl,
                      radius: 43,
                      showOnlineIndicator: true,
                      isOnline: user.isOnline,
                      presence: user.status,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.35,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              NovynIcon(Icons.alternate_email_rounded, size: 15, color: accent),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  user.username,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Close profile',
                    onPressed: () => Navigator.pop(context),
                    style: IconButton.styleFrom(
                      shape: const CircleBorder(),
                      side: BorderSide(color: scheme.outlineVariant),
                      backgroundColor: scheme.surface,
                      foregroundColor: scheme.onSurfaceVariant,
                      minimumSize: const Size(42, 42),
                    ),
                    icon: const NovynIcon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  user.bio.trim().isEmpty
                      ? 'This person has not added a bio yet.'
                      : user.bio.trim(),
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.4,
                    fontStyle: user.bio.trim().isEmpty ? FontStyle.italic : FontStyle.normal,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 13),
              _buildDiscoverMutualFriends(context),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    NovynIcon(Icons.calendar_month_outlined, size: 17, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Text(
                      'On Novyn since ${_joinedDate(user.createdAt)}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: accent.withValues(alpha: .12)),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: .8),
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: NovynIcon(Icons.favorite_border_rounded, color: accent, size: 23),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isFriend ? 'Your buddy bond' : 'Start your buddy bond',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: scheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isFriend
                                    ? 'You are connected on Novyn'
                                    : isPending
                                        ? 'Your bond unlocks after the request is accepted'
                                        : 'Unlocks once ${user.name.split(' ').first} accepts',
                                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 13),
                    Row(
                      children: [
                        _ProfileBuddyMilestone(icon: Icons.local_fire_department_outlined, label: 'Streaks'),
                        _ProfileBuddyMilestone(icon: Icons.star_outline_rounded, label: 'Milestones'),
                        _ProfileBuddyMilestone(icon: Icons.favorite_border_rounded, label: 'Buddy level'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 15),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: widget.canMessage && widget.onOpenMessage != null
                          ? () {
                              HapticService.vibrate(NovynHapticType.light);
                              widget.onOpenMessage!.call();
                            }
                          : null,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: widget.canMessage ? accent : scheme.onSurfaceVariant,
                        disabledForegroundColor: scheme.onSurfaceVariant,
                        backgroundColor: scheme.surface,
                        side: BorderSide(
                          color: widget.canMessage
                              ? accent.withValues(alpha: .48)
                              : scheme.outlineVariant,
                        ),
                        minimumSize: const Size.fromHeight(54),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      icon: const NovynIcon(Icons.chat_bubble_outline_rounded, size: 18),
                      label: const Text('Message'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: canSend && !_requestSending ? _sendDiscoverRequest : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: scheme.onPrimary,
                        disabledBackgroundColor: accent.withValues(alpha: .18),
                        disabledForegroundColor: scheme.onSurfaceVariant,
                        minimumSize: const Size.fromHeight(54),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                      icon: _requestSending
                          ? SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary),
                            )
                          : NovynIcon(
                              isFriend || isPending ? Icons.check_rounded : Icons.person_add_alt_1_rounded,
                              size: 19,
                            ),
                      label: Text(buttonLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  NovynIcon(Icons.shield_outlined, size: 14, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      isFriend
                          ? 'You are connected on Novyn'
                          : widget.canMessage
                              ? 'Your first message will arrive as a message request'
                              : widget.messageUnavailableReason.isNotEmpty
                                  ? widget.messageUnavailableReason
                                  : 'Only friends can message this person',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmBlock(BuildContext context, bool currentlyBlocked) async {
    final action = currentlyBlocked ? 'Unblock' : 'Block';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '$action ${widget.user.name}?',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Text(
          currentlyBlocked
              ? 'They will be able to message and call you again.'
              : 'They won\'t be able to message or call you.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              action,
              style: const TextStyle(
                color: Color(0xFFEF4444),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      final result = await context.read<SocketService>().setBlockedUser(
        widget.user.username,
        blocked: !currentlyBlocked,
      );
      if (!context.mounted) return;
      if (result['ok'] == true) {
        context.showNovynAlert(
          SnackBar(content: Text(currentlyBlocked
              ? 'User unblocked successfully.'
              : 'User blocked successfully.')),
        );
      } else {
        context.showNovynAlert(
          SnackBar(content: Text(
            result['message']?.toString() ?? 'Could not update block settings.',
          )),
        );
      }
    } catch (error) {
      if (!context.mounted) return;
      context.showNovynAlert(
        SnackBar(content: Text(error.toString().replaceFirst('Bad state: ', ''))),
      );
    }
  }
}

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 92),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: color.withValues(alpha: 0.36),
              width: 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              NovynIcon(icon, color: color, size: 26),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _InfoTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF13141D) : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: NovynIcon(icon,
                    size: 19,
                    color: isDark
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.primary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              NovynIcon(Icons.chevron_right_rounded,
                  size: 20, color: theme.colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileBuddyMilestone extends StatelessWidget {
  const _ProfileBuddyMilestone({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: .07),
              shape: BoxShape.circle,
              border: Border.all(
                color: scheme.onSurfaceVariant.withValues(alpha: .35),
                width: 1.5,
              ),
            ),
            child: NovynIcon(icon, color: scheme.onSurfaceVariant, size: 21),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
