import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:novyn/services/haptic_service.dart';

import '../../services/auth_service.dart';
import '../../services/local_auth_service.dart';
import '../../services/settings_service.dart';
import '../../theme/novyn_theme.dart';

class AppLockScreen extends StatefulWidget {
  final VoidCallback onUnlocked;

  const AppLockScreen({super.key, required this.onUnlocked});

  static Color backgroundColorForBrightness(Brightness brightness) =>
      brightness == Brightness.dark
          ? const Color(0xFF15131C)
          : const Color(0xFFF3F1FC);

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  static const int _pinLength = 4;
  static const double _keyGap = 20;

  String _inputPin = '';
  String? _errorMessage;
  bool _showFailedPin = false;
  bool _isAuthenticating = false;
  bool _biometricAvailable = false;
  bool _recovering = false;
  bool _showRecoveryConfirmation = false;
  Timer? _cooldownTicker;

  @override
  void initState() {
    super.initState();
    _checkBiometricAvailability();
    _cooldownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _cooldownTicker?.cancel();
    super.dispose();
  }

  Future<void> _checkBiometricAvailability() async {
    final available = await LocalAuthService.isBiometricAvailable();
    if (mounted) setState(() => _biometricAvailable = available);
  }

  Future<void> _triggerBiometrics() async {
    if (_isAuthenticating || _recovering || !_biometricAvailable) return;
    setState(() => _isAuthenticating = true);
    final success = await LocalAuthService.authenticate(
      reason: 'Unlock Novyn Secure Node',
    );
    if (!mounted) return;
    if (success) {
      try {
        await context.read<SettingsService>().resetAppLockFailures();
      } catch (error) {
        debugPrint('[NovynAppLock] Could not reset failed-attempt counter: $error');
      }
      widget.onUnlocked();
    }
    if (mounted) setState(() => _isAuthenticating = false);
  }

  Future<void> _onNumberPress(String num) async {
    final settings = context.read<SettingsService>();
    if (_isAuthenticating ||
        settings.isAppLockCoolingDown ||
        _inputPin.length >= _pinLength) {
      return;
    }
    HapticService.vibrate(
      NovynHapticType.light,
      category: HapticCategory.buttons,
    );
    setState(() {
      _errorMessage = null;
      _showFailedPin = false;
      _inputPin += num;
    });
    if (_inputPin.length == _pinLength) await _verifyPin();
  }

  void _onBackspace() {
    if (_isAuthenticating ||
        context.read<SettingsService>().isAppLockCoolingDown) {
      return;
    }
    HapticService.vibrate(
      NovynHapticType.selection,
      category: HapticCategory.buttons,
    );
    if (_inputPin.isNotEmpty || _showFailedPin) {
      setState(() {
        _inputPin = _showFailedPin || _inputPin.isEmpty
            ? ''
            : _inputPin.substring(0, _inputPin.length - 1);
        _errorMessage = null;
        _showFailedPin = false;
      });
    }
  }

  Future<void> _verifyPin() async {
    if (_isAuthenticating) return;
    final settings = context.read<SettingsService>();
    if (settings.isAppLockCoolingDown) return;

    setState(() => _isAuthenticating = true);
    final enteredPin = _inputPin;
    if (enteredPin == settings.appLockPin) {
      HapticService.vibrate(
        NovynHapticType.medium,
        category: HapticCategory.buttons,
      );
      await settings.resetAppLockFailures();
      if (mounted) widget.onUnlocked();
    } else {
      HapticService.vibrate(
        NovynHapticType.error,
        category: HapticCategory.buttons,
      );
      await settings.recordFailedAppLockAttempt();
      if (!mounted) return;
      setState(() {
        _inputPin = '';
        _showFailedPin = true;
        _errorMessage = settings.isAppLockCoolingDown
            ? 'Too many incorrect attempts. Try again after the cooldown.'
            : 'Incorrect PIN. Try again.';
      });
    }
    if (mounted) setState(() => _isAuthenticating = false);
  }

  String _formatRemaining(Duration remaining) {
    final seconds = remaining.inSeconds;
    final minutes = seconds ~/ 60;
    final rest = seconds % 60;
    return minutes > 0
        ? '${minutes}m ${rest.toString().padLeft(2, '0')}s'
        : '${rest}s';
  }

  void _forgotPin() {
    if (_recovering || _showRecoveryConfirmation) return;
    HapticService.vibrate(
      NovynHapticType.selection,
      category: HapticCategory.buttons,
    );
    // AppLockWrapper is rendered above MaterialApp's Navigator. A showDialog()
    // route is therefore painted underneath this lock overlay and is invisible.
    // Keep this confirmation in AppLockScreen's own widget tree instead.
    setState(() => _showRecoveryConfirmation = true);
  }

  void _dismissRecoveryConfirmation() {
    if (_recovering || !_showRecoveryConfirmation) return;
    HapticService.vibrate(
      NovynHapticType.light,
      category: HapticCategory.buttons,
    );
    setState(() => _showRecoveryConfirmation = false);
  }

  Future<void> _confirmPinRecovery() async {
    if (!mounted || _recovering || !_showRecoveryConfirmation) return;
    setState(() => _recovering = true);
    try {
      final settings = context.read<SettingsService>();
      final auth = context.read<AuthService>();
      // Sign out while the lock overlay is still covering the app. Removing
      // the local PIN first would briefly reveal the signed-in screen.
      await auth.logout();
      await settings.prepareAppLockAccountRecovery();
      // AuthService updates the signed-in state; the root router shows login.
    } catch (error, stackTrace) {
      debugPrint('[NovynAppLock] PIN recovery failed: $error\\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _recovering = false;
        _showRecoveryConfirmation = false;
        _showFailedPin = false;
        _errorMessage = 'Could not start recovery. Please try again.';
      });
    }
  }

  Widget _buildRecoveryConfirmation(BuildContext context, Color accent) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetColor =
        isDark ? const Color(0xFF211E2A) : Colors.white;
    final ink =
        isDark ? const Color(0xFFF5F1FA) : const Color(0xFF211D3A);
    final muted =
        isDark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);
    final softSurface =
        isDark ? const Color(0xFF302B40) : const Color(0xFFF3F1FC);

    Widget recoveryStep(String number, String label) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? .20 : .055),
                shape: BoxShape.circle,
              ),
              child: Text(
                number,
                style: TextStyle(
                  color: accent,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: ink,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                  letterSpacing: -.15,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismissRecoveryConfirmation,
              child: ColoredBox(
                color: const Color(0xFF2F2A63)
                    .withValues(alpha: isDark ? .90 : .97),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 600,
                maxHeight: MediaQuery.sizeOf(context).height * .86,
              ),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: sheetColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(52),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 80,
                            height: 8,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF51496C)
                                  : const Color(0xFFDCD7F0),
                              borderRadius: BorderRadius.circular(20),
                            ),
                          ),
                        ),
                        const SizedBox(height: 28),
                        Row(
                          children: [
                            Container(
                              width: 76,
                              height: 76,
                              decoration: BoxDecoration(
                                color: accent.withValues(
                                  alpha: isDark ? .20 : .10,
                                ),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.lock_reset_rounded,
                                color: accent,
                                size: 38,
                              ),
                            ),
                            const SizedBox(width: 18),
                            Expanded(
                              child: Text(
                                'Forgot your PIN?',
                                maxLines: 2,
                                style: TextStyle(
                                  color: ink,
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 23,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.65,
                                  height: 1.12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Material(
                              color: softSurface,
                              borderRadius: BorderRadius.circular(22),
                              child: InkWell(
                                onTap: _recovering
                                    ? null
                                    : _dismissRecoveryConfirmation,
                                borderRadius: BorderRadius.circular(22),
                                child: SizedBox(
                                  width: 64,
                                  height: 64,
                                  child: Icon(
                                    Icons.close_rounded,
                                    color: muted,
                                    size: 25,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 30),
                        Text(
                          'To keep your chats safe, here’s what happens:',
                          style: TextStyle(
                            color: muted,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 26),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
                          decoration: BoxDecoration(
                            color: softSurface,
                            borderRadius: BorderRadius.circular(28),
                          ),
                          child: Column(
                            children: [
                              recoveryStep(
                                '1',
                                'Sign out and remove the old PIN',
                              ),
                              recoveryStep(
                                '2',
                                'Sign in to your Novyn account again',
                              ),
                              recoveryStep(
                                '3',
                                'Set a new PIN in Security & privacy',
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 26),
                        Text(
                          'Forgot your password too? Use “Forgot password” on the login screen.',
                          style: TextStyle(
                            color: muted,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          height: 56,
                          child: FilledButton(
                            onPressed:
                                _recovering ? null : _confirmPinRecovery,
                            style: FilledButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor:
                                  accent.withValues(alpha: .65),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(32),
                              ),
                              textStyle: const TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.25,
                              ),
                            ),
                            child: _recovering
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Sign out & recover'),
                          ),
                        ),
                        const SizedBox(height: 24),
                        Center(
                          child: TextButton(
                            onPressed: _recovering
                                ? null
                                : _dismissRecoveryConfirmation,
                            style: TextButton.styleFrom(
                              foregroundColor: accent,
                              textStyle: const TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            child: const Text('Cancel'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final settings = context.watch<SettingsService>();
    final coolingDown = settings.isAppLockCoolingDown;
    final pinUnavailable = settings.appLockEnabled &&
        (settings.appLockPin == null || !settings.secureStorageAvailable);
    final remaining = settings.appLockRemaining;
    final disabled = coolingDown ||
        pinUnavailable ||
        _isAuthenticating ||
        _recovering;

    final ink = isDark ? const Color(0xFFF5F1FA) : const Color(0xFF211D3A);
    final keySurface = isDark ? const Color(0xFF292638) : Colors.white;
    const keyBorder = Colors.transparent;
    const backspaceSurface = Colors.transparent;
    final error = theme.colorScheme.error;

    final message = pinUnavailable
        ? 'Secure storage is temporarily unavailable. Use biometrics or choose Forgot PIN to recover your account securely.'
        : coolingDown
            ? 'Try again in ${_formatRemaining(remaining)}'
            : _errorMessage;

    return Scaffold(
      backgroundColor: AppLockScreen.backgroundColorForBrightness(
        theme.brightness,
      ),
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final diameter = ((constraints.maxWidth - 104 - (_keyGap * 2)) / 3)
                    .clamp(64.0, 88.0)
                    .toDouble();
                final contentWidth = diameter * 3 + _keyGap * 2;
                final topGap = (constraints.maxHeight * .045)
                    .clamp(18.0, 36.0)
                    .toDouble();
                final estimatedContent = topGap +
                    112 + 18 + 39 + 8 + 18 + 18 + 28 +
                    (message == null ? 0 : 52) +
                    (diameter * 4) + (_keyGap * 3) + 46;
                final bottomGap = (constraints.maxHeight - estimatedContent)
                    .clamp(12.0, 110.0)
                    .toDouble();

                return SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: SizedBox(
                        width: double.infinity,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(height: topGap),
                            const CustomPaint(
                              size: Size(112, 112),
                              painter: _WelcomeLockPainter(),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              'Welcome back',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.9,
                                color: ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Enter your PIN',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 17,
                                fontWeight: FontWeight.w500,
                                letterSpacing: -.2,
                                color: isDark
                                    ? const Color(0xFFBDB8D5)
                                    : const Color(0xFF696482),
                              ),
                            ),
                            const SizedBox(height: 18),
                            _buildPinSlots(
                              accent: accent,
                              error: error,
                            ),
                            if (message != null) ...[
                              const SizedBox(height: 12),
                              _buildMessagePill(
                                message,
                                color: pinUnavailable || coolingDown || _showFailedPin
                                    ? error
                                    : accent,
                                isDark: isDark,
                              ),
                            ],
                            const SizedBox(height: 28),
                            SizedBox(
                              width: contentWidth,
                              child: _buildNumPad(
                                keyWidth: diameter,
                                keyHeight: diameter,
                                disabled: disabled,
                                accent: accent,
                                keySurface: keySurface,
                                keyBorder: keyBorder,
                                backspaceSurface: backspaceSurface,
                                ink: ink,
                              ),
                            ),
                            SizedBox(height: bottomGap),
                            TextButton(
                              onPressed: _recovering ? null : _forgotPin,
                              style: TextButton.styleFrom(
                                foregroundColor: accent,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 8,
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              child: _recovering
                                  ? SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: accent,
                                      ),
                                    )
                                  : const Text('Forgot PIN?'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            if (_showRecoveryConfirmation)
              _buildRecoveryConfirmation(context, accent),
          ],
        ),
      ),
    );
  }

  Widget _buildPinSlots({
    required Color accent,
    required Color error,
  }) {
    final failed = _showFailedPin;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(_pinLength, (index) {
        final filled = index < _inputPin.length;
        return Padding(
          padding: EdgeInsets.only(
            right: index == _pinLength - 1 ? 0 : 18,
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: filled
                  ? (failed ? error : accent)
                  : Colors.transparent,
              shape: BoxShape.circle,
              border: Border.all(
                color: failed ? error : accent,
                width: 2,
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildMessagePill(
    String message, {
    required Color color,
    required bool isDark,
  }) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.18 : 0.12),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, color: color, size: 17),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: color,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNumPad({
    required double keyWidth,
    required double keyHeight,
    required bool disabled,
    required Color accent,
    required Color keySurface,
    required Color keyBorder,
    required Color backspaceSurface,
    required Color ink,
  }) {
    Widget numberRow(List<String> values) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var index = 0; index < values.length; index++) ...[
            if (index > 0) const SizedBox(width: _keyGap),
            SizedBox(
              width: keyWidth,
              height: keyHeight,
              child: _buildNumButton(
                values[index],
                disabled: disabled,
                accent: accent,
                keySurface: keySurface,
                keyBorder: keyBorder,
                backspaceSurface: backspaceSurface,
                ink: ink,
                keyWidth: keyWidth,
                keyHeight: keyHeight,
              ),
            ),
          ],
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        numberRow(['1', '2', '3']),
        const SizedBox(height: _keyGap),
        numberRow(['4', '5', '6']),
        const SizedBox(height: _keyGap),
        numberRow(['7', '8', '9']),
        const SizedBox(height: _keyGap),
        numberRow(['biometric', '0', 'backspace']),
      ],
    );
  }

  Widget _buildNumButton(
    String value, {
    required bool disabled,
    required Color accent,
    required Color keySurface,
    required Color keyBorder,
    required Color backspaceSurface,
    required Color ink,
    required double keyWidth,
    required double keyHeight,
  }) {
    final isBiometric = value == 'biometric';
    final isBackspace = value == 'backspace';
    final buttonDisabled = isBiometric
        ? !_biometricAvailable || _isAuthenticating || _recovering
        : disabled;
    final background = isBiometric
        ? accent
        : isBackspace
            ? backspaceSurface
            : keySurface;
    final borderColor = isBiometric || isBackspace
        ? Colors.transparent
        : keyBorder;

    return Opacity(
      opacity: buttonDisabled ? 0.48 : 1,
      child: Material(
        color: background,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: buttonDisabled
              ? null
              : () {
                  if (isBiometric) {
                    _triggerBiometrics();
                  } else if (isBackspace) {
                    _onBackspace();
                  } else {
                    _onNumberPress(value);
                  }
                },
          child: Container(
            width: keyWidth,
            height: keyHeight,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: borderColor, width: 1.2),
              boxShadow: !isBiometric && !isBackspace
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: .035),
                        blurRadius: 9,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: isBiometric
                ? const Icon(Icons.fingerprint_rounded, color: Colors.white, size: 30)
                : isBackspace
                    ? Icon(Icons.delete_sweep_outlined, color: ink, size: 26)
                    : Text(
                        value,
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 27,
                          fontWeight: FontWeight.w700,
                          color: ink,
                        ),
                      ),
          ),
        ),
      ),
    );
  }
}


class _WelcomeLockPainter extends CustomPainter {
  const _WelcomeLockPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 112;
    canvas.save();
    canvas.scale(scale);

    const ink = Color(0xFF211D3A);
    const lavender = Color(0xFFE6E1FB);
    const yellow = Color(0xFFFFC94D);

    canvas.drawCircle(const Offset(48, 56), 46, Paint()..color = lavender);

    final stroke = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final shackle = Path()
      ..moveTo(31, 55)
      ..lineTo(31, 31)
      ..cubicTo(31, 8, 66, 8, 66, 31)
      ..lineTo(66, 55);
    canvas.drawPath(shackle, stroke);

    final body = RRect.fromRectAndRadius(
      const Rect.fromLTRB(20, 42, 77, 89),
      const Radius.circular(17),
    );
    canvas.drawRRect(body, Paint()..color = yellow);
    canvas.drawRRect(body, stroke);

    final eyePaint = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final leftEye = Path()
      ..moveTo(35, 61)
      ..quadraticBezierTo(41, 53, 47, 61);
    final rightEye = Path()
      ..moveTo(54, 61)
      ..quadraticBezierTo(60, 53, 66, 61);
    canvas.drawPath(leftEye, eyePaint);
    canvas.drawPath(rightEye, eyePaint);

    final smile = Path()
      ..moveTo(43, 72)
      ..quadraticBezierTo(51, 83, 59, 72);
    canvas.drawPath(smile, eyePaint);

    final star = Path()
      ..moveTo(90, 7)
      ..lineTo(94, 18)
      ..lineTo(105, 22)
      ..lineTo(94, 26)
      ..lineTo(90, 37)
      ..lineTo(86, 26)
      ..lineTo(75, 22)
      ..lineTo(86, 18)
      ..close();
    canvas.drawPath(star, Paint()..color = yellow);
    canvas.drawPath(star, stroke);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WelcomeLockPainter oldDelegate) => false;
}
