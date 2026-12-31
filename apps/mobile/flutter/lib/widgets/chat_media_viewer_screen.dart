import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/chat_models.dart';
import 'package:novyn/widgets/novyn_icon.dart';

/// Full-screen, chat-scoped media viewer. The timeline is chronological so
/// horizontal paging naturally moves between older and newer attachments.
class ChatMediaViewerScreen extends StatefulWidget {
  const ChatMediaViewerScreen({
    super.key,
    required this.messages,
    required this.initialIndex,
    required this.senderName,
    required this.loadImageBytes,
    required this.loadVideoFile,
    required this.onDownload,
    required this.onReply,
    required this.onForward,
    required this.onFavorite,
    this.loadOlderMessages,
  });

  final List<Message> messages;
  final int initialIndex;
  final String senderName;
  final Future<Uint8List> Function(Message message) loadImageBytes;
  final Future<File> Function(Message message) loadVideoFile;
  final Future<void> Function(Message message) onDownload;
  final void Function(Message message) onReply;
  final Future<void> Function(Message message) onForward;
  final void Function(Message message) onFavorite;
  final Future<List<Message>> Function()? loadOlderMessages;

  @override
  State<ChatMediaViewerScreen> createState() => _ChatMediaViewerScreenState();
}

class _ChatMediaViewerScreenState extends State<ChatMediaViewerScreen> {
  static const Color _canvas = Color(0xFF160F1D);
  static const Color _mediaSurface = Color(0xFF30243D);
  static const Color _controlSurface = Color(0xFF342B3D);

  late final PageController _pageController;
  late List<Message> _items;
  late int _currentIndex;
  final Map<String, Future<Uint8List>> _imageLoads = <String, Future<Uint8List>>{};

  VideoPlayerController? _videoController;
  Object? _videoError;
  bool _videoLoading = false;
  bool _isFullscreen = false;
  bool _isMuted = false;
  bool _isDownloading = false;
  bool _loadingOlder = false;
  double _playbackSpeed = 1;
  int _videoGeneration = 0;
  String? _lastOlderBoundary;

  Message get _currentMessage => _items[_currentIndex];
  Map<String, dynamic> _attachment(Message message) =>
      message.attachment ?? <String, dynamic>{};

  @override
  void initState() {
    super.initState();
    _items = List<Message>.of(widget.messages)
      ..sort(_compareMessages);
    _currentIndex = widget.initialIndex.clamp(0, math.max(0, _items.length - 1)).toInt();
    _pageController = PageController(initialPage: _currentIndex);
    if (_items.isNotEmpty && _isVideoMessage(_currentMessage)) {
      unawaited(_loadVideoForIndex(_currentIndex));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_tryLoadOlderMessages());
    });
  }

  @override
  void dispose() {
    _videoGeneration++;
    final controller = _videoController;
    if (controller != null) unawaited(controller.dispose());
    _pageController.dispose();
    super.dispose();
  }

  int _compareMessages(Message a, Message b) {
    final byTime = a.createdAt.compareTo(b.createdAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  String _mediaKey(Message message) =>
      message.id.isNotEmpty ? message.id : message.createdAt.microsecondsSinceEpoch.toString();

  bool _isVideoMessage(Message message) {
    final attachment = _attachment(message);
    final kind = attachment['kind']?.toString().toLowerCase() ?? '';
    final mime = attachment['mime']?.toString().toLowerCase() ?? '';
    final name = attachment['name']?.toString().toLowerCase() ?? '';
    final url = attachment['url']?.toString().toLowerCase() ?? '';
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return kind == 'video' ||
        mime.startsWith('video/') ||
        const <String>['.mp4', '.mov', '.webm', '.m4v'].any(
          (extension) => name.endsWith(extension) || path.endsWith(extension),
        );
  }

  Future<void> _loadVideoForIndex(int index) async {
    if (index < 0 || index >= _items.length) return;
    final message = _items[index];
    final shouldPlay = _isVideoMessage(message);
    final generation = ++_videoGeneration;
    final previous = _videoController;
    _videoController = null;
    if (mounted) {
      setState(() {
        _videoLoading = shouldPlay;
        _videoError = null;
        _isMuted = false;
        _playbackSpeed = 1;
      });
    }
    if (previous != null) await previous.dispose();
    if (!shouldPlay || !mounted) return;

    VideoPlayerController? next;
    try {
      final file = await widget.loadVideoFile(message);
      if (!mounted || generation != _videoGeneration) return;
      next = VideoPlayerController.file(file);
      await next.initialize();
      if (!mounted || generation != _videoGeneration) {
        await next.dispose();
        return;
      }
      await next.setLooping(false);
      await next.setVolume(1);
      await next.play();
      if (!mounted || generation != _videoGeneration) {
        await next.dispose();
        return;
      }
      setState(() {
        _videoController = next;
        _videoLoading = false;
      });
    } catch (error) {
      await next?.dispose();
      if (!mounted || generation != _videoGeneration) return;
      setState(() {
        _videoError = error;
        _videoLoading = false;
        _videoController = null;
      });
    }
  }

  void _onPageChanged(int index) {
    if (!mounted || index < 0 || index >= _items.length) return;
    setState(() {
      _currentIndex = index;
      _isFullscreen = false;
    });
    unawaited(_loadVideoForIndex(index));
    if (index <= 1) unawaited(_tryLoadOlderMessages());
  }

  Future<void> _tryLoadOlderMessages() async {
    final loader = widget.loadOlderMessages;
    if (loader == null ||
        _loadingOlder ||
        _items.isEmpty ||
        _currentIndex > 1 ||
        _lastOlderBoundary == _items.first.id) {
      return;
    }

    final boundary = _items.first.id;
    _lastOlderBoundary = boundary;
    final currentId = _currentMessage.id;
    final previousLength = _items.length;
    setState(() => _loadingOlder = true);
    try {
      final updated = await loader();
      if (!mounted || updated.isEmpty) return;
      final merged = <String, Message>{
        for (final item in updated) _mediaKey(item): item,
        for (final item in _items) _mediaKey(item): item,
      }.values.toList()
        ..sort(_compareMessages);
      if (merged.length <= previousLength) return;

      final nextIndex = merged.indexWhere((item) => item.id == currentId);
      setState(() {
        _items = merged;
        _currentIndex = nextIndex >= 0 ? nextIndex : _currentIndex;
        _lastOlderBoundary = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pageController.hasClients) return;
        _pageController.jumpToPage(_currentIndex);
      });
    } catch (_) {
      // Keep the media already loaded in this chat available if older history
      // cannot be reached because the device is offline.
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<Uint8List> _imageBytesFor(Message message) {
    return _imageLoads.putIfAbsent(
      _mediaKey(message),
      () => widget.loadImageBytes(message),
    );
  }

  Widget _buildPhoto(Message message) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = math.min(
      4096,
      (MediaQuery.sizeOf(context).width * dpr * 2).round(),
    ).toInt();
    return FutureBuilder<Uint8List>(
      future: _imageBytesFor(message),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const _MediaMessageState(
            icon: Icons.broken_image_outlined,
            label: 'Could not open this photo',
          );
        }
        if (!snapshot.hasData) {
          return const Center(
            child: SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Colors.white70,
              ),
            ),
          );
        }
        return InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: Image.memory(
            snapshot.data!,
            cacheWidth: cacheWidth,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          ),
        );
      },
    );
  }

  Widget _buildVideo() {
    final controller = _videoController;
    if (_videoError != null) {
      return const _MediaMessageState(
        icon: Icons.video_file_outlined,
        label: 'Could not play this video',
      );
    }
    if (_videoLoading || controller == null || !controller.value.isInitialized) {
      return const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: Colors.white70,
          ),
        ),
      );
    }

    return Center(
      child: AspectRatio(
        aspectRatio: controller.value.aspectRatio > 0
            ? controller.value.aspectRatio
            : 16 / 9,
        child: RepaintBoundary(child: VideoPlayer(controller)),
      ),
    );
  }

  Widget _buildMediaPage(Message message, int index) {
    if (_isVideoMessage(message)) {
      return index == _currentIndex
          ? _buildVideo()
          : const Center(
              child: NovynIcon(
                Icons.play_circle_outline_rounded,
                color: Colors.white70,
                size: 54,
              ),
            );
    }
    return _buildPhoto(message);
  }

  String _formatDuration(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (value.inHours > 0) {
      return value.inHours.toString() + ':' + minutes + ':' + seconds;
    }
    return value.inMinutes.toString() + ':' + seconds;
  }

  Future<void> _togglePlayback() async {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      if (controller.value.isCompleted) {
        await controller.seekTo(Duration.zero);
      }
      await controller.play();
    }
  }

  Future<void> _seekBy(int seconds) async {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    final duration = controller.value.duration;
    final target = controller.value.position + Duration(seconds: seconds);
    await controller.seekTo(
      Duration(milliseconds: target.inMilliseconds.clamp(0, duration.inMilliseconds).toInt()),
    );
  }

  Future<void> _toggleMute() async {
    final controller = _videoController;
    if (controller == null) return;
    final nextMuted = !_isMuted;
    await controller.setVolume(nextMuted ? 0 : 1);
    if (mounted) setState(() => _isMuted = nextMuted);
  }

  Future<void> _cycleSpeed() async {
    final controller = _videoController;
    if (controller == null) return;
    const speeds = <double>[1, 1.25, 1.5, 2];
    final current = speeds.indexOf(_playbackSpeed);
    final next = speeds[(current + 1) % speeds.length];
    await controller.setPlaybackSpeed(next);
    if (mounted) setState(() => _playbackSpeed = next);
  }

  Future<void> _downloadCurrent() async {
    if (_isDownloading) return;
    setState(() => _isDownloading = true);
    try {
      await widget.onDownload(_currentMessage);
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  void _replyToCurrent() {
    final message = _currentMessage;
    Navigator.of(context).pop();
    widget.onReply(message);
  }

  Future<void> _forwardCurrent() async {
    final message = _currentMessage;
    Navigator.of(context).pop();
    await widget.onForward(message);
  }

  void _favoriteCurrent() {
    widget.onFavorite(_currentMessage);
  }

  String _timestamp(DateTime value) {
    final local = value.toLocal();
    final now = DateTime.now();
    final sameDay = local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final yesterdayDate = now.subtract(const Duration(days: 1));
    final yesterday = local.year == yesterdayDate.year &&
        local.month == yesterdayDate.month &&
        local.day == yesterdayDate.day;
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour < 12 ? 'AM' : 'PM';
    final time = hour.toString() + ':' + minute + ' ' + period;
    if (sameDay) return 'Today, ' + time;
    if (yesterday) return 'Yesterday, ' + time;
    const months = <String>[
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return months[local.month - 1] + ' ' + local.day.toString() + ', ' + time;
  }

  Widget _circleButton({
    required Widget child,
    required VoidCallback? onPressed,
    String? tooltip,
    double size = 44,
  }) {
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: _controlSurface.withValues(alpha: .86),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      child: Row(
        children: [
          _circleButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).pop(),
            child: const NovynIcon(Icons.chevron_left_rounded, color: Colors.white, size: 29),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _currentMessage.isFromMe ? 'You' : widget.senderName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _timestamp(_currentMessage.createdAt),
                  style: const TextStyle(
                    color: Color(0xFFC8BED1),
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          _circleButton(
            tooltip: 'Download',
            onPressed: _isDownloading ? null : _downloadCurrent,
            child: _isDownloading
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const NovynIcon(Icons.download_rounded, color: Colors.white, size: 23),
          ),
          const SizedBox(width: 10),
          PopupMenuButton<String>(
            tooltip: 'More options',
            color: _controlSurface,
            icon: const NovynIcon(Icons.more_vert_rounded, color: Colors.white, size: 23),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            onSelected: (value) {
              if (value == 'save') unawaited(_downloadCurrent());
              if (value == 'reply') _replyToCurrent();
              if (value == 'forward') unawaited(_forwardCurrent());
            },
            itemBuilder: (_) => const [
              PopupMenuItem<String>(
                value: 'save',
                child: Row(
                  children: [
                    NovynIcon(Icons.download_rounded, color: Colors.white70, size: 18),
                    SizedBox(width: 10),
                    Text('Save media', style: TextStyle(color: Colors.white)),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'reply',
                child: Row(
                  children: [
                    NovynIcon(Icons.reply_rounded, color: Colors.white70, size: 18),
                    SizedBox(width: 10),
                    Text('Reply', style: TextStyle(color: Colors.white)),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'forward',
                child: Row(
                  children: [
                    NovynIcon(Icons.forward_rounded, color: Colors.white70, size: 18),
                    SizedBox(width: 10),
                    Text('Forward', style: TextStyle(color: Colors.white)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVideoControls(Color accent) {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox(height: 210);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 10),
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final durationMs = math.max(1, value.duration.inMilliseconds);
          final positionMs = value.position.inMilliseconds.clamp(0, durationMs);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _circleButton(
                    size: 58,
                    tooltip: 'Back 10 seconds',
                    onPressed: () => unawaited(_seekBy(-10)),
                    child: const NovynIcon(Icons.replay_10_rounded, color: Colors.white, size: 29),
                  ),
                  const SizedBox(width: 32),
                  Material(
                    color: accent,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => unawaited(_togglePlayback()),
                      child: SizedBox(
                        width: 86,
                        height: 86,
                        child: NovynIcon(
                          value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 38,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 32),
                  _circleButton(
                    size: 58,
                    tooltip: 'Forward 10 seconds',
                    onPressed: () => unawaited(_seekBy(10)),
                    child: const NovynIcon(Icons.forward_10_rounded, color: Colors.white, size: 29),
                  ),
                ],
              ),
              const SizedBox(height: 25),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: accent,
                  inactiveTrackColor: Colors.white38,
                  thumbColor: accent,
                  overlayColor: accent.withValues(alpha: .16),
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                ),
                child: Slider(
                  value: positionMs.toDouble(),
                  min: 0,
                  max: durationMs.toDouble(),
                  onChanged: (value) => controller.seekTo(
                    Duration(milliseconds: value.round()),
                  ),
                ),
              ),
              Row(
                children: [
                  Text(
                    _formatDuration(value.position),
                    style: const TextStyle(
                      color: Color(0xFFC8BED1),
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _formatDuration(value.duration),
                    style: const TextStyle(
                      color: Color(0xFFC8BED1),
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _circleButton(
                    tooltip: _isMuted ? 'Unmute' : 'Mute',
                    onPressed: () => unawaited(_toggleMute()),
                    child: NovynIcon(
                      _isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                      color: Colors.white,
                      size: 23,
                    ),
                  ),
                  _circleButton(
                    tooltip: 'Playback speed',
                    onPressed: () => unawaited(_cycleSpeed()),
                    child: Text(
                      _playbackSpeed.toString() + '×',
                      style: const TextStyle(
                        color: Colors.white,
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  _circleButton(
                    tooltip: _isFullscreen ? 'Exit full screen' : 'Full screen',
                    onPressed: () => setState(() => _isFullscreen = !_isFullscreen),
                    child: NovynIcon(
                      _isFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPhotoDetails(Color accent) {
    final caption = _currentMessage.text.trim();
    final hasCaption = caption.isNotEmpty &&
        caption != '🔒 Encrypted message' &&
        caption != 'Encrypted message';
    final count = _items.length;
    final start = math.max(0, math.min(_currentIndex - 1, count - 4)).toInt();
    final end = math.min(count, start + 4).toInt();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasCaption)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text(
                caption,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          if (count > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var index = start; index < end; index++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Material(
                      color: _controlSurface,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _pageController.animateToPage(
                          index,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                        ),
                        child: Container(
                          width: 52,
                          height: 52,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: index == _currentIndex ? accent : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: Text(
                            (index + 1).toString(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildReplyBar(Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Row(
        children: [
          Expanded(
            child: Material(
              color: _controlSurface,
              borderRadius: BorderRadius.circular(32),
              child: InkWell(
                borderRadius: BorderRadius.circular(32),
                onTap: _replyToCurrent,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  child: Text(
                    'Reply...',
                    style: TextStyle(
                      color: Color(0xFFD3C9DC),
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _circleButton(
            size: 48,
            tooltip: 'Like',
            onPressed: _favoriteCurrent,
            child: const NovynIcon(Icons.favorite_border_rounded, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 10),
          Material(
            color: accent,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => unawaited(_forwardCurrent()),
              child: const SizedBox(
                width: 48,
                height: 48,
                child: NovynIcon(Icons.forward_rounded, color: Colors.white, size: 24),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      return const Scaffold(
        backgroundColor: _canvas,
        body: Center(
          child: Text('No media available', style: TextStyle(color: Colors.white)),
        ),
      );
    }
    final accent = Theme.of(context).colorScheme.primary;
    final currentIsVideo = _isVideoMessage(_currentMessage);

    return Scaffold(
      backgroundColor: _canvas,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                if (!_isFullscreen) _buildHeader(),
                Expanded(
                  child: ColoredBox(
                    color: _mediaSurface,
                    child: PageView.builder(
                      controller: _pageController,
                      itemCount: _items.length,
                      onPageChanged: _onPageChanged,
                      itemBuilder: (context, index) =>
                          Center(child: _buildMediaPage(_items[index], index)),
                    ),
                  ),
                ),
                if (!_isFullscreen && currentIsVideo)
                  _buildVideoControls(accent),
                if (!_isFullscreen && !currentIsVideo)
                  _buildPhotoDetails(accent),
                if (!_isFullscreen) _buildReplyBar(accent),
              ],
            ),
            if (_isFullscreen)
              Positioned(
                top: 10,
                right: 16,
                child: _circleButton(
                  tooltip: 'Exit full screen',
                  onPressed: () => setState(() => _isFullscreen = false),
                  child: const NovynIcon(Icons.fullscreen_exit_rounded, color: Colors.white),
                ),
              ),
            if (_loadingOlder)
              Positioned(
                top: 10,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .52),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'Loading older media',
                      style: TextStyle(color: Colors.white70, fontSize: 11),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MediaMessageState extends StatelessWidget {
  const _MediaMessageState({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          NovynIcon(icon, color: Colors.white70, size: 38),
          const SizedBox(height: 10),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white70,
              fontFamily: 'PlusJakartaSans',
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}
