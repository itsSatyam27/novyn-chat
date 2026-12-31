import 'package:flutter/material.dart';
import '../../widgets/novyn_alert.dart';
import 'package:provider/provider.dart';

import '../../services/friend_service.dart';
import '../../models/user_model.dart';
import '../../widgets/novyn_empty_state.dart';
import '../../widgets/novyn_ui.dart';
import '../../widgets/user_avatar.dart';
import '../../theme/novyn_theme.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class ReceivedFriendRequestsScreen extends StatefulWidget {
  final String myUid;

  const ReceivedFriendRequestsScreen({
    super.key,
    required this.myUid,
  });

  @override
  State<ReceivedFriendRequestsScreen> createState() =>
      _ReceivedFriendRequestsScreenState();
}

class _ReceivedFriendRequestsScreenState
    extends State<ReceivedFriendRequestsScreen> {
  final Set<String> _processing = <String>{};
  bool _showSentRequests = false;

  Future<void> _accept(FriendService service, FriendRequest request) async {
    if (!_processing.add(request.id)) return;
    setState(() {});
    try {
      await service.acceptRequest(request.id, widget.myUid, request.fromUid);
      _message('You are now friends with @${request.fromUser?.username ?? 'this user'}.');
    } catch (_) {
      _message('Could not accept this request. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _processing.remove(request.id));
      }
    }
  }

  Future<void> _decline(FriendService service, FriendRequest request) async {
    if (!_processing.add(request.id)) return;
    setState(() {});
    try {
      await service.declineRequest(request.id);
    } catch (_) {
      _message('Could not decline this request. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _processing.remove(request.id));
      }
    }
  }

  void _message(String value) {
    if (!mounted) return;
    NovynAlert.show(
      context,
      value,
      isError: value.toLowerCase().contains('could not'),
      title: value.startsWith('You are now friends') ? 'Request accepted' : null,
      icon: value.startsWith('You are now friends') ? Icons.how_to_reg_rounded : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = context.read<FriendService>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final muted = theme.colorScheme.onSurfaceVariant;

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Back',
          onPressed: () => Navigator.pop(context),
          icon: const NovynIcon(Icons.arrow_back_rounded),
        ),
        title: Text(
          'Friend Requests',
          style: NovynText.display(20, color: theme.colorScheme.onSurface),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .65),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                children: [
                  _requestTab('Received', selected: !_showSentRequests, onTap: () {
                    if (_showSentRequests) setState(() => _showSentRequests = false);
                  }),
                  _requestTab('Sent', selected: _showSentRequests, onTap: () {
                    if (!_showSentRequests) setState(() => _showSentRequests = true);
                  }),
                ],
              ),
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: _showSentRequests
                  ? _sentRequests(service, theme, isDark, muted)
                  : _receivedRequests(service, theme, isDark, muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _requestTab(
    String label, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Material(
        color: selected ? scheme.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(30),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(30),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Center(
              child: Text(
                label,
                style: NovynText.body(
                  13,
                  weight: FontWeight.w800,
                  color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _receivedRequests(
    FriendService service,
    ThemeData theme,
    bool isDark,
    Color muted,
  ) {
    return StreamBuilder<List<FriendRequest>>(
      stream: service.pendingRequestsStream(widget.myUid),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return const NovynEmptyState(
            icon: Icons.cloud_off_rounded,
            title: 'Could not load requests',
            description: 'Check your connection and try again.',
          );
        }

        final requests = snapshot.data ?? <FriendRequest>[];
        final visibleRequests = requests.where((request) => request.fromUser != null).toList();
        final scheme = theme.colorScheme;
        final bannerColor = Color.alphaBlend(
          scheme.primary.withValues(alpha: isDark ? .24 : .14),
          scheme.surface,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 16),
                decoration: BoxDecoration(
                  color: bannerColor,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: scheme.primary.withValues(alpha: .16)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        shape: BoxShape.circle,
                      ),
                      child: NovynIcon(Icons.person_add_alt_1_rounded, color: scheme.primary, size: 22),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Received requests',
                            style: NovynText.body(14.5, weight: FontWeight.w800, color: scheme.onSurface),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Review and manage people who want to connect.',
                            style: NovynText.body(11.5, color: muted),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
                      child: Text(
                        '${visibleRequests.length}',
                        style: NovynText.body(13, weight: FontWeight.w800, color: scheme.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: visibleRequests.isEmpty
                  ? const _RequestsEmptyState(
                      icon: Icons.mail_outline_rounded,
                      title: 'No received requests',
                      description: 'When someone sends you a friend request, it will appear here.',
                    )
                  : Container(
                      margin: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(27),
                        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .65)),
                      ),
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                        itemCount: visibleRequests.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          indent: 62,
                          color: scheme.outlineVariant.withValues(alpha: .55),
                        ),
                        itemBuilder: (context, index) {
                          final request = visibleRequests[index];
                          final user = request.fromUser!;
                          final busy = _processing.contains(request.id);

                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                UserAvatar(
                                  name: user.name,
                                  photoUrl: user.photoUrl,
                                  radius: 25,
                                  showOnlineIndicator: true,
                                  isOnline: user.isOnline,
                                  presence: user.status,
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        user.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: NovynText.body(14, weight: FontWeight.w800, color: scheme.onSurface),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '@${user.username}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: NovynText.body(11.5, color: muted),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 7),
                                IconButton(
                                  tooltip: 'Decline request',
                                  onPressed: busy ? null : () => _decline(service, request),
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size(43, 43),
                                    maximumSize: const Size(43, 43),
                                    shape: const CircleBorder(),
                                    foregroundColor: scheme.onSurface,
                                    side: BorderSide(color: scheme.onSurface.withValues(alpha: .55), width: 1.2),
                                  ),
                                  icon: busy
                                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const NovynIcon(Icons.close_rounded, size: 20),
                                ),
                                const SizedBox(width: 7),
                                SizedBox(
                                  height: 43,
                                  child: FilledButton(
                                    onPressed: busy ? null : () => _accept(service, request),
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 18),
                                      shape: const StadiumBorder(),
                                    ),
                                    child: const Text('Accept', style: TextStyle(fontWeight: FontWeight.w700)),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _sentRequests(
    FriendService service,
    ThemeData theme,
    bool isDark,
    Color muted,
  ) {
    return StreamBuilder<Set<String>>(
      stream: service.sentPendingUidsStream(widget.myUid),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return const NovynEmptyState(
            icon: Icons.cloud_off_rounded,
            title: 'Could not load sent requests',
            description: 'Check your connection and try again.',
          );
        }

        final names = (snapshot.data ?? <String>{}).toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        final scheme = theme.colorScheme;
        final bannerColor = Color.alphaBlend(
          scheme.primary.withValues(alpha: isDark ? .24 : .14),
          scheme.surface,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 16),
                decoration: BoxDecoration(
                  color: bannerColor,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: scheme.primary.withValues(alpha: .16)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
                      child: NovynIcon(Icons.send_rounded, color: scheme.primary, size: 21),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Sent requests', style: NovynText.body(14.5, weight: FontWeight.w800, color: scheme.onSurface)),
                          const SizedBox(height: 3),
                          Text('People you have invited to connect.', style: NovynText.body(11.5, color: muted)),
                        ],
                      ),
                    ),
                    Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
                      child: Text('${names.length}', style: NovynText.body(13, weight: FontWeight.w800, color: scheme.onSurface)),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: names.isEmpty
                  ? const _RequestsEmptyState(
                      icon: Icons.send_outlined,
                      title: 'No sent requests',
                      description: 'Friend requests you send will appear here until they accept.',
                    )
                  : Container(
                      margin: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(27),
                        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .65)),
                      ),
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                        itemCount: names.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          indent: 62,
                          color: scheme.outlineVariant.withValues(alpha: .55),
                        ),
                        itemBuilder: (context, index) {
                          final username = names[index];
                          final processingKey = 'sent:${username.toLowerCase()}';
                          final busy = _processing.contains(processingKey);
                          return FutureBuilder<UserModel?>(
                            future: service.getUser(username),
                            builder: (context, userSnapshot) {
                              final user = userSnapshot.data ??
                                  UserModel(
                                    uid: username,
                                    username: username,
                                    name: username,
                                    email: '',
                                    bio: '',
                                    createdAt: DateTime.fromMillisecondsSinceEpoch(0),
                                  );
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                child: Row(
                                  children: [
                                    UserAvatar(
                                      name: user.name,
                                      photoUrl: user.photoUrl,
                                      radius: 25,
                                      showOnlineIndicator: true,
                                      isOnline: user.isOnline,
                                      presence: user.status,
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            user.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: NovynText.body(14, weight: FontWeight.w800, color: scheme.onSurface),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '@${user.username} · Pending response',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: NovynText.body(11.5, color: muted),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    IconButton(
                                      tooltip: 'Cancel request',
                                      onPressed: busy || userSnapshot.connectionState == ConnectionState.waiting
                                          ? null
                                          : () => _cancelSentRequest(service, username),
                                      style: IconButton.styleFrom(
                                        minimumSize: const Size(43, 43),
                                        maximumSize: const Size(43, 43),
                                        shape: const CircleBorder(),
                                        foregroundColor: scheme.onSurface,
                                        side: BorderSide(color: scheme.onSurface.withValues(alpha: .55), width: 1.2),
                                      ),
                                      icon: busy || userSnapshot.connectionState == ConnectionState.waiting
                                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                          : const NovynIcon(Icons.close_rounded, size: 20),
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _cancelSentRequest(FriendService service, String username) async {
    final processingKey = 'sent:${username.toLowerCase()}';
    if (!_processing.add(processingKey)) return;
    setState(() {});
    try {
      await service.cancelSentRequest(username);
      _message('Request to @$username cancelled.');
    } catch (_) {
      _message('Could not cancel request to @$username. Please try again.');
    } finally {
      if (mounted) setState(() => _processing.remove(processingKey));
    }
  }

}

class _RequestsEmptyState extends StatelessWidget {
  const _RequestsEmptyState({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 22, 28, 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 126,
              height: 126,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: .12),
                shape: BoxShape.circle,
                border: Border.all(color: scheme.primary.withValues(alpha: .10), width: 9),
              ),
              child: NovynIcon(icon, size: 42, color: scheme.primary),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: NovynText.display(22, weight: FontWeight.w800, color: scheme.onSurface),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 290),
              child: Text(
                description,
                textAlign: TextAlign.center,
                style: NovynText.body(13, color: scheme.onSurfaceVariant).copyWith(height: 1.45),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

