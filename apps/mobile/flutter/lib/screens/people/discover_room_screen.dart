import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_service.dart';
import '../../services/discover_service.dart';
import '../../services/socket_service.dart';
import '../../widgets/user_avatar.dart';

class DiscoverRoomScreen extends StatefulWidget {
  const DiscoverRoomScreen({
    super.key,
    required this.roomId,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final String roomId;
  final String title;
  final String subtitle;
  final IconData icon;

  @override
  State<DiscoverRoomScreen> createState() => _DiscoverRoomScreenState();
}

class _DiscoverRoomScreenState extends State<DiscoverRoomScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<Map<String, dynamic>> _messages = <Map<String, dynamic>>[];
  final DiscoverService _discoverService = DiscoverService();
  StreamSubscription<Map<String, dynamic>>? _eventsSubscription;
  StreamSubscription<void>? _authenticatedSubscription;
  SocketService? _socket;
  bool _joining = true;
  bool _joined = false;
  bool _sending = false;
  bool _joinRequestInFlight = false;
  Timer? _retentionTimer;
  String? _error;
  int _onlineCount = 0;

  @override
  void initState() {
    super.initState();
    _socket = context.read<SocketService>();
    _socket!.addListener(_handleSocketStateChanged);
    _eventsSubscription = _socket!.discoverGlobalEvents.listen(_onRoomEvent);
    _authenticatedSubscription = _socket!.authenticatedEvents.listen((_) => _joinRoom());
    if (_uses24HourRetention) {
      _retentionTimer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => _pruneExpiredMessages(),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _joinRoom());
  }

  bool get _uses24HourRetention =>
      widget.roomId == 'global' || widget.roomId.startsWith('community:');

  void _pruneExpiredMessages() {
    if (!_uses24HourRetention || !mounted) return;
    final cutoff = DateTime.now().millisecondsSinceEpoch -
        const Duration(hours: 24).inMilliseconds;
    final previousLength = _messages.length;
    _messages.removeWhere(
      (message) => ((message['createdAt'] as num?)?.toInt() ?? 0) <= cutoff,
    );
    if (_messages.length != previousLength) setState(() {});
  }

  @override
  void dispose() {
    _retentionTimer?.cancel();
    _socket?.removeListener(_handleSocketStateChanged);
    _eventsSubscription?.cancel();
    _authenticatedSubscription?.cancel();
    if (_joined) _socket?.leaveDiscoverRoom(widget.roomId);
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleSocketStateChanged() {
    final socket = _socket;
    if (!mounted || socket == null) return;
    if (!socket.isConnected || !socket.isAuthenticated) {
      if (_joined || _joining) {
        setState(() {
          _joined = false;
          _joining = false;
          _error = 'Connection lost. Reconnecting to this room...';
        });
      }
      return;
    }
    if (!_joined && !_joinRequestInFlight) {
      unawaited(_joinRoom());
    }
  }

  Future<void> _joinRoom() async {
    final socket = _socket;
    if (!mounted || socket == null || _joinRequestInFlight) return;
    if (!socket.isConnected || !socket.isAuthenticated) {
      setState(() {
        _joining = false;
        _error = 'Reconnect to Novyn to join this live room.';
      });
      return;
    }
    _joinRequestInFlight = true;
    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      final result = await socket.joinDiscoverRoom(widget.roomId);
      if (!mounted) return;
      if (result['ok'] == true) {
        setState(() {
          _joined = true;
          _joining = false;
          _error = null;
        });
      } else {
        setState(() {
          _joined = false;
          _joining = false;
          _error = result['message']?.toString() ?? 'This room could not be opened.';
        });
      }
    } finally {
      _joinRequestInFlight = false;
    }
  }

  void _onRoomEvent(Map<String, dynamic> event) {
    if (!mounted || event['room']?.toString() != widget.roomId) return;
    switch (event['event']) {
      case 'history':
        final raw = event['messages'];
        final messages = raw is List
            ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
            : <Map<String, dynamic>>[];
        setState(() {
          _messages
            ..clear()
            ..addAll(messages);
          _joined = true;
          _joining = false;
          _error = null;
        });
        _scrollToLatest();
        break;
      case 'message':
        final id = event['id']?.toString() ?? '';
        if (id.isEmpty || _messages.any((message) => message['id']?.toString() == id)) return;
        setState(() => _messages.add(Map<String, dynamic>.from(event)));
        _scrollToLatest();
        break;
      case 'presence':
        setState(() => _onlineCount = (event['online'] as num?)?.toInt() ?? 0);
        break;
    }
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _sending || !_joined) return;
    setState(() => _sending = true);
    try {
      final result = await _socket!.sendDiscoverRoomMessage(widget.roomId, text);
      if (!mounted) return;
      if (result['ok'] == true) {
        _messageController.clear();
      } else {
        _showError(result['message']?.toString() ?? 'Message could not be sent.');
      }
    } catch (error) {
      _showError(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _reportMessage(Map<String, dynamic> message) async {
    final reason = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _RoomReportSheet(
        onSelect: (value) => Navigator.pop(sheetContext, value),
      ),
    );
    if (reason == null || !mounted) return;
    try {
      final id = message['id']?.toString() ?? '';
      if (id.isEmpty) return;
      await _discoverService.report(targetType: 'message', targetId: id, reason: reason);
      _showError('Message report submitted for review.');
    } catch (error) {
      _showError(error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final username = context.watch<AuthService?>()?.user?.username.toLowerCase() ?? '';
    final background = Color.alphaBlend(
      scheme.primary.withValues(alpha: theme.brightness == Brightness.light ? .045 : .02),
      theme.scaffoldBackgroundColor,
    );
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 18, 14),
              child: Row(
                children: [
                  Material(
                    color: scheme.surface,
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, size: 25),
                      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 56,
                    height: 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Icon(widget.icon, color: scheme.primary, size: 29),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                            fontSize: 22,
                            letterSpacing: -.45,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Color(0xFF18A66A),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              _onlineCount == 1
                                  ? '1 active here'
                                  : '$_onlineCount active here',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  scheme.primary.withValues(alpha: .085),
                  scheme.surface,
                ),
                borderRadius: BorderRadius.circular(25),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: scheme.primary, size: 23),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.roomId == 'global'
                          ? 'One room for the whole Novyn community.'
                          : widget.subtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 14,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _joining && !_joined
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null && !_joined
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.cloud_off_rounded, size: 34, color: scheme.onSurfaceVariant),
                                const SizedBox(height: 10),
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                                ),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  onPressed: _joinRoom,
                                  icon: const Icon(Icons.refresh_rounded, size: 18),
                                  label: const Text('Try again'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _messages.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(26),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(widget.icon, size: 34, color: scheme.primary),
                                    const SizedBox(height: 10),
                                    Text(
                                      'You are in ' + widget.title,
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      'Start a friendly conversation. Keep it respectful and welcoming.',
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                        height: 1.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: _scrollController,
                              padding: const EdgeInsets.fromLTRB(17, 10, 17, 14),
                              itemCount: _messages.length,
                              itemBuilder: (context, index) {
                                final message = _messages[index];
                                final author = message['author'] is Map
                                    ? Map<String, dynamic>.from(message['author'])
                                    : <String, dynamic>{};
                                final authorName = author['displayName']?.toString() ??
                                    author['username']?.toString() ?? 'Novyn user';
                                final authorKey = author['username']?.toString().toLowerCase() ?? '';
                                return _GlobalChatBubble(
                                  name: authorName,
                                  username: authorKey,
                                  avatarId: author['avatarId']?.toString() ?? '',
                                  text: message['text']?.toString() ?? '',
                                  createdAt: (message['createdAt'] as num?)?.toInt() ?? 0,
                                  isMine: authorKey == username,
                                  onLongPress: () => _reportMessage(message),
                                );
                              },
                            ),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(32),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      enabled: _joined && !_sending,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 500,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: _joined
                            ? 'Message ' + (widget.roomId == 'global' ? 'Global Lounge' : widget.title)
                            : 'Joining room...',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                        hintStyle: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 15,
                        ),
                      ),
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                    ),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: IconButton.filled(
                      tooltip: 'Send message',
                      onPressed: !_joined || _sending ? null : _sendMessage,
                      style: IconButton.styleFrom(
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        shape: const CircleBorder(),
                      ),
                      icon: _sending
                          ? SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.onPrimary,
                              ),
                            )
                          : const Icon(Icons.arrow_upward_rounded, size: 23),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GlobalChatBubble extends StatelessWidget {
  const _GlobalChatBubble({
    required this.name,
    required this.username,
    required this.avatarId,
    required this.text,
    required this.createdAt,
    required this.isMine,
    required this.onLongPress,
  });

  final String name;
  final String username;
  final String avatarId;
  final String text;
  final int createdAt;
  final bool isMine;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final time = createdAt <= 0
        ? ''
        : TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(createdAt)).format(context);

    final bubble = GestureDetector(
      onLongPress: isMine ? null : onLongPress,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .76),
        padding: const EdgeInsets.fromLTRB(13, 10, 13, 8),
        decoration: BoxDecoration(
          color: isMine ? scheme.primary.withValues(alpha: .12) : scheme.surface,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(isMine ? 18 : 5),
            bottomRight: Radius.circular(isMine ? 5 : 18),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isMine)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: RichText(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  text: TextSpan(
                    children: [
                      TextSpan(
                        text: name,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      if (username.isNotEmpty)
                        TextSpan(
                          text: '  @$username',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            Text(
              text,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: 15,
                height: 1.35,
              ),
            ),
            if (time.isNotEmpty) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  time,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontSize: 10.5,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isMine) ...[
            UserAvatar(name: name, photoUrl: avatarId, radius: 18),
            const SizedBox(width: 9),
          ],
          Flexible(child: bubble),
        ],
      ),
    );
  }
}

class _RoomReportSheet extends StatelessWidget {
  const _RoomReportSheet({required this.onSelect});

  final ValueChanged<String> onSelect;

  static const reasons = [
    ('spam', 'Spam'),
    ('harassment', 'Harassment'),
    ('hate', 'Hateful content'),
    ('unsafe', 'Unsafe content'),
    ('other', 'Other'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: Theme.of(context).colorScheme.outlineVariant, borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: 14),
            Align(alignment: Alignment.centerLeft, child: Text('Report message', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900))),
            ...reasons.map((reason) => ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(reason.$2),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => onSelect(reason.$1),
            )),
          ],
        ),
      ),
    );
  }
}
