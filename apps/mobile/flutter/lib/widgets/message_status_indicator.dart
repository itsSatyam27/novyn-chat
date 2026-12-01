import 'package:flutter/material.dart';

/// Compact delivery state for outgoing messages.
///
/// sent      -> hollow ring
/// delivered -> solid dot
/// seen      -> teal center with a blue pulse/halo
class MessageStatusIndicator extends StatelessWidget {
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
  Widget build(BuildContext context) {
    switch (status) {
      case 'seen':
        return Semantics(
          label: 'Message status: seen',
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: size * .96,
                    height: size * .96,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF35B8E5).withValues(alpha: .18),
                      border: Border.all(
                        color: const Color(0xFF35B8E5).withValues(alpha: .78),
                        width: size * .085,
                      ),
                    ),
                  ),
                  Container(
                    width: size * .56,
                    height: size * .56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF35C9C0).withValues(alpha: .42),
                    ),
                  ),
                  Container(
                    width: size * .27,
                    height: size * .27,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFF20BFA9),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      case 'delivered':
        return Semantics(
          label: 'Message status: delivered',
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Container(
                width: size * .52,
                height: size * .52,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        );
      case 'sent':
      default:
        return Semantics(
          label: 'Message status: sent',
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Container(
                width: size * .62,
                height: size * .62,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: color,
                    width: size * .12,
                  ),
                ),
              ),
            ),
          ),
        );
    }
  }
}
