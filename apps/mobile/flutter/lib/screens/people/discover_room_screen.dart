import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_service.dart';
import '../../services/discover_service.dart';
import '../../services/socket_service.dart';
import '../../widgets/user_avatar.dart';
import 'package:novyn/widgets/novyn_icon.dart';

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
      widget.roomId.startsWith('community:');

  bool get _usesOnlineSessionVisibility =>
      const {'global', 'gaming', 'tech', 'casual'}.contains(widget.roomId);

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
          if (_usesOnlineSessionVisibility) _messages.clear();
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
        if (_usesOnlineSessionVisibility) _messages.clear();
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
      case 'message_updated':
        final id = event['id']?.toString() ?? '';
        final index = _messages.indexWhere(
          (message) => message['id']?.toString() == id,
        );
        if (id.isEmpty || index < 0) return;
        setState(() {
          _messages[index] = {
            ..._messages[index],
            'text': event['text']?.toString() ?? _messages[index]['text'],
            'editedAt': (event['editedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
          };
        });
        break;
      case 'message_deleted':
        final id = event['id']?.toString() ?? '';
        if (id.isEmpty) return;
        setState(() {
          _messages.removeWhere((message) => message['id']?.toString() == id);
        });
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
    final reason = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .48),
      builder: (dialogContext) => _RoomReportDialog(
        onSelect: (value) => Navigator.pop(dialogContext, value),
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

  Future<void> _showOwnMessageActions(Map<String, dynamic> message) async {
    final action = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .48),
      builder: (dialogContext) => _RoomOwnMessageDialog(
        onSelect: (value) => Navigator.pop(dialogContext, value),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'edit') {
      await _editMessage(message);
    } else if (action == 'delete') {
      await _deleteMessage(message);
    }
  }

  Future<void> _editMessage(Map<String, dynamic> message) async {
    final id = message['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final controller = TextEditingController(
      text: message['text']?.toString() ?? '',
    );
    final updatedText = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final scheme = theme.colorScheme;
        return Dialog(
          backgroundColor: scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(25),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Edit message',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 15),
                TextField(
                  controller: controller,
                  autofocus: true,
                  minLines: 2,
                  maxLines: 5,
                  maxLength: 150,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Write your message',
                    filled: true,
                    fillColor: scheme.surfaceContainerHighest.withValues(alpha: .45),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(17),
                      borderSide: BorderSide.none,
                    ),
                    counterStyle: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 7),
                    FilledButton(
                      onPressed: () {
                        final value = controller.text.trim();
                        if (value.isEmpty || value.length > 150) return;
                        Navigator.pop(dialogContext, value);
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        shape: const StadiumBorder(),
                      ),
                      child: const Text('Save'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    controller.dispose();
    if (updatedText == null || !mounted) return;
    if (updatedText.trim().isEmpty || updatedText.trim().length > 150) return;

    try {
      final result = await _socket!.editDiscoverRoomMessage(
        widget.roomId,
        id,
        updatedText.trim(),
      );
      if (!mounted) return;
      if (result['ok'] != true) {
        _showError(result['message']?.toString() ?? 'Message could not be edited.');
      }
    } catch (error) {
      _showError(error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  Future<void> _deleteMessage(Map<String, dynamic> message) async {
    final id = message['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final scheme = theme.colorScheme;
        return AlertDialog(
          backgroundColor: scheme.surface,
          title: Text(
            'Delete message?',
            style: theme.textTheme.titleLarge?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w900,
            ),
          ),
          content: Text(
            'This message will be removed for everyone in this room.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    try {
      final result = await _socket!.deleteDiscoverRoomMessage(widget.roomId, id);
      if (!mounted) return;
      if (result['ok'] != true) {
        _showError(result['message']?.toString() ?? 'Message could not be deleted.');
      }
    } catch (error) {
      _showError(error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  Future<void> _sendSuggestedMessage(String value) async {
    if (!_joined || _sending) return;
    _messageController.text = value;
    await _sendMessage();
  }

  String _dateLabel(int timestamp) {
    if (timestamp <= 0) return 'Today';
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
    final now = DateTime.now();
    if (DateUtils.isSameDay(date, now)) return 'Today';
    if (DateUtils.isSameDay(date, now.subtract(const Duration(days: 1)))) {
      return 'Yesterday';
    }
    return MaterialLocalizations.of(context).formatMediumDate(date);
  }

  Widget _buildDateDivider(String label, ThemeData theme, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.only(top: 5, bottom: 17),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: ShapeDecoration(
            color: scheme.surface.withValues(alpha: .92),
            shape: const StadiumBorder(),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: scheme.onSurfaceVariant,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyRoomState(ThemeData theme, ColorScheme scheme) {
    final isGamingRoom = widget.roomId == 'gaming';
    final isTechRoom = widget.roomId == 'tech';
    final title = isGamingRoom
        ? 'No game talk yet'
        : isTechRoom
            ? 'No tech talk yet'
            : "It's quiet in here";
    final description = isGamingRoom
        ? 'Start the conversation about what you are playing.'
        : isTechRoom
            ? 'Share what you are building or ask for help.'
            : 'Be the first to say hello and get the room going.';
    final suggestions = isGamingRoom
        ? const ['Hello gamers', "Who's playing?", 'Anyone for a squad?']
        : isTechRoom
            ? const ['Hello devs', "What's new?", 'What are you building?']
            : const ['Hello everyone', 'Anyone here?', 'Where are you from?'];

    return LayoutBuilder(
      builder: (context, constraints) {
        final diameter = math.min(
          348.0,
          math.max(260.0, constraints.maxWidth * .88),
        ).toDouble();
        final hasTopicIllustration = isGamingRoom || isTechRoom;
        return Center(
          child: SizedBox(
            width: diameter,
            height: diameter,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _RoomOrbitPainter(
                      accent: scheme.primary,
                      dashed: hasTopicIllustration,
                    ),
                  ),
                ),
                if (hasTopicIllustration)
                  IgnorePointer(
                    child: NovynIcon(
                      widget.icon,
                      size: diameter * .78,
                      color: scheme.primary.withValues(alpha: .12),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: scheme.onSurface,
                          fontSize: 25,
                          height: 1.08,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.8,
                        ),
                      ),
                      const SizedBox(height: 9),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: diameter * .82),
                        child: Text(
                          description,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontSize: 16,
                            height: 1.35,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 9,
                        children: [
                          for (final suggestion in suggestions)
                            _suggestionButton(suggestion, theme, scheme),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _suggestionButton(
    String label,
    ThemeData theme,
    ColorScheme scheme,
  ) {
    return OutlinedButton(
      onPressed: _joined && !_sending
          ? () => _sendSuggestedMessage(label)
          : null,
      style: OutlinedButton.styleFrom(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        side: BorderSide(
          color: scheme.primary.withValues(alpha: .42),
          width: 1.4,
        ),
        minimumSize: const Size(0, 43),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const StadiumBorder(),
        textStyle: theme.textTheme.labelLarge?.copyWith(
          fontSize: 13.5,
          fontWeight: FontWeight.w700,
        ),
      ),
      child: Text(label),
    );
  }

  Widget _buildRoomMessages(String username, ThemeData theme, ColorScheme scheme) {
    final isTopicRoom = widget.roomId == 'gaming' || widget.roomId == 'tech';
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _RoomOrbitPainter(
              accent: scheme.primary,
              dashed: isTopicRoom,
            ),
          ),
        ),
        if (isTopicRoom)
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(
                builder: (context, constraints) => Center(
                  child: NovynIcon(
                    widget.icon,
                    size: math.min(320.0, constraints.maxWidth * .78),
                    color: scheme.primary.withValues(alpha: .075),
                  ),
                ),
              ),
            ),
          ),
        ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      itemCount: _messages.length,
      itemBuilder: (context, index) {
        final message = _messages[index];
        final author = message['author'] is Map
            ? Map<String, dynamic>.from(message['author'])
            : <String, dynamic>{};
        final authorName = author['displayName']?.toString().trim().isNotEmpty == true
            ? author['displayName'].toString()
            : (author['username']?.toString() ?? 'Novyn user');
        final authorKey = author['username']?.toString().toLowerCase() ?? '';
        final createdAt = (message['createdAt'] as num?)?.toInt() ?? 0;
        final currentDate = createdAt > 0
            ? DateTime.fromMillisecondsSinceEpoch(createdAt).toLocal()
            : DateTime.now();
        final previousTimestamp = index > 0
            ? ((_messages[index - 1]['createdAt'] as num?)?.toInt() ?? 0)
            : 0;
        final previousDate = previousTimestamp > 0
            ? DateTime.fromMillisecondsSinceEpoch(previousTimestamp).toLocal()
            : currentDate;
        final needsDateDivider = index == 0 ||
            !DateUtils.isSameDay(currentDate, previousDate);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (needsDateDivider)
              _buildDateDivider(_dateLabel(createdAt), theme, scheme),
            _GlobalChatBubble(
              name: authorName,
              username: authorKey,
              avatarId: author['avatarId']?.toString() ?? '',
              text: message['text']?.toString() ?? '',
              createdAt: createdAt,
              isMine: authorKey == username,
              isEdited: (message['editedAt'] as num?)?.toInt() != null,
              onLongPress: () => authorKey == username
                  ? _showOwnMessageActions(message)
                  : _reportMessage(message),
            ),
          ],
        );
      },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final username = context.watch<AuthService?>()?.user?.username.toLowerCase() ?? '';
    final background = Color.alphaBlend(
      scheme.primary.withValues(
        alpha: theme.brightness == Brightness.light ? .045 : .02,
      ),
      theme.scaffoldBackgroundColor,
    );
    final isGlobal = widget.roomId == 'global';

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 18, 15),
              child: Row(
                children: [
                  Material(
                    color: scheme.surface,
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const NovynIcon(Icons.arrow_back_rounded, size: 25),
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: .11),
                      borderRadius: BorderRadius.circular(19),
                    ),
                    child: NovynIcon(widget.icon, color: scheme.primary, size: 27),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w900,
                            fontSize: 23,
                            height: 1.08,
                            letterSpacing: -.65,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                _onlineCount == 1
                                    ? '1 active here'
                                    : '$_onlineCount active here',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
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
              padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
              decoration: BoxDecoration(
                color: scheme.surface.withValues(alpha: .82),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: .19),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: .11),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: NovynIcon(
                      Icons.schedule_rounded,
                      color: scheme.primary,
                      size: 23,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isGlobal ? 'Messages vanish after 24 hours' : widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: scheme.onSurface,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isGlobal
                              ? 'One shared room for everyone on Novyn'
                              : widget.subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13.5,
                            height: 1.25,
                          ),
                        ),
                      ],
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
                                NovynIcon(
                                  Icons.cloud_off_rounded,
                                  size: 34,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  onPressed: _joinRoom,
                                  icon: const NovynIcon(Icons.refresh_rounded, size: 18),
                                  label: const Text('Try again'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _messages.isEmpty
                          ? _buildEmptyRoomState(theme, scheme)
                          : _buildRoomMessages(username, theme, scheme),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(34),
                boxShadow: [
                  BoxShadow(
                    color: scheme.shadow.withValues(alpha: .045),
                    blurRadius: 18,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      enabled: _joined && !_sending,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 150,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: _joined ? 'Message' : 'Joining room...',
                        filled: false,
                        fillColor: Colors.transparent,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 12,
                        ),
                        hintStyle: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 15.5,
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
                          : const NovynIcon(Icons.arrow_upward_rounded, size: 23),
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
    required this.isEdited,
    required this.onLongPress,
  });

  final String name;
  final String username;
  final String avatarId;
  final String text;
  final int createdAt;
  final bool isMine;
  final bool isEdited;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final time = createdAt <= 0
        ? ''
        : TimeOfDay.fromDateTime(
            DateTime.fromMillisecondsSinceEpoch(createdAt),
          ).format(context);

    final bubble = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * .78,
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          decoration: BoxDecoration(
            color: isMine ? scheme.primary : scheme.surface,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(20),
              topRight: const Radius.circular(20),
              bottomLeft: Radius.circular(isMine ? 20 : 6),
              bottomRight: Radius.circular(isMine ? 6 : 20),
            ),
            border: isMine
                ? null
                : Border.all(
                    color: scheme.outlineVariant.withValues(alpha: .26),
                    width: .8,
                  ),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: .035),
                blurRadius: 9,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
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
                              fontWeight: FontWeight.w900,
                              fontSize: 13.5,
                            ),
                          ),
                          if (username.isNotEmpty)
                            TextSpan(
                              text: '  @$username',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                                fontSize: 12.5,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                Text(
                  text,
                  softWrap: true,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: isMine ? scheme.onPrimary : scheme.onSurface,
                    fontSize: 15.5,
                    height: 1.32,
                  ),
                ),
                if (time.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isEdited) ...[
                          Text(
                            'edited',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: isMine
                                  ? scheme.onPrimary.withValues(alpha: .72)
                                  : scheme.onSurfaceVariant,
                              fontSize: 9.5,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Text(
                          time,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: isMine
                                ? scheme.onPrimary.withValues(alpha: .82)
                                : scheme.onSurfaceVariant,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Row(
        mainAxisAlignment: isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isMine) ...[
            UserAvatar(name: name, photoUrl: avatarId, radius: 18),
            const SizedBox(width: 8),
          ],
          Flexible(child: bubble),
        ],
      ),
    );
  }
}

class _RoomOwnMessageDialog extends StatelessWidget {
  const _RoomOwnMessageDialog({required this.onSelect});

  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Dialog(
      backgroundColor: scheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 54, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(25),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 17, 18, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Your message',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
            ),
            const SizedBox(height: 9),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: NovynIcon(Icons.edit_rounded, color: scheme.primary),
              title: Text(
                'Edit message',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () => onSelect('edit'),
            ),
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: .45),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: NovynIcon(Icons.delete_outline_rounded, color: scheme.error),
              title: Text(
                'Delete message',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () => onSelect('delete'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoomReportDialog extends StatelessWidget {
  const _RoomReportDialog({required this.onSelect});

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
    final scheme = theme.colorScheme;
    return Dialog(
      backgroundColor: scheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 34, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(27),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(2, 0, 2, 9),
                  child: Text(
                    'Report message',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              ...List.generate(reasons.length, (index) {
                final reason = reasons[index];
                return Column(
                  children: [
                    InkWell(
                      onTap: () => onSelect(reason.$1),
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: double.infinity,
                        height: 53,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Text(
                              reason.$2,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: scheme.onSurface,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (index != reasons.length - 1)
                      Divider(
                        height: 1,
                        thickness: .7,
                        color: scheme.outlineVariant.withValues(alpha: .42),
                      ),
                  ],
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoomOrbitPainter extends CustomPainter {
  const _RoomOrbitPainter({
    required this.accent,
    this.dashed = false,
  });

  final Color accent;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 2;
    final outline = Paint()
      ..color = accent.withValues(alpha: .15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = dashed ? 1.7 : 1.8;

    if (dashed) {
      final circumference = 2 * math.pi * radius;
      const dashLength = 5.0;
      const gapLength = 8.0;
      var distance = 0.0;
      while (distance < circumference) {
        final dashSweep = math.min(
          dashLength / radius,
          (circumference - distance) / radius,
        );
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          distance / radius,
          dashSweep,
          false,
          outline..strokeCap = StrokeCap.round,
        );
        distance += dashLength + gapLength;
      }

      final accentDot = Paint()..color = accent.withValues(alpha: .14);
      final markerPoints = [
        Offset(center.dx - radius * .57, center.dy - radius * .45),
        Offset(center.dx + radius * .68, center.dy - radius * .40),
        Offset(center.dx - radius * .62, center.dy + radius * .58),
        Offset(center.dx + radius * .62, center.dy + radius * .52),
      ];
      for (var index = 0; index < markerPoints.length; index++) {
        canvas.drawCircle(markerPoints[index], index.isEven ? 4.0 : 3.2, accentDot);
        canvas.drawCircle(
          markerPoints[index],
          index.isEven ? 4.0 : 3.2,
          Paint()
            ..color = accent.withValues(alpha: .12)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
    } else {
      canvas.drawCircle(center, radius, outline);
      final dots = Paint()..color = accent.withValues(alpha: .14);
      const count = 190;
      const goldenAngle = 2.399963229728653;
      for (var index = 0; index < count; index++) {
        final distance = math.sqrt((index + .5) / count) * radius * .91;
        final angle = index * goldenAngle;
        final point = Offset(
          center.dx + math.cos(angle) * distance,
          center.dy + math.sin(angle) * distance,
        );
        final dotRadius = 1.15 + (index % 4) * .28;
        canvas.drawCircle(point, dotRadius, dots);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RoomOrbitPainter oldDelegate) =>
      oldDelegate.accent != accent || oldDelegate.dashed != dashed;
}