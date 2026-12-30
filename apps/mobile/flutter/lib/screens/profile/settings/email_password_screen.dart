import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../services/auth_service.dart';
import '../../../services/socket_service.dart';
import '../../../widgets/novyn_alert.dart';
import '../../../theme/novyn_theme.dart';

class AccountInfoScreen extends StatefulWidget {
  const AccountInfoScreen({super.key});

  @override
  State<AccountInfoScreen> createState() => _AccountInfoScreenState();
}

class _AccountInfoScreenState extends State<AccountInfoScreen> {

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final socket = context.read<SocketService>();
    final user = auth.user;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final email = user?.email ?? '';
    final username = user?.username ?? '';
    final verified = user?.emailVerified == true;
    final page = dark ? NovynTheme.pageBg(context) : const Color(0xFFF3F1FC);
    final surface = dark ? const Color(0xFF252233) : Colors.white;
    final ink = dark ? const Color(0xFFF1EEFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);
    final accent = theme.colorScheme.primary;
    final border = dark ? const Color(0xFF403A50) : const Color(0xFFE9E5F4);

    Widget editButton({
      required String tooltip,
      required VoidCallback onTap,
    }) {
      return Tooltip(
        message: tooltip,
        child: Material(
          color: dark ? const Color(0xFF302B46) : const Color(0xFFF3F1FC),
          borderRadius: BorderRadius.circular(17),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(17),
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(
                Icons.edit_outlined,
                color: accent,
                size: 22,
              ),
            ),
          ),
        ),
      );
    }

    Widget accountRow({
      required IconData icon,
      required String label,
      required String value,
      required String editTooltip,
      required VoidCallback onEdit,
      bool showVerified = false,
    }) {
      return SizedBox(
        height: showVerified ? 88 : 76,
        child: Row(
          children: [
            SizedBox(
              width: 34,
              child: Icon(icon, color: muted, size: 22),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.25,
                    ),
                  ),
                  if (showVerified) ...[
                    const SizedBox(height: 2),
                    Text(
                      verified ? 'Verified' : 'Not verified',
                      style: TextStyle(
                        color: verified
                            ? const Color(0xFF16845C)
                            : const Color(0xFFC18420),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            editButton(tooltip: editTooltip, onTap: onEdit),
          ],
        ),
      );
    }

    Widget navigationRow(String title, VoidCallback onTap) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        color: ink,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.2,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: muted,
                    size: 24,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget sectionTitle(String title) {
      return Padding(
        padding: const EdgeInsets.only(left: 5, bottom: 9),
        child: Text(
          title,
          style: TextStyle(
            color: muted,
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -.2,
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
          children: [
            Row(
              children: [
                Material(
                  color: surface,
                  borderRadius: BorderRadius.circular(17),
                  child: InkWell(
                    onTap: () => Navigator.maybePop(context),
                    borderRadius: BorderRadius.circular(17),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(17),
                        border: Border.all(
                          color: border.withValues(alpha: .55),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.arrow_back_rounded,
                        color: ink,
                        size: 23,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    'Account info',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.55,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 174,
              width: double.infinity,
              child: CustomPaint(
                painter: _AccountInfoDoodlePainter(
                  dark: dark,
                  accent: accent,
                ),
              ),
            ),
            const SizedBox(height: 8),
            sectionTitle('Account details'),
            Container(
              padding: const EdgeInsets.fromLTRB(15, 12, 14, 12),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(27),
                border: Border.all(color: border.withValues(alpha: .4)),
              ),
              child: Column(
                children: [
                  accountRow(
                    icon: Icons.alternate_email_rounded,
                    label: 'Username',
                    value: username.isEmpty ? 'Not set' : '@$username',
                    editTooltip: 'Edit username',
                    onEdit: () => _changeUsername(auth),
                  ),
                  const SizedBox(height: 3),
                  accountRow(
                    icon: Icons.mail_outline_rounded,
                    label: 'Email',
                    value: email.isEmpty ? 'No email linked' : email,
                    editTooltip: 'Change email',
                    onEdit: () => _changeEmail(socket, auth),
                    showVerified: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 17),
            sectionTitle('Password & sign-in'),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(27),
                border: Border.all(color: border.withValues(alpha: .4)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  navigationRow(
                    user?.hasPassword == false
                        ? 'Add password'
                        : 'Change password',
                    () => _changePassword(auth),
                  ),
                  navigationRow(
                    'Forgot password?',
                    () => _forgotPassword(auth, email),
                  ),
                ],
              ),
            ),
            if (user?.isGoogleUser == true) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: dark
                      ? const Color(0xFF252233)
                      : const Color(0xFFECE8FC),
                  borderRadius: BorderRadius.circular(23),
                  border: dark ? Border.all(color: border) : null,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 20,
                      color: accent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Google sign-in is also linked to this account. Changing your Novyn password does not change your Google password.',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: dark ? ink : const Color(0xFF40329A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Future<void> _changeUsername(AuthService auth) async {
    final username = TextEditingController(text: auth.user?.username ?? '');
    final password = TextEditingController();
    final hasPassword = auth.user?.hasPassword != false;
    final candidate = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change username'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: username,
              autofocus: true,
              textCapitalization: TextCapitalization.none,
              decoration: const InputDecoration(
                labelText: 'New username',
                prefixText: '@',
                helperText: '3–24 lowercase letters, numbers or underscores',
              ),
            ),
            if (hasPassword) ...[
              const SizedBox(height: 12),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Current password'),
              ),
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text('Your signed-in session will be used to verify this change.'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              username.text.trim().toLowerCase(),
            ),
            child: const Text('Continue'),
          ),
        ],
      ),
    );

    if (candidate == null) {
      username.dispose();
      password.dispose();
      return;
    }

    final valid = RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(candidate);
    if (!valid) {
      username.dispose();
      password.dispose();
      if (mounted) {
        NovynAlert.show(
          context,
          'Username must be 3–24 characters and use only lowercase letters, numbers or underscores.',
          isError: true,
        );
      }
      return;
    }

    if (candidate == (auth.user?.username ?? '').toLowerCase()) {
      username.dispose();
      password.dispose();
      return;
    }

    try {
      if (hasPassword && password.text.isEmpty) {
        throw Exception('Enter your current password to continue.');
      }
      final available = await auth.isUsernameAvailable(candidate);
      if (!available) {
        throw Exception('That username is unavailable.');
      }
      await context.read<SocketService>().changeUsername(
        newUsername: candidate,
        currentPassword: password.text,
      );
      await auth.refreshProfile();
      if (mounted) {
        NovynAlert.show(context, 'Username updated successfully.');
      }
    } catch (error) {
      if (mounted) {
        NovynAlert.show(
          context,
          error.toString().replaceFirst('Exception: ', '').replaceFirst('Bad state: ', ''),
          isError: true,
        );
      }
    } finally {
      username.dispose();
      password.dispose();
    }
  }

  Future<void> _changeEmail(SocketService socket, AuthService auth) async {
    final email = TextEditingController();
    final code = TextEditingController();
    var codeSent = false;
    final result = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (sheet) => StatefulBuilder(builder: (sheet, setSheet) {
        final colors = Theme.of(sheet).colorScheme;
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(sheet).viewInsets.bottom),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            decoration: BoxDecoration(color: colors.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
            child: SafeArea(top: false, child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Center(child: Container(width: 38, height: 4,
                  decoration: BoxDecoration(color: colors.outlineVariant, borderRadius: BorderRadius.circular(8)))),
                const SizedBox(height: 18),
                Text(codeSent ? 'Verify new email' : 'Change email',
                  style: Theme.of(sheet).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 7),
                Text(codeSent ? 'Enter the verification code sent to ${email.text.trim()}.' :
                  'We will send a one-time verification code to your new email address.',
                  style: Theme.of(sheet).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
                const SizedBox(height: 16),
                if (!codeSent) TextField(controller: email, keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email], decoration: const InputDecoration(
                    labelText: 'New email address', prefixIcon: Icon(Icons.mail_outline_rounded))),
                if (codeSent) TextField(controller: code, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '6-digit verification code',
                    prefixIcon: Icon(Icons.verified_user_outlined))),
                const SizedBox(height: 14),
                SizedBox(width: double.infinity, child: FilledButton(
                  onPressed: () async {
                    setSheet(() {});
                    if (!codeSent) {
                      final response = await socket.requestEmailChangeCode(email.text);
                      if (response['ok'] == true) {
                        setSheet(() => codeSent = true);
                      } else if (sheet.mounted) {
                        NovynAlert.show(sheet, response['message']?.toString() ?? 'Could not send code.', isError: true);
                      }
                    } else {
                      final response = await socket.verifyEmailChangeCode(email: email.text, code: code.text);
                      if (response['ok'] == true) {
                        if (sheet.mounted) Navigator.pop(sheet, true);
                      } else if (sheet.mounted) {
                        NovynAlert.show(sheet, response['message']?.toString() ?? 'Verification failed.', isError: true);
                      }
                    }
                  },
                  child: Text(codeSent ? 'Verify & update email' : 'Send verification code'),
                )),
              ])),
          ),
        );
      }),
    );
    email.dispose();
    code.dispose();
    if (result == true) {
      await auth.refreshProfile();
      if (mounted) NovynAlert.show(context, 'Email address updated successfully.');
    }
  }

  Future<void> _changePassword(AuthService auth) async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    final result = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(sheet).viewInsets.bottom),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
          decoration: BoxDecoration(color: Theme.of(sheet).colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
          child: SafeArea(top: false, child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Change password', style: Theme.of(sheet).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 15),
              if (auth.user?.hasPassword != false) ...[
                TextField(controller: current, obscureText: true,
                  decoration: const InputDecoration(labelText: 'Current password')),
                const SizedBox(height: 10),
              ],
              TextField(controller: next, obscureText: true,
                decoration: const InputDecoration(labelText: 'New password')),
              const SizedBox(height: 10),
              TextField(controller: confirm, obscureText: true,
                decoration: const InputDecoration(labelText: 'Confirm new password')),
              const SizedBox(height: 16),
              SizedBox(width: double.infinity, child: FilledButton(
                onPressed: () async {
                  if (next.text.length < 12 || next.text != confirm.text) {
                    NovynAlert.show(sheet, next.text.length < 12
                      ? 'Use at least 12 characters.' : 'Passwords do not match.', isError: true);
                    return;
                  }
                  final error = await auth.changePassword(current.text, next.text);
                  if (error == null && sheet.mounted) Navigator.pop(sheet, true);
                  else if (sheet.mounted) NovynAlert.show(sheet, error ?? 'Could not update password.', isError: true);
                },
                child: const Text('Update password'),
              )),
            ])),
        ),
      ),
    );
    current.dispose(); next.dispose(); confirm.dispose();
    if (result == true && mounted) NovynAlert.show(context, 'Password updated successfully.');
  }

  Future<void> _forgotPassword(AuthService auth, String email) async {
    final code = TextEditingController();
    final password = TextEditingController();
    var sent = false;
    final result = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (sheet) => StatefulBuilder(builder: (sheet, setSheet) {
        final colors = Theme.of(sheet).colorScheme;
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(sheet).viewInsets.bottom),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
            decoration: BoxDecoration(color: colors.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
            child: SafeArea(top: false, child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(sent ? 'Reset password' : 'Forgot password?',
                  style: Theme.of(sheet).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text(sent
                    ? 'Enter the code sent to your account email and choose a new password.'
                    : 'We will send a one-time reset code to ${email.trim().isNotEmpty ? email.trim() : 'your account email'}.',
                  style: Theme.of(sheet).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
                const SizedBox(height: 14),
                if (sent) ...[
                  TextField(controller: code, keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Reset code')),
                  const SizedBox(height: 10),
                  TextField(controller: password, obscureText: true,
                    decoration: const InputDecoration(labelText: 'New password (12+ characters)')),
                ],
                const SizedBox(height: 15),
                SizedBox(width: double.infinity, child: FilledButton(
                  onPressed: () async {
                    if (!sent) {
                      final response = await auth.requestAccountPasswordReset();
                      if (response['ok'] == true && sheet.mounted) setSheet(() => sent = true);
                      else if (sheet.mounted) NovynAlert.show(sheet,
                        response['message']?.toString() ?? 'Could not request a reset code.', isError: true);
                    } else {
                      if (password.text.length < 12) {
                        NovynAlert.show(sheet, 'Use at least 12 characters.', isError: true);
                        return;
                      }
                      final response = await auth.confirmPasswordReset(
                        identifier: email.trim(), code: code.text, newPassword: password.text);
                      if (response['ok'] == true && sheet.mounted) Navigator.pop(sheet, true);
                      else if (sheet.mounted) NovynAlert.show(sheet,
                        response['message']?.toString() ?? 'Password reset failed.', isError: true);
                    }
                  },
                  child: Text(sent ? 'Reset password' : 'Send reset code'),
                )),
              ])),
          ),
        );
      }),
    );
    code.dispose(); password.dispose();
    if (result == true && mounted) NovynAlert.show(context, 'Password reset successfully. Please sign in again.');
  }
}

class _AccountInfoDoodlePainter extends CustomPainter {
  const _AccountInfoDoodlePainter({
    required this.dark,
    required this.accent,
  });

  final bool dark;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    const design = Size(600, 300);
    canvas.save();
    canvas.scale(size.width / design.width, size.height / design.height);

    final ink = dark ? const Color(0xFFE8E2FF) : const Color(0xFF211D3A);
    final lavender = dark
        ? const Color(0xFF302A4B)
        : const Color(0xFFE6E1FC);
    final purple = dark
        ? const Color(0xFF9D8CFF)
        : const Color(0xFF8B7AF0);
    final yellow = dark
        ? const Color(0xFFFFC95C)
        : const Color(0xFFFFC94F);

    final fill = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..color = ink
      ..strokeWidth = 5.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Soft organic backdrop.
    final blob = Path()
      ..moveTo(70, 145)
      ..cubicTo(35, 78, 93, 27, 178, 34)
      ..cubicTo(251, 42, 268, 25, 339, 23)
      ..cubicTo(416, 19, 460, 42, 512, 80)
      ..cubicTo(559, 115, 562, 194, 512, 226)
      ..cubicTo(458, 260, 394, 242, 326, 254)
      ..cubicTo(242, 270, 191, 248, 126, 250)
      ..cubicTo(57, 251, 29, 202, 70, 145)
      ..close();
    fill.color = lavender;
    canvas.drawPath(blob, fill);

    // Tiny left sparkle.
    _drawSparkle(
      canvas,
      const Offset(48, 82),
      19,
      ink,
      fill,
      stroke,
      inner: null,
    );

    // Top-right sparkle, with warm centre.
    _drawSparkle(
      canvas,
      const Offset(524, 77),
      27,
      ink,
      fill,
      stroke,
      inner: yellow,
    );

    // Hand-drawn profile card, slightly rotated.
    canvas.save();
    canvas.translate(290, 149);
    canvas.rotate(-.075);
    canvas.translate(-290, -149);

    final cardRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(105, 48, 320, 184),
      const Radius.circular(37),
    );
    fill.color = dark ? const Color(0xFF211F31) : Colors.white;
    canvas.drawRRect(cardRect, fill);
    canvas.drawRRect(cardRect, stroke);

    // Avatar portrait.
    fill.color = purple;
    canvas.drawCircle(const Offset(184, 118), 31, fill);
    canvas.drawCircle(const Offset(184, 118), 31, stroke);

    final shoulders = Path()
      ..moveTo(147, 201)
      ..cubicTo(149, 173, 166, 159, 186, 159)
      ..cubicTo(209, 159, 225, 176, 229, 201);
    canvas.drawPath(shoulders, stroke);

    final linePaint = Paint()
      ..color = purple
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      const Offset(255, 105),
      const Offset(373, 105),
      linePaint,
    );
    canvas.drawLine(
      const Offset(255, 145),
      const Offset(344, 145),
      linePaint,
    );
    canvas.drawLine(
      const Offset(255, 185),
      const Offset(373, 185),
      linePaint,
    );
    canvas.restore();

    // Loose wavy line behind the lock.
    final wavePaint = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round;
    final wave = Path()
      ..moveTo(20, 230)
      ..cubicTo(42, 205, 53, 254, 79, 229)
      ..cubicTo(96, 212, 103, 231, 119, 224);
    canvas.drawPath(wave, wavePaint);

    // Lock shackle.
    final shackle = Path()
      ..moveTo(405, 170)
      ..lineTo(405, 135)
      ..cubicTo(405, 99, 431, 81, 455, 81)
      ..cubicTo(480, 81, 505, 101, 505, 135)
      ..lineTo(505, 170);
    canvas.drawPath(shackle, stroke);

    // Lock body with soft golden fill.
    final lockBody = RRect.fromRectAndRadius(
      const Rect.fromLTWH(382, 151, 145, 102),
      const Radius.circular(34),
    );
    fill.color = yellow;
    canvas.drawRRect(lockBody, fill);
    canvas.drawRRect(lockBody, stroke);

    // Friendly closed eyes and smile.
    final face = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.8
      ..strokeCap = StrokeCap.round;
    final leftEye = Path()
      ..moveTo(427, 194)
      ..quadraticBezierTo(434, 184, 441, 194);
    final rightEye = Path()
      ..moveTo(466, 194)
      ..quadraticBezierTo(473, 184, 480, 194);
    final smile = Path()
      ..moveTo(432, 218)
      ..quadraticBezierTo(453, 240, 475, 218);
    canvas.drawPath(leftEye, face);
    canvas.drawPath(rightEye, face);
    canvas.drawPath(smile, face);

    // Two small motion marks near the lower-right edge.
    canvas.drawLine(
      const Offset(549, 201),
      const Offset(575, 211),
      wavePaint,
    );
    canvas.drawLine(
      const Offset(541, 236),
      const Offset(559, 258),
      wavePaint,
    );

    canvas.restore();
  }

  void _drawSparkle(
    Canvas canvas,
    Offset center,
    double radius,
    Color ink,
    Paint fill,
    Paint stroke, {
    Color? inner,
  }) {
    final path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(
        center.dx + radius * .16,
        center.dy - radius * .2,
        center.dx + radius,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx + radius * .16,
        center.dy + radius * .2,
        center.dx,
        center.dy + radius,
      )
      ..quadraticBezierTo(
        center.dx - radius * .16,
        center.dy + radius * .2,
        center.dx - radius,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx - radius * .16,
        center.dy - radius * .2,
        center.dx,
        center.dy - radius,
      )
      ..close();

    if (inner != null) {
      fill.color = inner;
      canvas.drawPath(path, fill);
    }
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(covariant _AccountInfoDoodlePainter oldDelegate) =>
      oldDelegate.dark != dark || oldDelegate.accent != accent;
}

