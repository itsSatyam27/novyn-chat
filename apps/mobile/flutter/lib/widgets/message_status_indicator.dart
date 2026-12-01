import 'package:flutter/material.dart';

/// Small animated receipt pulse used beside the latest message in chat rows
/// and beside outgoing messages in the conversation.
class MessageStatusIndicator extends StatefulWidget {
  const MessageStatusIndicator({
    super.key,
    required this.status,
    this.color = const Color(0xFF718096),
    this.size = 15,
  });

  final String status;
  final Color color;
  final double size;

  @override
  State<MessageStatusIndicator> createState() =>
      _MessageStatusIndicatorState();
}

class _MessageStatusIndicatorState extends State<MessageStatusIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1250),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion && _pulseController.isAnimating) {
      _pulseController.stop();
    } else if (!reduceMotion && !_pulseController.isAnimating) {
      _pulseController.repeat();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status.toLowerCase();
    final isSeen = status == 'seen' || status == 'read';
    final isDelivered = status == 'delivered' || status == 'received';
    final pulseColor = isSeen
        ? const Color(0xFF35B8E5)
        : widget.color;
    final isReducedMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return Semantics(
      label: isSeen
          ? 'Message status: seen'
          : isDelivered
              ? 'Message status: received'
              : 'Message status: sent',
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, _) {
            final phase = isReducedMotion ? 0.5 : _pulseController.value;
            final scale = 0.68 + (phase * 0.76);
            final opacity = isReducedMotion ? 0.0 : (1 - phase) * 0.30;
            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                if (opacity > 0)
                  Opacity(
                    opacity: opacity,
                    child: Transform.scale(
                      scale: scale,
                      child: Container(
                        width: widget.size,
                        height: widget.size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: pulseColor,
                            width: widget.size * .075,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (isSeen)
                  Container(
                    width: widget.size * .88,
                    height: widget.size * .88,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF35B8E5).withValues(alpha: .16),
                      border: Border.all(
                        color: const Color(0xFF35B8E5).withValues(alpha: .86),
                        width: widget.size * .085,
                      ),
                    ),
                  )
                else if (isDelivered)
                  Container(
                    width: widget.size * .48,
                    height: widget.size * .48,
                    decoration: BoxDecoration(
                      color: widget.color,
                      shape: BoxShape.circle,
                    ),
                  )
                else
                  Container(
                    width: widget.size * .58,
                    height: widget.size * .58,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: widget.color,
                        width: widget.size * .12,
                      ),
                    ),
                  ),
                if (isSeen)
                  Container(
                    width: widget.size * .28,
                    height: widget.size * .28,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFF20BFA9),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
