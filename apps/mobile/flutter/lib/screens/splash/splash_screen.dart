import 'dart:ui' show FontVariation;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/auth_service.dart';
import '../auth/auth_screen.dart';
import '../main_screen.dart';
import 'package:novyn/widgets/novyn_icon.dart';

/// Branded splash based on the supplied Novyn heart artwork.
/// Session restoration and destination routing remain unchanged.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.minDuration = const Duration(milliseconds: 450),
  });

  final Duration minDuration;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

const _bg = Color(0xFFF4F0FF);
const _purple = Color(0xFF6846F5);
const _wordmark = Color(0xFF5133CF);
const _muted = Color(0xFF6E5CA9);
const _pink = Color(0xFFFF8EAF);
const _lilac = Color(0xFFB69DFF);
const _gold = Color(0xFFFFC64B);

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations) {
      _intro.value = 1;
    } else {
      _intro.forward();
    }
    _boot();
  }

  Future<void> _waitForSessionResolution(AuthService auth) async {
    while (mounted && !auth.authReady) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  Future<void> _boot() async {
    final auth = context.read<AuthService>();
    await Future.wait<void>([
      _waitForSessionResolution(auth),
      Future<void>.delayed(widget.minDuration),
    ]);
    if (!mounted || !auth.authReady) return;

    final destination =
        auth.isLoggedIn ? const MainScreen() : const AuthScreen();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (context, animation, secondaryAnimation) => destination,
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: _bg,
        statusBarIconBrightness: Brightness.dark,
        systemNavigationBarColor: _bg,
        systemNavigationBarIconBrightness: Brightness.dark,
        systemNavigationBarDividerColor: _bg,
      ),
      child: _SplashCanvas(animation: _intro),
    );
  }
}

class _SplashCanvas extends StatelessWidget {
  const _SplashCanvas({required this.animation});
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: Center(
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: 390,
            height: 844,
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final progress =
                    Curves.easeOutCubic.transform(animation.value);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(
                      painter: _SplashPainter(logoScale: .94 + .06 * progress),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 470,
                      child: Opacity(
                        opacity: progress,
                        child: Transform.translate(
                          offset: Offset(0, 12 * (1 - progress)),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Novyn',
                                style: TextStyle(
                                  fontFamily: 'ShantellSans',
                                  fontVariations: const [
                                    FontVariation('wght', 800),
                                  ],
                                  fontSize: 42,
                                  height: 1.05,
                                  letterSpacing: -.9,
                                  color: _wordmark,
                                ),
                              ),
                              const SizedBox(height: 9),
                              Text(
                                'Dil se dil tak',
                                style: TextStyle(
                                  fontFamily: 'ShantellSans',
                                  fontVariations: const [
                                    FontVariation('wght', 500),
                                  ],
                                  fontSize: 19,
                                  height: 1.15,
                                  color: _muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 30,
                      child: Opacity(
                        opacity: progress,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'made with',
                              style: TextStyle(
                                fontFamily: 'ShantellSans',
                                fontVariations: const [
                                  FontVariation('wght', 500),
                                ],
                                fontSize: 15,
                                color: _muted,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const NovynIcon(Icons.favorite_rounded,
                                size: 20, color: _pink),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SplashPainter extends CustomPainter {
  const _SplashPainter({required this.logoScale});
  final double logoScale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(_bg, BlendMode.src);
    _drawTopTrail(canvas);
    _drawSparkles(canvas);
    canvas.drawCircle(
      const Offset(195, 350),
      98,
      Paint()..color = const Color(0xFFE9E1FF),
    );
    _drawBrandMark(canvas);
    _drawSideIcons(canvas);
    _drawWaves(canvas);
    _drawBottomTrail(canvas);
  }

  void _drawBrandMark(Canvas canvas) {
    canvas.save();
    // The path bounds are x=35..492 and y=38..470. Center their actual
    // geometric midpoint (263.5, 254) on the medallion center (195, 350).
    // Keep the original effective scale (.24 * 1.3) so only placement changes.
    final scale = .24 * 1.3 * logoScale;
    canvas.translate(195 - 263.5 * scale, 350 - 254 * scale);
    canvas.scale(scale);

    final upper = Path()
      ..moveTo(205, 207)
      ..cubicTo(185, 180, 175, 135, 185, 100)
      ..cubicTo(195, 60, 235, 38, 275, 50)
      ..cubicTo(305, 60, 322, 90, 330, 115)
      ..cubicTo(355, 82, 410, 70, 450, 98)
      ..cubicTo(492, 130, 485, 195, 435, 238)
      ..cubicTo(405, 262, 375, 276, 345, 288);
    final lower = Path()
      ..moveTo(180, 268)
      ..cubicTo(150, 235, 105, 232, 75, 255)
      ..cubicTo(35, 285, 35, 345, 85, 395)
      ..cubicTo(130, 440, 190, 465, 238, 470)
      ..cubicTo(300, 440, 345, 370, 345, 290)
      ..cubicTo(345, 228, 285, 188, 235, 200)
      ..cubicTo(205, 208, 190, 235, 180, 268)
      ..close();
    final rays = Path()
      ..moveTo(106, 98)
      ..lineTo(122, 122)
      ..moveTo(72, 188)
      ..lineTo(100, 175)
      ..moveTo(402, 330)
      ..lineTo(430, 316)
      ..moveTo(382, 388)
      ..lineTo(398, 414);
    final stroke = Paint()
      ..color = _purple
      ..style = PaintingStyle.stroke
      ..strokeWidth = 48
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(upper, stroke)
      ..drawPath(lower, stroke)
      ..drawPath(rays, stroke);
    canvas.restore();
  }

  void _drawTopTrail(Canvas canvas) {
    final path = Path()
      ..moveTo(91, 153)
      ..cubicTo(130, 95, 219, 91, 274, 161)
      ..cubicTo(289, 180, 300, 203, 309, 226);
    _dotted(canvas, path, const Color(0xFFB9A4FF), 1.8, 8.5);
    _heart(canvas, const Offset(79, 157), 34, _pink);
    _heart(canvas, const Offset(310, 230), 43, const Color(0xFF8E70FF));
    canvas.drawCircle(const Offset(48, 118), 3, Paint()..color = _lilac);
    canvas.drawCircle(const Offset(350, 160), 3, Paint()..color = _gold);
    canvas.drawCircle(const Offset(214, 108), 3.5, Paint()..color = _pink);
  }

  void _drawBottomTrail(Canvas canvas) {
    final path = Path()
      ..moveTo(86, 720)
      ..cubicTo(132, 777, 257, 785, 310, 709);
    _dotted(canvas, path, const Color(0xFFB9A4FF), 1.8, 9);
    _heart(canvas, const Offset(73, 716), 34, const Color(0xFF8E70FF));
    _heart(canvas, const Offset(319, 704), 43, _pink);
  }

  void _dotted(Canvas canvas, Path path, Color color, double radius,
      double spacing) {
    final paint = Paint()..color = color;
    for (final metric in path.computeMetrics()) {
      for (double d = 0; d < metric.length; d += spacing) {
        final tangent = metric.getTangentForOffset(d);
        if (tangent != null) canvas.drawCircle(tangent.position, radius, paint);
      }
    }
  }

  void _heart(Canvas canvas, Offset c, double s, Color color) {
    final path = Path()
      ..moveTo(c.dx, c.dy + s * .48)
      ..cubicTo(c.dx - s * .82, c.dy - s * .02,
          c.dx - s * .58, c.dy - s * .72, c.dx - s * .14, c.dy - s * .62)
      ..cubicTo(c.dx + s * .05, c.dy - s * .58,
          c.dx + s * .11, c.dy - s * .36, c.dx + s * .17, c.dy - s * .27)
      ..cubicTo(c.dx + s * .45, c.dy - s * .72,
          c.dx + s * .91, c.dy - s * .48, c.dx + s * .83, c.dy - s * .02)
      ..cubicTo(c.dx + s * .78, c.dy + s * .26,
          c.dx + s * .35, c.dy + s * .55, c.dx, c.dy + s * .72)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _sparkle(Canvas canvas, Offset c, double r, Color color) {
    final path = Path()
      ..moveTo(c.dx, c.dy - r)
      ..cubicTo(c.dx + r * .18, c.dy - r * .18,
          c.dx + r * .18, c.dy - r * .18, c.dx + r, c.dy)
      ..cubicTo(c.dx + r * .18, c.dy + r * .18,
          c.dx + r * .18, c.dy + r * .18, c.dx, c.dy + r)
      ..cubicTo(c.dx - r * .18, c.dy + r * .18,
          c.dx - r * .18, c.dy + r * .18, c.dx - r, c.dy)
      ..cubicTo(c.dx - r * .18, c.dy - r * .18,
          c.dx - r * .18, c.dy - r * .18, c.dx, c.dy - r)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawSparkles(Canvas canvas) {
    _sparkle(canvas, const Offset(138, 53), 11, _lilac);
    _sparkle(canvas, const Offset(316, 96), 15, _gold);
    _sparkle(canvas, const Offset(52, 250), 10, _gold);
    _sparkle(canvas, const Offset(113, 681), 10, _lilac);
    _sparkle(canvas, const Offset(280, 690), 9, _gold);
    final p = Paint()
      ..color = _lilac
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(const Offset(254, 48), const Offset(254, 61), p)
      ..drawLine(const Offset(247, 54.5), const Offset(261, 54.5), p);
  }

  void _drawSideIcons(Canvas canvas) {
    final chatPaint = Paint()
      ..color = const Color(0xFFA58DFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final chat = Path()
      ..moveTo(31, 337)
      ..cubicTo(26, 337, 25, 333, 25, 328)
      ..lineTo(25, 307)
      ..cubicTo(25, 301, 29, 297, 35, 297)
      ..lineTo(63, 293)
      ..cubicTo(70, 292, 74, 296, 75, 303)
      ..lineTo(79, 327)
      ..cubicTo(80, 333, 76, 337, 70, 338)
      ..lineTo(47, 341)
      ..lineTo(40, 353)
      ..lineTo(39, 342)
      ..close();
    canvas.drawPath(chat, chatPaint);
    final dots = Paint()..color = const Color(0xFFA58DFF);
    for (final x in [42.0, 50.0, 58.0]) {
      canvas.drawCircle(Offset(x, 317), 2.2, dots);
    }
    final heart = Path()
      ..moveTo(350, 374)
      ..cubicTo(330, 358, 327, 342, 337, 335)
      ..cubicTo(347, 328, 357, 334, 360, 345)
      ..cubicTo(370, 332, 385, 336, 388, 350)
      ..cubicTo(391, 364, 373, 376, 355, 386)
      ..close();
    canvas.drawPath(
      heart,
      Paint()
        ..color = _pink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _drawWaves(Canvas canvas) {
    final yellow = Path()
      ..moveTo(30, 522)
      ..cubicTo(42, 508, 50, 508, 61, 522)
      ..cubicTo(72, 536, 80, 536, 92, 522);
    final lavender = Path()
      ..moveTo(296, 560)
      ..cubicTo(307, 547, 317, 547, 328, 560)
      ..cubicTo(339, 573, 349, 573, 360, 560);
    for (final wave in [(yellow, _gold), (lavender, _lilac)]) {
      canvas.drawPath(
        wave.$1,
        Paint()
          ..color = wave.$2
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SplashPainter oldDelegate) =>
      oldDelegate.logoScale != logoScale;
}
