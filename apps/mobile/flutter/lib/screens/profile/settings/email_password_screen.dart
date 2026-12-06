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
    final auth = context.watch<AuthService>(); final socket = context.read<SocketService>(); final user = auth.user;
    final colors = Theme.of(context).colorScheme; final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = colors.onSurface; final muted = colors.onSurfaceVariant; final email = user?.email ?? ''; final verified = user?.emailVerified == true;
    final card = dark ? NovynTheme.cardBg(context) : Colors.white; final border = dark ? const Color(0xFF39345F) : const Color(0xFFE8E1F6);
    Widget iconBox(IconData icon, Color tint) => Container(width: 44, height: 44, decoration: BoxDecoration(color: dark ? const Color(0xFF29283A) : tint, borderRadius: BorderRadius.circular(15)), child: Icon(icon, size: 22, color: const Color(0xFF29243F)));
    Widget action(String label, VoidCallback onTap) => OutlinedButton.icon(onPressed: onTap, icon: const Icon(Icons.edit_outlined, size: 19), label: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)), style: OutlinedButton.styleFrom(foregroundColor: colors.primary, side: BorderSide(color: dark ? const Color(0xFF51468A) : const Color(0xFFD8D0F1), width: 1.4), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7), minimumSize: const Size(0, 36), tapTargetSize: MaterialTapTargetSize.shrinkWrap, visualDensity: VisualDensity.compact, shape: const StadiumBorder()));
    Widget panel(Widget child) => Container(width: double.infinity, padding: const EdgeInsets.all(13), decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(27), border: Border.all(color: border)), child: child);
    Widget rowTile(String title, IconData icon, Color tint, VoidCallback onTap) => Material(color: Colors.transparent, child: InkWell(onTap: onTap, child: SizedBox(height: 60, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 15), child: Row(children: [iconBox(icon, tint), const SizedBox(width: 14), Expanded(child: Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: ink))), Icon(Icons.chevron_right_rounded, size: 25, color: muted)])))));
    return Scaffold(backgroundColor: NovynTheme.pageBg(context),
      appBar: AppBar(toolbarHeight: 68, backgroundColor: NovynTheme.pageBg(context), surfaceTintColor: Colors.transparent, elevation: 0, leadingWidth: 68,
        leading: Padding(padding: const EdgeInsets.only(left: 10, top: 7, bottom: 7), child: Material(color: card, shape: const CircleBorder(), child: InkWell(customBorder: const CircleBorder(), onTap: () => Navigator.maybePop(context), child: Container(width: 44, height: 44, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: border)), child: Icon(Icons.arrow_back_rounded, color: ink, size: 24))))),
        titleSpacing: 8, title: Text('Account info', style: TextStyle(color: ink, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -.5))),
      body: SafeArea(top: false, child: ListView(physics: const BouncingScrollPhysics(), padding: const EdgeInsets.fromLTRB(20, 18, 20, 36), children: [
        _sectionHeader('ACCOUNT DETAILS'),
        panel(Row(children: [iconBox(Icons.alternate_email_rounded, const Color(0xFFC9DEFF)), const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('USERNAME', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 1, color: muted)), const SizedBox(height: 3), Text('@${user?.username ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ink))])), action('Edit', () => _changeUsername(auth))])),
        const SizedBox(height: 12),
        panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Row(children: [iconBox(Icons.mail_outline_rounded, const Color(0xFFBDEEDC)), const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('ACCOUNT EMAIL', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 1, color: muted)), const SizedBox(height: 3), Text(email.isEmpty ? 'No email linked' : email, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ink))]))]), const SizedBox(height: 16), Row(children: [Container(padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9), decoration: BoxDecoration(color: verified ? const Color(0xFFDDF4EA) : const Color(0xFFFFF0CC), borderRadius: BorderRadius.circular(24)), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(verified ? Icons.check_rounded : Icons.schedule_rounded, size: 17, color: verified ? const Color(0xFF08784F) : const Color(0xFFAD7700)), const SizedBox(width: 7), Text(verified ? 'Verified' : 'Not verified', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: verified ? const Color(0xFF08784F) : const Color(0xFFAD7700)))])), const Spacer(), action('Change email', () => _changeEmail(socket, auth))])])),
        const SizedBox(height: 26), _sectionHeader('PASSWORD & SIGN-IN'),
        Container(decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(27), border: Border.all(color: border)), child: ClipRRect(borderRadius: BorderRadius.circular(27), child: Column(children: [rowTile(user?.hasPassword == false ? 'Add password' : 'Change password', Icons.lock_outline_rounded, const Color(0xFFE2D9FF), () => _changePassword(auth)), Divider(height: 1, indent: 80, endIndent: 17, color: border), rowTile('Forgot password?', Icons.lock_reset_rounded, const Color(0xFFFFE49A), () => _forgotPassword(auth, email))]))),
        if (user?.isGoogleUser == true) ...[const SizedBox(height: 18), Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: dark ? card : const Color(0xFFECE5FF), borderRadius: BorderRadius.circular(26), border: dark ? Border.all(color: border) : null), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.info_outline_rounded, size: 22, color: dark ? const Color(0xFFC9BEFF) : const Color(0xFF5143CF)), const SizedBox(width: 13), Expanded(child: Text('Google sign-in is also linked to this account. Changing your Novyn password doesn’t change your Google password.', style: TextStyle(fontSize: 13.5, height: 1.45, color: dark ? ink : const Color(0xFF40329A))))]))],
      ])));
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
