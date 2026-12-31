import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/socket_service.dart';
import '../../theme/novyn_theme.dart';
import '../../widgets/user_avatar.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class MessageRequestsScreen extends StatefulWidget {
  const MessageRequestsScreen({super.key});

  @override
  State<MessageRequestsScreen> createState() => _MessageRequestsScreenState();
}

class _MessageRequestsScreenState extends State<MessageRequestsScreen> {
  bool _showSent = false;
  final Set<String> _busyUsers = <String>{};

  Future<void> _runAction(
    String username, {
    required Future<void> Function() action,
    required String successMessage,
  }) async {
    if (_busyUsers.contains(username.toLowerCase())) return;
    setState(() => _busyUsers.add(username.toLowerCase()));
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(successMessage),
          behavior: SnackBarBehavior.floating,
        ));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(error.toString().replaceFirst('Bad state: ', '')),
          behavior: SnackBarBehavior.floating,
        ));
    } finally {
      if (mounted) setState(() => _busyUsers.remove(username.toLowerCase()));
    }
  }

  Future<void> _confirmBlock(String username, SocketService socket) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Block this person?'),
        content: Text('@$username will be blocked and this message request will be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Block'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runAction(
      username,
      action: () => socket.blockMessageRequest(username),
      successMessage: 'User blocked.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final socket = context.watch<SocketService>();
    final incoming = socket.incomingMessageRequests;
    final sent = socket.sentMessageRequests;
    final requests = _showSent ? sent : incoming;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final textColor = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      appBar: AppBar(
        title: const Text('Message requests',
          style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -.3)),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 16),
            child: Text(
              'Messages from people you are not connected with stay here until you accept them.',
              style: TextStyle(color: muted, fontSize: 13, height: 1.45),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: dark ? theme.colorScheme.surface : accent.withValues(alpha: .075),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  Expanded(child: _tab(
                    title: 'Received',
                    count: incoming.length,
                    selected: !_showSent,
                    onTap: () => setState(() => _showSent = false),
                  )),
                  Expanded(child: _tab(
                    title: 'Sent',
                    count: sent.length,
                    selected: _showSent,
                    onTap: () => setState(() => _showSent = true),
                  )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: requests.isEmpty
                ? _emptyState(context, sent: _showSent)
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                    itemCount: requests.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final request = requests[index];
                      final username = request['username']?.toString().trim() ?? '';
                      if (username.isEmpty) return const SizedBox.shrink();
                      final displayName = request['displayName']?.toString().trim();
                      final title = displayName == null ||
                              displayName.isEmpty ||
                              displayName.toLowerCase() == username.toLowerCase()
                          ? '@$username'
                          : displayName;
                      final message = request['lastMessage']?.toString() ?? 'Message';
                      final count = int.tryParse(request['messageCount']?.toString() ?? '') ?? 1;
                      final busy = _busyUsers.contains(username.toLowerCase());

                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.cardColor,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: accent.withValues(alpha: dark ? .22 : .12)),
                          boxShadow: dark ? null : [
                            BoxShadow(
                              color: accent.withValues(alpha: .035),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                UserAvatar(
                                  name: title,
                                  photoUrl: request['avatarId']?.toString() ?? '',
                                  radius: 23,
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: textColor, fontWeight: FontWeight.w800, fontSize: 14)),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${count} ${count == 1 ? 'message' : 'messages'} · @$username',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: muted, fontSize: 11.5),
                                      ),
                                    ],
                                  ),
                                ),
                                if (_showSent) NovynIcon(Icons.hourglass_top_rounded, size: 18, color: muted),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: dark
                                    ? theme.colorScheme.surface.withValues(alpha: .72)
                                    : accent.withValues(alpha: .055),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(message,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: textColor.withValues(alpha: .88), fontSize: 13, height: 1.35)),
                            ),
                            const SizedBox(height: 12),
                            if (_showSent)
                              Row(
                                children: [
                                  NovynIcon(Icons.schedule_rounded, size: 15, color: muted),
                                  const SizedBox(width: 6),
                                  Text('Waiting for them to accept',
                                    style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w600)),
                                ],
                              )
                            else
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  FilledButton.icon(
                                    onPressed: busy ? null : () => _runAction(
                                      username,
                                      action: () => socket.acceptMessageRequest(username),
                                      successMessage: 'Request accepted. Chat moved to your inbox.',
                                    ),
                                    icon: busy
                                        ? const SizedBox(width: 15, height: 15,
                                            child: CircularProgressIndicator(strokeWidth: 2))
                                        : const NovynIcon(Icons.check_rounded, size: 17),
                                    label: const Text('Accept'),
                                    style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: busy ? null : () => _runAction(
                                      username,
                                      action: () => socket.deleteMessageRequest(username),
                                      successMessage: 'Message request deleted.',
                                    ),
                                    icon: const NovynIcon(Icons.delete_outline_rounded, size: 17),
                                    label: const Text('Delete'),
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: busy ? null : () => _confirmBlock(username, socket),
                                    icon: const NovynIcon(Icons.block_rounded, size: 16),
                                    label: const Text('Block'),
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      foregroundColor: theme.colorScheme.error,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tab({
    required String title,
    required int count,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return Material(
      color: selected ? theme.colorScheme.surface : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(title, style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: selected ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant,
              )),
              if (count > 0) ...[
                const SizedBox(width: 7),
                Container(
                  constraints: const BoxConstraints(minWidth: 20),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: selected
                        ? accent.withValues(alpha: .13)
                        : theme.colorScheme.onSurfaceVariant.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(count > 99 ? '99+' : '$count',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: selected ? accent : theme.colorScheme.onSurfaceVariant,
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                    )),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyState(BuildContext context, {required bool sent}) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 74,
              height: 74,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: .09),
                shape: BoxShape.circle,
              ),
              child: NovynIcon(
                sent ? Icons.outgoing_mail : Icons.mark_email_unread_outlined,
                size: 32,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 17),
            Text(
              sent ? 'No sent requests' : 'You’re all caught up',
              style: TextStyle(color: theme.colorScheme.onSurface, fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 7),
            Text(
              sent
                  ? 'Message requests you send will appear here.'
                  : 'Messages from new people will appear here. You decide who gets into your inbox.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 13, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }
}
