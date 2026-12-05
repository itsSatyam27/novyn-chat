import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Compact Chats overflow menu with actions supplied by ChatsScreen.
class ChatOverflowMenu extends StatelessWidget {
  const ChatOverflowMenu({
    super.key,
    required this.archivedCount,
    required this.lockedCount,
    required this.onCreateGroup,
    required this.onInviteFriends,
    required this.onArchivedChats,
    required this.onLockedChats,
    required this.onStarredMessages,
    required this.onSelectChats,
    required this.onMarkAllRead,
    required this.onChatSettings,
    this.messageRequestCount = 0,
    this.onMessageRequests,
    this.onManageBuddies,
    this.onBlockedUsers,
  });

  final int archivedCount;
  final int lockedCount;
  final VoidCallback onCreateGroup;
  final VoidCallback onInviteFriends;
  final VoidCallback onArchivedChats;
  final VoidCallback onLockedChats;
  final VoidCallback onStarredMessages;
  final VoidCallback onSelectChats;
  final VoidCallback onMarkAllRead;
  final VoidCallback onChatSettings;
  final int messageRequestCount;
  final VoidCallback? onMessageRequests;
  final VoidCallback? onManageBuddies;
  final VoidCallback? onBlockedUsers;

  void _show(BuildContext context) {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close chat actions',
      barrierColor: Colors.black.withValues(alpha: .26),
      transitionDuration: const Duration(milliseconds: 170),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final media = MediaQuery.of(dialogContext);
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        final panelColor = isDark ? const Color(0xFF101014) : Colors.white;
        final lineColor = isDark
            ? Colors.white.withValues(alpha: .08)
            : const Color(0xFFECE7F7);

        final accent = Theme.of(dialogContext).colorScheme.primary;
        const iconTints = <Color>[
          Color(0xFF2D9B7D),
          Color(0xFF3D8FCE),
          Color(0xFF378F83),
          Color(0xFF765DE0),
          Color(0xFF765DE0),
          Color(0xFF765DE0),
          Color(0xFFE0A52F),
          Color(0xFFDA9D26),
          Color(0xFFD76E91),
        ];
        Widget item({
          required IconData icon,
          required String title,
          required VoidCallback action,
          Widget? trailing,
        }) {
          final tint = switch (title) {
            'Create group' || 'Invite friends' => iconTints[0],
            'Message requests' => iconTints[2],
            'Archived chats' || 'Locked chats' || 'Starred messages' => iconTints[3],
            'Select chats' || 'Mark all as read' => iconTints[6],
            'Chat settings' => iconTints[8],
            _ => accent,
          };
          final iconFill = Color.lerp(
            isDark ? panelColor : Colors.white,
            tint,
            isDark ? .22 : .16,
          )!;
          return Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                Navigator.of(dialogContext).pop();
                action();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: iconFill,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(icon, color: tint, size: 21),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isDark ? Colors.white : const Color(0xFF20213E),
                          fontSize: 14.5,
                          fontFamily: 'PlusJakartaSans',
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.15,
                        ),
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 8),
                      trailing,
                    ],
                  ],
                ),
              ),
            ),
          );
        }

        Widget divider() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          child: Divider(height: 1, color: lineColor),
        );

        Widget countBadge(int count, Color color) => Container(
          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color.withValues(alpha: .11),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            count > 99 ? '99+' : '$count',
            style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 12),
          ),
        );

        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: () => Navigator.of(dialogContext).pop(),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              top: media.padding.top + 72,
              right: 14,
              child: SafeArea(
                child: Material(
                  color: panelColor,
                  elevation: 18,
                  shadowColor: Colors.black.withValues(alpha: .18),
                  borderRadius: BorderRadius.circular(24),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: math.min(media.size.width - 28, math.max(220.0, media.size.width * .70)).toDouble(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: media.size.height * .68),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            item(
                              icon: Icons.group_add_rounded,
                              title: 'Create group',
                              action: onCreateGroup,
                            ),
                            item(
                              icon: Icons.ios_share_rounded,
                              title: 'Invite friends',
                              action: onInviteFriends,
                            ),
                            if (onMessageRequests != null)
                              item(
                                icon: Icons.mark_email_unread_outlined,
                                title: 'Message requests',
                                action: onMessageRequests!,
                                trailing: messageRequestCount > 0
                                    ? countBadge(messageRequestCount, accent)
                                    : null,
                              ),
                            divider(),
                            item(
                              icon: Icons.archive_outlined,
                              title: 'Archived chats',
                              action: onArchivedChats,
                              trailing: archivedCount > 0
                                  ? countBadge(archivedCount, accent)
                                  : null,
                            ),
                            item(
                              icon: Icons.lock_outline_rounded,
                              title: 'Locked chats',
                              action: onLockedChats,
                            ),
                            item(
                              icon: Icons.star_outline_rounded,
                              title: 'Starred messages',
                              action: onStarredMessages,
                            ),
                            divider(),
                            item(
                              icon: Icons.check_box_outlined,
                              title: 'Select chats',
                              action: onSelectChats,
                            ),
                            item(
                              icon: Icons.done_all_rounded,
                              title: 'Mark all as read',
                              action: onMarkAllRead,
                            ),
                            divider(),
                            if (onManageBuddies != null)
                              item(
                                icon: Icons.people_alt_outlined,
                                title: 'Manage buddies',
                                action: onManageBuddies!,
                              ),
                            if (onBlockedUsers != null)
                              item(
                                icon: Icons.block_outlined,
                                title: 'Blocked users',
                                action: onBlockedUsers!,
                              ),
                            divider(),
                            item(
                              icon: Icons.tune_rounded,
                              title: 'Chat settings',
                              action: onChatSettings,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, -.035),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => _show(context),
        child: SizedBox(
          width: 48,
          height: 46,
          child: Icon(Icons.more_vert_rounded, color: color, size: 25),
        ),
      ),
    );
  }
}
