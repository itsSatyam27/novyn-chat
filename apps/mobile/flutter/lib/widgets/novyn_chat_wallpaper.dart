import 'package:flutter/material.dart';

/// The app-wide Novyn wallpaper. Artwork is drawn as responsive vectors so
/// the brand wings, clouds, ribbon and skyline stay sharp on every display and
/// can be recoloured from the active theme accent.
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
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final base = isDark
        ? const Color(0xFF0E0D18)
        : const Color(0xFFF9F6FF);
    final upper = isDark
        ? Color.lerp(base, accent, .10)!
        : Color.lerp(const Color(0xFFFFFDFF), accent, .055)!;
    final middle = isDark
        ? Color.lerp(const Color(0xFF17142A), accent, .14)!
        : Color.lerp(const Color(0xFFF0E9FF), accent, .16)!;
    final lower = isDark
        ? Color.lerp(const Color(0xFF211B3B), accent, .17)!
        : Color.lerp(const Color(0xFFE1D5FF), accent, .23)!;
    final art = accent.withValues(alpha: isDark ? .18 : .20);
    final artSoft = accent.withValues(alpha: isDark ? .095 : .115);
    final artLine = accent.withValues(alpha: isDark ? .20 : .25);

    final background = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [upper, middle, lower],
        stops: const [0, .48, 1],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, background);

    // Soft light blooms add depth without washing out text or cards.
    _drawGlow(
      canvas,
      Offset(w * .12, h * .10),
      w * .72,
      Colors.white.withValues(alpha: isDark ? .035 : .70),
    );
    _drawGlow(
      canvas,
      Offset(w * .93, h * .69),
      w * .68,
      accent.withValues(alpha: isDark ? .12 : .20),
    );
    _drawGlow(
      canvas,
      Offset(w * .28, h * .91),
      w * .75,
      accent.withValues(alpha: isDark ? .14 : .17),
    );

    _drawUpperSweep(canvas, w, h, artSoft);
    _drawCloudLayers(canvas, w, h, artSoft);
    _drawRibbon(canvas, w, h, accent, art);
    _drawCastle(canvas, w, h, art, artLine);

    // A small brand mark near the header and the large lower-left watermark
    // mirror the composition of Novyn's reference wallpaper.
    _drawWing(
      canvas,
      Offset(w * .57, h * .135),
      w * .29,
      h * .125,
      accent.withValues(alpha: isDark ? .11 : .135),
      veinColor: accent.withValues(alpha: isDark ? .10 : .16),
    );
    _drawWing(
      canvas,
      Offset(w * .205, h * .835),
      w * .62,
      h * .275,
      accent.withValues(alpha: isDark ? .13 : .19),
      veinColor: accent.withValues(alpha: isDark ? .13 : .23),
    );

    _drawOrbitLines(canvas, w, h, artLine);
    _drawSparkles(canvas, w, h, accent, artLine);
  }

  void _drawGlow(Canvas canvas, Offset center, double radius, Color color) {
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color, color.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  void _drawUpperSweep(Canvas canvas, double w, double h, Color color) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(w * .42, 0)
      ..cubicTo(w * .31, h * .09, w * .19, h * .14, 0, h * .20)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawCloudLayers(Canvas canvas, double w, double h, Color color) {
    final back = Path()
      ..moveTo(0, h * .63)
      ..cubicTo(w * .20, h * .60, w * .27, h * .74, w * .48, h * .73)
      ..cubicTo(w * .68, h * .72, w * .74, h * .58, w, h * .60)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      back,
      Paint()..color = color.withValues(alpha: color.a * .78),
    );

    final front = Path()
      ..moveTo(0, h * .79)
      ..cubicTo(w * .13, h * .73, w * .25, h * .82, w * .40, h * .86)
      ..cubicTo(w * .60, h * .91, w * .76, h * .80, w, h * .73)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      front,
      Paint()..color = color.withValues(alpha: color.a * 1.12),
    );

    final cloudHighlight = Path()
      ..moveTo(-w * .05, h * .79)
      ..cubicTo(w * .16, h * .72, w * .30, h * .87, w * .48, h * .88)
      ..cubicTo(w * .67, h * .89, w * .82, h * .76, w * 1.05, h * .70);
    canvas.drawPath(
      cloudHighlight,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (w * .005).clamp(1.0, 2.2).toDouble()
        ..color = Colors.white.withValues(alpha: isDark ? .07 : .30),
    );
  }

  void _drawRibbon(
    Canvas canvas,
    double w,
    double h,
    Color accent,
    Color color,
  ) {
    final ribbon = Path()
      ..moveTo(-w * .14, h * .84)
      ..cubicTo(w * .13, h * .69, w * .29, h * .70, w * .48, h * .73)
      ..cubicTo(w * .71, h * .76, w * .85, h * .61, w * 1.12, h * .54)
      ..lineTo(w * 1.12, h * .66)
      ..cubicTo(w * .89, h * .75, w * .73, h * .89, w * .49, h * .85)
      ..cubicTo(w * .28, h * .81, w * .13, h * .79, -w * .14, h * .94)
      ..close();
    canvas.drawPath(
      ribbon,
      Paint()..color = color.withValues(alpha: color.a * .78),
    );

    final edge = Path()
      ..moveTo(-w * .12, h * .84)
      ..cubicTo(w * .13, h * .70, w * .30, h * .72, w * .49, h * .76)
      ..cubicTo(w * .72, h * .79, w * .88, h * .62, w * 1.10, h * .55);
    canvas.drawPath(
      edge,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (w * .004).clamp(1.0, 2.0).toDouble()
        ..strokeCap = StrokeCap.round
        ..color = accent.withValues(alpha: isDark ? .12 : .20),
    );
  }

  void _drawCastle(
    Canvas canvas,
    double w,
    double h,
    Color fill,
    Color detailColor,
  ) {
    final x = w * .84;
    final baseline = h * .685;
    final castleW = w * .34;
    final castleH = h * .18;
    final left = x - castleW * .50;
    final right = x + castleW * .50;
    final roofPaint = Paint()..color = fill.withValues(alpha: fill.a * .82);

    // Floating island / cloud beneath the skyline.
    final island = Path()
      ..moveTo(left - castleW * .14, baseline + castleH * .13)
      ..cubicTo(left, baseline - castleH * .04, x - castleW * .20,
          baseline + castleH * .01, x, baseline - castleH * .015)
      ..cubicTo(x + castleW * .18, baseline - castleH * .06, right,
          baseline + castleH * .04, right + castleW * .16,
          baseline + castleH * .13)
      ..close();
    canvas.drawPath(island, roofPaint);

    final silhouette = Path()
      ..moveTo(left, baseline)
      ..lineTo(left, baseline - castleH * .54)
      ..lineTo(left + castleW * .12, baseline - castleH * .54)
      ..lineTo(left + castleW * .12, baseline - castleH * .82)
      ..lineTo(left + castleW * .20, baseline - castleH)
      ..lineTo(left + castleW * .28, baseline - castleH * .82)
      ..lineTo(left + castleW * .28, baseline - castleH * .54)
      ..lineTo(x - castleW * .13, baseline - castleH * .54)
      ..lineTo(x - castleW * .13, baseline - castleH * .86)
      ..lineTo(x, baseline - castleH * 1.13)
      ..lineTo(x + castleW * .13, baseline - castleH * .86)
      ..lineTo(x + castleW * .13, baseline - castleH * .54)
      ..lineTo(right - castleW * .28, baseline - castleH * .54)
      ..lineTo(right - castleW * .28, baseline - castleH * .82)
      ..lineTo(right - castleW * .20, baseline - castleH)
      ..lineTo(right - castleW * .12, baseline - castleH * .82)
      ..lineTo(right - castleW * .12, baseline - castleH * .54)
      ..lineTo(right, baseline - castleH * .54)
      ..lineTo(right, baseline)
      ..close();
    canvas.drawPath(silhouette, roofPaint);

    final body = Path()
      ..moveTo(left - castleW * .04, baseline)
      ..lineTo(left - castleW * .04, baseline - castleH * .30)
      ..cubicTo(x - castleW * .18, baseline - castleH * .41,
          x + castleW * .17, baseline - castleH * .41,
          right + castleW * .04, baseline - castleH * .30)
      ..lineTo(right + castleW * .04, baseline)
      ..close();
    canvas.drawPath(body, roofPaint);

    final windows = Paint()
      ..color = detailColor.withValues(alpha: detailColor.a * .8);
    for (final offset in <Offset>[
      Offset(left + castleW * .17, baseline - castleH * .40),
      Offset(x - castleW * .035, baseline - castleH * .36),
      Offset(right - castleW * .21, baseline - castleH * .40),
      Offset(x - castleW * .035, baseline - castleH * .78),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: offset,
            width: castleW * .035,
            height: castleH * .09,
          ),
          Radius.circular(castleW * .018),
        ),
        windows,
      );
    }
  }

  void _drawWing(
    Canvas canvas,
    Offset center,
    double wingWidth,
    double wingHeight,
    Color color, {
    required Color veinColor,
  }) {
    final left = Path()
      ..moveTo(center.dx, center.dy + wingHeight * .47)
      ..cubicTo(
        center.dx - wingWidth * .16,
        center.dy + wingHeight * .13,
        center.dx - wingWidth * .53,
        center.dy - wingHeight * .18,
        center.dx - wingWidth * .36,
        center.dy - wingHeight * .50,
      )
      ..cubicTo(
        center.dx - wingWidth * .10,
        center.dy - wingHeight * .42,
        center.dx - wingWidth * .04,
        center.dy - wingHeight * .04,
        center.dx,
        center.dy + wingHeight * .47,
      )
      ..close();
    final right = Path()
      ..moveTo(center.dx, center.dy + wingHeight * .47)
      ..cubicTo(
        center.dx + wingWidth * .16,
        center.dy + wingHeight * .13,
        center.dx + wingWidth * .53,
        center.dy - wingHeight * .18,
        center.dx + wingWidth * .36,
        center.dy - wingHeight * .50,
      )
      ..cubicTo(
        center.dx + wingWidth * .10,
        center.dy - wingHeight * .42,
        center.dx + wingWidth * .04,
        center.dy - wingHeight * .04,
        center.dx,
        center.dy + wingHeight * .47,
      )
      ..close();

    final shadow = Paint()
      ..color = color.withValues(alpha: color.a * .32);
    canvas.drawPath(left.shift(Offset(0, wingHeight * .025)), shadow);
    canvas.drawPath(right.shift(Offset(0, wingHeight * .025)), shadow);
    final fill = Paint()..color = color;
    canvas.drawPath(left, fill);
    canvas.drawPath(right, fill);

    final detail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (wingWidth * .009).clamp(1.0, 2.1).toDouble()
      ..strokeCap = StrokeCap.round
      ..color = veinColor;
    final leftVein = Path()
      ..moveTo(center.dx, center.dy + wingHeight * .35)
      ..quadraticBezierTo(
        center.dx - wingWidth * .19,
        center.dy + wingHeight * .03,
        center.dx - wingWidth * .30,
        center.dy - wingHeight * .32,
      );
    final rightVein = Path()
      ..moveTo(center.dx, center.dy + wingHeight * .35)
      ..quadraticBezierTo(
        center.dx + wingWidth * .19,
        center.dy + wingHeight * .03,
        center.dx + wingWidth * .30,
        center.dy - wingHeight * .32,
      );
    canvas.drawPath(leftVein, detail);
    canvas.drawPath(rightVein, detail);
  }

  void _drawOrbitLines(Canvas canvas, double w, double h, Color color) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * .005).clamp(1.0, 2.0).toDouble()
      ..color = color
      ..strokeCap = StrokeCap.round;
    final orbit = Path()
      ..moveTo(-w * .12, h * .73)
      ..cubicTo(w * .12, h * .66, w * .26, h * .76, w * .42, h * .82);
    canvas.drawPath(orbit, paint);
    final second = Path()
      ..moveTo(w * .69, h * .79)
      ..cubicTo(w * .80, h * .71, w * .92, h * .67, w * 1.08, h * .64);
    canvas.drawPath(second, paint);
  }

  void _drawSparkles(Canvas canvas, double w, double h, Color accent, Color line) {
    final sparklePaint = Paint()
      ..color = accent.withValues(alpha: isDark ? .32 : .40);
    final scale = (w / 390).clamp(.72, 1.45).toDouble();
    final points = <Offset>[
      Offset(w * .67, h * .245),
      Offset(w * .86, h * .44),
      Offset(w * .10, h * .49),
      Offset(w * .71, h * .56),
      Offset(w * .49, h * .92),
      Offset(w * .91, h * .88),
      Offset(w * .30, h * .68),
    ];
    for (var i = 0; i < points.length; i++) {
      _drawSparkle(
        canvas,
        points[i],
        (i.isEven ? 5.3 : 3.4) * scale,
        sparklePaint,
      );
    }

    final dots = Paint()..color = line.withValues(alpha: line.a * .75);
    for (final point in <Offset>[
      Offset(w * .08, h * .31),
      Offset(w * .90, h * .32),
      Offset(w * .56, h * .47),
      Offset(w * .77, h * .94),
    ]) {
      canvas.drawCircle(point, 2.1 * scale, dots);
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
  bool shouldRepaint(covariant _NovynChatWallpaperPainter oldDelegate) =>
      oldDelegate.accent != accent || oldDelegate.isDark != isDark;
}
