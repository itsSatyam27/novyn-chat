import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:novyn/widgets/novyn_icon.dart';

/// Full-screen player for chat videos after the message's authenticated media
/// loader has resolved and, when needed, decrypted the local file.
class ChatVideoPlayerScreen extends StatefulWidget {
  const ChatVideoPlayerScreen({
    super.key,
    required this.title,
    required this.loadFile,
  });

  final String title;
  final Future<File> Function() loadFile;

  @override
  State<ChatVideoPlayerScreen> createState() => _ChatVideoPlayerScreenState();
}

class _ChatVideoPlayerScreenState extends State<ChatVideoPlayerScreen> {
  VideoPlayerController? _controller;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initializePlayer();
  }

  Future<void> _initializePlayer() async {
    VideoPlayerController? controller;
    try {
      final file = await widget.loadFile();
      if (!mounted) return;

      controller = VideoPlayerController.file(file);
      _controller = controller;
      await controller.initialize();
      if (!mounted) return;

      await controller.setLooping(false);
      // Start the native texture before exposing the player widget. Showing a
      // newly initialized but not-yet-playing texture caused a brief black
      // frame on some devices when older clips were opened.
      await controller.play();
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (error) {
      await controller?.dispose();
      if (!mounted) return;
      setState(() {
        _controller = null;
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    final controller = _controller;
    if (controller != null) {
      controller.dispose();
    }
    super.dispose();
  }

  String _formatDuration(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hours = value.inHours;
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      body: Center(
        child: _loading
            ? const CircularProgressIndicator(color: Colors.white)
            : _error != null || controller == null
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const NovynIcon(
                          Icons.video_file_outlined,
                          color: Colors.white70,
                          size: 42,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Could not play this video.',
                          style: TextStyle(color: Colors.white, fontSize: 16),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _error.toString(),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  )
                : SafeArea(
                    child: Column(
                      children: [
                        Expanded(
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: controller.value.aspectRatio > 0
                                  ? controller.value.aspectRatio
                                  : 16 / 9,
                              child: RepaintBoundary(
                                child: VideoPlayer(controller),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                          child: Column(
                            children: [
                              VideoProgressIndicator(
                                controller,
                                allowScrubbing: true,
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                colors: const VideoProgressColors(
                                  playedColor: Colors.white,
                                  bufferedColor: Colors.white38,
                                  backgroundColor: Colors.white24,
                                ),
                              ),
                              ValueListenableBuilder<VideoPlayerValue>(
                                valueListenable: controller,
                                builder: (context, value, _) => Row(
                                  children: [
                                    Text(
                                      _formatDuration(value.position),
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                      ),
                                    ),
                                    const Spacer(),
                                    IconButton(
                                      tooltip: value.isPlaying ? 'Pause' : 'Play',
                                      color: Colors.white,
                                      onPressed: () async {
                                        if (value.isPlaying) {
                                          await controller.pause();
                                        } else {
                                          if (value.isCompleted) {
                                            await controller.seekTo(Duration.zero);
                                          }
                                          await controller.play();
                                        }
                                      },
                                      icon: NovynIcon(
                                        value.isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        size: 30,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      _formatDuration(value.duration),
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }
}
