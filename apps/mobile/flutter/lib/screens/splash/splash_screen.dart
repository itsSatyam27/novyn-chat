import 'dart:ui' show FontVariation;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/auth_service.dart';
import '../auth/auth_screen.dart';
import '../main_screen.dart';

/// Uses the supplied Novyn splash artwork as the exact decorative backdrop.
/// Only the central wordmark/tagline are rendered live with the bundled font.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.minDuration = const Duration(milliseconds: 1500),
  });

  final Duration minDuration;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

const _splashBg = Color(0xFFF4F0FF);
const _wordmarkColor = Color(0xFF5133CF);
const _taglineColor = Color(0xFF6E5CA9);

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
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
        transitionDuration: const Duration(milliseconds: 450),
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
        statusBarColor: _splashBg,
        statusBarIconBrightness: Brightness.dark,
        systemNavigationBarColor: _splashBg,
        systemNavigationBarIconBrightness: Brightness.dark,
        systemNavigationBarDividerColor: _splashBg,
      ),
      child: Scaffold(
        backgroundColor: _splashBg,
        body: Center(
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: 390,
              height: 844,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(
                    'assets/images/novyn_splash.webp',
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.high,
                    excludeFromSemantics: true,
                  ),
                  Positioned(
                    left: 100,
                    right: 100,
                    top: 468,
                    height: 90,
                    child: AnimatedBuilder(
                      animation: _intro,
                      builder: (context, child) => Opacity(
                        opacity: Curves.easeOut.transform(_intro.value),
                        child: Transform.translate(
                          offset: Offset(0, 8 * (1 - _intro.value)),
                          child: child,
                        ),
                      ),
                      child: ColoredBox(
                        color: _splashBg,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Novyn',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'ShantellSans',
                                fontVariations: const [
                                  FontVariation('wght', 800),
                                ],
                                fontSize: 42,
                                height: 1.05,
                                letterSpacing: -.9,
                                color: _wordmarkColor,
                              ),
                            ),
                            const SizedBox(height: 7),
                            Text(
                              'Dil se dil tak',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'ShantellSans',
                                fontVariations: const [
                                  FontVariation('wght', 500),
                                ],
                                fontSize: 19,
                                height: 1.15,
                                color: _taglineColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
