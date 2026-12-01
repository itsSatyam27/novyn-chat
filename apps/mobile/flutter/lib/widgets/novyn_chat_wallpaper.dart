import 'package:flutter/material.dart';

/// A responsive, accent-aware wallpaper used behind the Chats home screen.
///
/// The artwork is painted as vector shapes so it stays crisp at every display
/// size and can follow the active theme accent without loading another bitmap.
class NovynChatWallpaper extends StatelessWidget {
  const NovynChatWallpaper({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _NovynChatWallpaperPainter(
                accent: theme.colorScheme.primary,
                isDark: theme.brightness == Brightness.dark,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _NovynChatWallpaperPainter extends CustomPainter {
  const _NovynChatWallpaperPainter({
    required this.accent,
    required this.isDark,
  });

  final Color accent;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    if (width <= 0 || height <= 0) return;

    final base = isDark ? const Color(0xFF11101C) : const Color(0xFFFCFAFF);
    final tint = Color.lerp(accent, base, isDark ? .76 : .88)!;
    final deepTint = Color.lerp(accent, base, isDark ? .58 : .72)!;

    final background = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [base, tint, const Color(0xFF171426)]
            : [const Color(0xFFFFFDFF), tint, const Color(0xFFF7F1FF)],
        stops: const [0, .52, 1],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, background);

    // Soft accent blooms make the wallpaper feel dimensional without
    // competing with chat text or the navigation dock.
    _drawGlow(
      canvas,
      Offset(width * .96, height * .23),
      width * .62,
      deepTint.withValues(alpha: isDark ? .15 : .20),
    );
    _drawGlow(
      canvas,
      Offset(width * .08, height * .88),
      width * .72,
      accent.withValues(alpha: isDark ? .12 : .13),
    );
    _drawGlow(
      canvas,
      Offset(width * .58, height * .62),
      width * .48,
      tint.withValues(alpha: isDark ? .13 : .34),
    );

    // Broad flowing waves occupy the open lower half of the screen.
    final wavePaint = Paint()..style = PaintingStyle.fill;
    final waveOne = Path()
      ..moveTo(0, height * .72)
      ..cubicTo(width * .24, height * .68, width * .35, height * .86,
          width * .62, height * .82)
      ..cubicTo(width * .78, height * .80, width * .88, height * .70,
          width, height * .67)
      ..lineTo(width, height)
      ..lineTo(0, height)
      ..close();
    wavePaint.color = accent.withValues(alpha: isDark ? .055 : .075);
    canvas.drawPath(waveOne, wavePaint);

    final waveTwo = Path()
      ..moveTo(0, height * .82)
      ..cubicTo(width * .18, height * .78, width * .34, height * .96,
          width * .57, height * .92)
      ..cubicTo(width * .76, height * .89, width * .88, height * .80,
          width, height * .77)
      ..lineTo(width, height)
      ..lineTo(0, height)
      ..close();
    wavePaint.color = deepTint.withValues(alpha: isDark ? .08 : .11);
    canvas.drawPath(waveTwo, wavePaint);

    final waveHighlight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (width * .0035).clamp(1.0, 1.6).toDouble()
      ..color = accent.withValues(alpha: isDark ? .14 : .20);
    final waveLine = Path()
      ..moveTo(-width * .08, height * .84)
      ..cubicTo(width * .20, height * .76, width * .34, height * .98,
          width * .63, height * .91)
      ..cubicTo(width * .80, height * .87, width * .91, height * .76,
          width * 1.06, height * .74);
    canvas.drawPath(waveLine, waveHighlight);

    // Small brand wing near the header, plus a larger watermark in the
    // lower-left area. Both scale with the available viewport.
    _drawWing(
      canvas,
      Offset(width * .63, height * .105),
      width * .25,
      height * .105,
      accent.withValues(alpha: isDark ? .13 : .12),
    );
    _drawWing(
      canvas,
      Offset(width * .19, height * .79),
      width * .48,
      height * .19,
      accent.withValues(alpha: isDark ? .12 : .16),
    );

    _drawChatBubble(
      canvas,
      Rect.fromLTWH(width * .78, height * .37, width * .105, width * .065),
      accent.withValues(alpha: isDark ? .11 : .10),
    );
    _drawChatBubble(
      canvas,
      Rect.fromLTWH(width * .08, height * .58, width * .075, width * .048),
      accent.withValues(alpha: isDark ? .08 : .075),
    );

    final sparklePaint = Paint()
      ..color = accent.withValues(alpha: isDark ? .30 : .31)
      ..style = PaintingStyle.fill;
    final sparkleScale = (width / 390).clamp(.78, 1.35).toDouble();
    final sparkles = <Offset>[
      Offset(width * .78, height * .20),
      Offset(width * .91, height * .49),
      Offset(width * .22, height * .54),
      Offset(width * .70, height * .69),
      Offset(width * .48, height * .94),
      Offset(width * .08, height * .34),
    ];
    for (var i = 0; i < sparkles.length; i++) {
      _drawSparkle(
        canvas,
        sparkles[i],
        (i.isEven ? 5.0 : 3.3) * sparkleScale,
        sparklePaint,
      );
    }
  }

  void _drawGlow(Canvas canvas, Offset center, double radius, Color color) {
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color, color.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  void _drawWing(
    Canvas canvas,
    Offset center,
    double wingWidth,
    double wingHeight,
    Color color,
  ) {
    final left = Path()
      ..moveTo(center.dx, center.dy + wingHeight * .48)
      ..cubicTo(
        center.dx - wingWidth * .18,
        center.dy + wingHeight * .13,
        center.dx - wingWidth * .55,
        center.dy - wingHeight * .26,
        center.dx - wingWidth * .38,
        center.dy - wingHeight * .50,
      )
      ..cubicTo(
        center.dx - wingWidth * .08,
        center.dy - wingHeight * .43,
        center.dx - wingWidth * .04,
        center.dy - wingHeight * .05,
        center.dx,
        center.dy + wingHeight * .48,
      )
      ..close();
    final right = Path()
      ..moveTo(center.dx, center.dy + wingHeight * .48)
      ..cubicTo(
        center.dx + wingWidth * .18,
        center.dy + wingHeight * .13,
        center.dx + wingWidth * .55,
        center.dy - wingHeight * .26,
        center.dx + wingWidth * .38,
        center.dy - wingHeight * .50,
      )
      ..cubicTo(
        center.dx + wingWidth * .08,
        center.dy - wingHeight * .43,
        center.dx + wingWidth * .04,
        center.dy - wingHeight * .05,
        center.dx,
        center.dy + wingHeight * .48,
      )
      ..close();

    final fill = Paint()..color = color;
    canvas.drawPath(left, fill);
    canvas.drawPath(right, fill);

    final detail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (wingWidth * .012).clamp(1.0, 2.0).toDouble()
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: color.a * .62);
    final leftLine = Path()
      ..moveTo(center.dx, center.dy + wingHeight * .32)
      ..quadraticBezierTo(
        center.dx - wingWidth * .20,
        center.dy + wingHeight * .02,
        center.dx - wingWidth * .31,
        center.dy - wingHeight * .27,
      );
    final rightLine = Path()
      ..moveTo(center.dx, center.dy + wingHeight * .32)
      ..quadraticBezierTo(
        center.dx + wingWidth * .20,
        center.dy + wingHeight * .02,
        center.dx + wingWidth * .31,
        center.dy - wingHeight * .27,
      );
    canvas.drawPath(leftLine, detail);
    canvas.drawPath(rightLine, detail);
  }

  void _drawChatBubble(Canvas canvas, Rect rect, Color color) {
    final bubble = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.height * .34),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = color;
    canvas.drawRRect(bubble, paint);
    final dotPaint = Paint()..color = color;
    final dotRadius = rect.height * .055;
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(
        Offset(rect.left + rect.width * (.37 + i * .15), rect.center.dy),
        dotRadius,
        dotPaint,
      );
    }
  }

  void _drawSparkle(Canvas canvas, Offset center, double radius, Paint paint) {
    final path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(center.dx + radius * .13, center.dy - radius * .13,
          center.dx + radius, center.dy)
      ..quadraticBezierTo(center.dx + radius * .13, center.dy + radius * .13,
          center.dx, center.dy + radius)
      ..quadraticBezierTo(center.dx - radius * .13, center.dy + radius * .13,
          center.dx - radius, center.dy)
      ..quadraticBezierTo(center.dx - radius * .13, center.dy - radius * .13,
          center.dx, center.dy - radius)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _NovynChatWallpaperPainter oldDelegate) {
    return oldDelegate.accent != accent || oldDelegate.isDark != isDark;
  }
}
