import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Heart-shaped delivery receipts shared by outgoing chat bubbles and the
/// Chats list preview.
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
  State<MessageStatusIndicator> createState() => _MessageStatusIndicatorState();
}

class _MessageStatusIndicatorState extends State<MessageStatusIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _popController;
  late final Animation<double> _popScale;
  bool _animationsDisabled = false;

  String get _normalizedStatus => widget.status.trim().toLowerCase();
  bool get _isSeen => _normalizedStatus == 'seen' || _normalizedStatus == 'read';

  @override
  void initState() {
    super.initState();
    _popController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _popScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: .82, end: 1.10)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 65,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.10, end: 1)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 35,
      ),
    ]).animate(_popController);

    if (_isSeen) {
      _popController.forward();
    } else {
      _popController.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animationsDisabled =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_animationsDisabled) _popController.value = 1;
  }

  @override
  void didUpdateWidget(covariant MessageStatusIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasSeen = oldWidget.status.trim().toLowerCase() == 'seen' ||
        oldWidget.status.trim().toLowerCase() == 'read';
    if (_isSeen && !wasSeen && !_animationsDisabled) {
      _popController.forward(from: 0);
    } else if (_animationsDisabled) {
      _popController.value = 1;
    }
  }

  @override
  void dispose() {
    _popController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = _normalizedStatus;
    final isSending = status == 'sending';
    final isSeen = _isSeen;
    final isDelivered = status == 'delivered' || status == 'received';
    final label = isSending
        ? 'sending'
        : isSeen
            ? 'seen'
            : isDelivered
                ? 'delivered'
                : 'sent';
    final width = widget.size * (isDelivered || isSeen ? 1.48 : 1.0);
    final icon = CustomPaint(
      size: Size(width, widget.size),
      painter: _HeartReceiptPainter(
        status: isSending
            ? 'sending'
            : isSeen
                ? 'seen'
                : isDelivered
                    ? 'delivered'
                    : 'sent',
        mutedColor: widget.color,
      ),
    );

    return Semantics(
      label: 'Message status: $label',
      child: isSeen
          ? ScaleTransition(
              scale: _popScale,
              child: SizedBox(width: width, height: widget.size, child: icon),
            )
          : SizedBox(width: width, height: widget.size, child: icon),
    );
  }
}

class _HeartReceiptPainter extends CustomPainter {
  const _HeartReceiptPainter({
    required this.status,
    required this.mutedColor,
  });

  final String status;
  final Color mutedColor;

  static const Color _violet = Color(0xFF6849E8);
  static const Color _pink = Color(0xFFFF568D);

  Path _heart(Rect rect) {
    final x = rect.left;
    final y = rect.top;
    final w = rect.width;
    final h = rect.height;
    return Path()
      ..moveTo(x + w * .5, y + h * .91)
      ..cubicTo(x + w * .42, y + h * .82, x + w * .07, y + h * .56,
          x + w * .07, y + h * .31)
      ..cubicTo(x + w * .07, y + h * .13, x + w * .22, y + h * .035,
          x + w * .38, y + h * .035)
      ..cubicTo(x + w * .45, y + h * .035, x + w * .49, y + h * .09,
          x + w * .5, y + h * .17)
      ..cubicTo(x + w * .51, y + h * .09, x + w * .55, y + h * .035,
          x + w * .62, y + h * .035)
      ..cubicTo(x + w * .78, y + h * .035, x + w * .93, y + h * .13,
          x + w * .93, y + h * .31)
      ..cubicTo(x + w * .93, y + h * .56, x + w * .58, y + h * .82,
          x + w * .5, y + h * .91)
      ..close();
  }

  void _drawDottedHeart(Canvas canvas, Path path, Paint paint, double step) {
    for (final metric in path.computeMetrics()) {
      for (var distance = 0.0; distance < metric.length; distance += step) {
        final point = metric.getTangentForOffset(distance)?.position;
        if (point != null) {
          canvas.drawCircle(point, paint.strokeWidth * .53, paint);
        }
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final height = size.height;
    final stroke = math.max(1.15, height * .085).toDouble();
    final isDouble = status == 'delivered' || status == 'seen';
    final heartWidth = height * .94;
    final left = Rect.fromLTWH(0, height * .025, heartWidth, height * .95);
    final right = left.shift(Offset(height * .40, 0));

    if (status == 'sending') {
      final path = _heart(left);
      final paint = Paint()
        ..color = mutedColor.withValues(alpha: .82)
        ..style = PaintingStyle.fill
        ..strokeWidth = stroke;
      _drawDottedHeart(canvas, path, paint, math.max(2.3, height * .19).toDouble());
      return;
    }

    if (status == 'seen') {
      final back = Paint()
        ..color = _violet
        ..style = PaintingStyle.fill;
      final front = Paint()
        ..color = _pink
        ..style = PaintingStyle.fill;
      final whiteOutline = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.1, height * .075).toDouble()
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(_heart(left), back);
      canvas.drawPath(_heart(right), front);
      canvas.drawPath(_heart(right), whiteOutline);
      return;
    }

    final outline = Paint()
      ..color = mutedColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    if (isDouble) {
      canvas.drawPath(_heart(left), outline);
      canvas.drawPath(_heart(right), outline);
    } else {
      canvas.drawPath(_heart(left), outline);
    }
  }

  @override
  bool shouldRepaint(covariant _HeartReceiptPainter oldDelegate) =>
      oldDelegate.status != status || oldDelegate.mutedColor != mutedColor;
}
