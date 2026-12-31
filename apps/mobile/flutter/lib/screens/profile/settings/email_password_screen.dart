import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../services/auth_service.dart';
import '../../../services/socket_service.dart';
import '../../../widgets/novyn_alert.dart';
import '../../../theme/novyn_theme.dart';
import 'package:novyn/widgets/novyn_icon.dart';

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
              width: 40,
              height: 40,
              child: NovynIcon(
                Icons.edit_outlined,
                color: accent,
                size: 18,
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
              width: 30,
              child: NovynIcon(icon, color: muted, size: 19),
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
                  NovynIcon(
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
                      child: NovynIcon(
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
                    NovynIcon(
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

  Widget _accountSheet({
    required BuildContext sheet,
    required String title,
    required IconData icon,
    required String description,
    required List<Widget> fields,
    required Widget action,
  }) {
    final theme = Theme.of(sheet);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF1EEFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF77718F);
    final panel = dark ? const Color(0xFF252233) : Colors.white;
    final soft = dark ? const Color(0xFF302B46) : const Color(0xFFF4F1FC);
    final accent = theme.colorScheme.primary;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(sheet).viewInsets.bottom),
      child: Container(
        width: double.infinity,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(sheet).size.height * .92,
        ),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 9, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 5,
                    decoration: BoxDecoration(
                      color: dark
                          ? const Color(0xFF514A69)
                          : const Color(0xFFD9D3F1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: soft,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: NovynIcon(icon, color: accent, size: 21),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink,
                          fontSize: 21,
                          height: 1.12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.45,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Material(
                      color: soft,
                      borderRadius: BorderRadius.circular(17),
                      child: InkWell(
                        onTap: () => Navigator.of(sheet).maybePop(),
                        borderRadius: BorderRadius.circular(17),
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: NovynIcon(
                            Icons.close_rounded,
                            color: muted,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 23),
                Text(
                  description,
                  style: TextStyle(
                    color: muted,
                    fontSize: 14.5,
                    height: 1.48,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (fields.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  for (var i = 0; i < fields.length; i++) ...[
                    fields[i],
                    if (i != fields.length - 1) const SizedBox(height: 15),
                  ],
                ],
                const SizedBox(height: 23),
                action,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _accountField({
    required BuildContext context,
    required String label,
    required TextEditingController controller,
    required String hint,
    TextInputType keyboardType = TextInputType.text,
    TextCapitalization textCapitalization = TextCapitalization.none,
    String? prefixText,
    bool obscureText = false,
    IconData? suffixIcon,
    VoidCallback? onSuffixTap,
    List<String>? autofillHints,
  }) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF1EEFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF77718F);
    final fill = dark ? const Color(0xFF302B46) : const Color(0xFFF4F1FC);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: ink,
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 9),
        SizedBox(
          height: 58,
          child: TextField(
            controller: controller,
            keyboardType: keyboardType,
            textCapitalization: textCapitalization,
            obscureText: obscureText,
            autofillHints: autofillHints,
            style: TextStyle(
              color: ink,
              fontSize: 15.5,
              fontWeight: FontWeight.w500,
            ),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(
                color: muted.withValues(alpha: .88),
                fontSize: 15.5,
                fontWeight: FontWeight.w400,
              ),
              prefixText: prefixText,
              prefixStyle: TextStyle(
                color: muted,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
              filled: true,
              fillColor: fill,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 17,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(19),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(19),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(19),
                borderSide: BorderSide(
                  color: theme.colorScheme.primary.withValues(alpha: .45),
                  width: 1.3,
                ),
              ),
              suffixIcon: suffixIcon == null
                  ? null
                  : IconButton(
                      onPressed: onSuffixTap,
                      icon: NovynIcon(suffixIcon, color: muted, size: 22),
                      splashRadius: 20,
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _accountSheetAction({
    required BuildContext context,
    required String label,
    required VoidCallback? onPressed,
    bool loading = false,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: double.infinity,
      height: 54,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [accent, const Color(0xFF5A4AD8)],
          ),
          borderRadius: BorderRadius.circular(30),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: loading ? null : onPressed,
            borderRadius: BorderRadius.circular(30),
            child: Center(
              child: loading
                  ? const SizedBox(
                      width: 21,
                      height: 21,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _changeUsername(AuthService auth) async {
    final username = TextEditingController(text: auth.user?.username ?? '');
    final password = TextEditingController();
    final hasPassword = auth.user?.hasPassword != false;
    bool showPassword = false;
    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => _accountSheet(
          sheet: sheet,
          title: 'Change username',
          icon: Icons.alternate_email_rounded,
          description: 'Friends will find you with this name.',
          fields: [
            _accountField(
              context: sheet,
              label: 'New username',
              controller: username,
              hint: 'Choose a username',
              prefixText: '@',
              textCapitalization: TextCapitalization.none,
            ),
            if (hasPassword)
              _accountField(
                context: sheet,
                label: 'Current password',
                controller: password,
                hint: 'Enter password',
                obscureText: !showPassword,
                suffixIcon: showPassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                onSuffixTap: () => setSheet(() => showPassword = !showPassword),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(
                  'Your signed-in session will be used to verify this change.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ),
          ],
          action: _accountSheetAction(
            context: sheet,
            label: 'Save username',
            onPressed: () {
              final candidate = username.text.trim().toLowerCase();
              if (!RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(candidate)) {
                NovynAlert.show(
                  sheet,
                  'Username must be 3–24 characters and use only lowercase letters, numbers or underscores.',
                  isError: true,
                );
                return;
              }
              if (hasPassword && password.text.isEmpty) {
                NovynAlert.show(
                  sheet,
                  'Enter your current password to continue.',
                  isError: true,
                );
                return;
              }
              Navigator.pop(sheet, {
                'username': candidate,
                'password': password.text,
              });
            },
          ),
        ),
      ),
    );

    username.dispose();
    if (result == null) {
      password.dispose();
      return;
    }

    final candidate = result['username'] ?? '';
    if (candidate == (auth.user?.username ?? '').toLowerCase()) {
      password.dispose();
      return;
    }

    try {
      final available = await auth.isUsernameAvailable(candidate);
      if (!available) {
        throw Exception('That username is unavailable.');
      }
      await context.read<SocketService>().changeUsername(
        newUsername: candidate,
        currentPassword: result['password'] ?? '',
      );
      await auth.refreshProfile();
      if (mounted) {
        NovynAlert.show(context, 'Username updated successfully.');
      }
    } catch (error) {
      if (mounted) {
        NovynAlert.show(
          context,
          error.toString()
              .replaceFirst('Exception: ', '')
              .replaceFirst('Bad state: ', ''),
          isError: true,
        );
      }
    } finally {
      password.dispose();
    }
  }

  Future<void> _changeEmail(SocketService socket, AuthService auth) async {
    final email = TextEditingController();
    final code = TextEditingController();
    bool codeSent = false;
    bool busy = false;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => _accountSheet(
          sheet: sheet,
          title: 'Change email',
          icon: Icons.mail_outline_rounded,
          description: codeSent
              ? 'Enter the one-time code sent to your new email.'
              : 'We’ll send a one-time code to your new email.',
          fields: codeSent
              ? [
                  _accountField(
                    context: sheet,
                    label: 'Verification code',
                    controller: code,
                    hint: 'Enter 6-digit code',
                    keyboardType: TextInputType.number,
                  ),
                ]
              : [
                  _accountField(
                    context: sheet,
                    label: 'New email',
                    controller: email,
                    hint: 'name@example.com',
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                  ),
                ],
          action: _accountSheetAction(
            context: sheet,
            label: codeSent ? 'Verify & update email' : 'Send code',
            loading: busy,
            onPressed: () async {
              if (!codeSent && email.text.trim().isEmpty) {
                NovynAlert.show(sheet, 'Enter your new email address.', isError: true);
                return;
              }
              if (codeSent && code.text.trim().isEmpty) {
                NovynAlert.show(sheet, 'Enter the verification code.', isError: true);
                return;
              }
              setSheet(() => busy = true);
              try {
                if (!codeSent) {
                  final response = await socket.requestEmailChangeCode(email.text.trim());
                  if (!sheet.mounted) return;
                  if (response['ok'] == true) {
                    setSheet(() {
                      codeSent = true;
                      busy = false;
                    });
                  } else {
                    setSheet(() => busy = false);
                    NovynAlert.show(
                      sheet,
                      response['message']?.toString() ?? 'Could not send code.',
                      isError: true,
                    );
                  }
                } else {
                  final response = await socket.verifyEmailChangeCode(
                    email: email.text.trim(),
                    code: code.text.trim(),
                  );
                  if (!sheet.mounted) return;
                  if (response['ok'] == true) {
                    Navigator.pop(sheet, true);
                  } else {
                    setSheet(() => busy = false);
                    NovynAlert.show(
                      sheet,
                      response['message']?.toString() ?? 'Verification failed.',
                      isError: true,
                    );
                  }
                }
              } catch (error) {
                if (sheet.mounted) {
                  setSheet(() => busy = false);
                  NovynAlert.show(
                    sheet,
                    error.toString().replaceFirst('Exception: ', ''),
                    isError: true,
                  );
                }
              }
            },
          ),
        ),
      ),
    );

    email.dispose();
    code.dispose();
    if (result == true) {
      await auth.refreshProfile();
      if (mounted) {
        NovynAlert.show(context, 'Email address updated successfully.');
      }
    }
  }

  Future<void> _changePassword(AuthService auth) async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    bool showCurrent = false;
    bool showNext = false;
    bool showConfirm = false;
    bool busy = false;
    final hasPassword = auth.user?.hasPassword != false;
    final isGoogleUser = auth.user?.isGoogleUser == true;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => _accountSheet(
          sheet: sheet,
          title: 'Change password',
          icon: Icons.lock_outline_rounded,
          description: isGoogleUser
              ? 'This changes only your Novyn password, not your Google one.'
              : 'Choose a strong password for your Novyn account.',
          fields: [
            if (hasPassword)
              _accountField(
                context: sheet,
                label: 'Current password',
                controller: current,
                hint: 'Enter password',
                obscureText: !showCurrent,
                suffixIcon: showCurrent
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                onSuffixTap: () => setSheet(() => showCurrent = !showCurrent),
              ),
            _accountField(
              context: sheet,
              label: 'New password',
              controller: next,
              hint: 'Enter new password',
              obscureText: !showNext,
              suffixIcon: showNext
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              onSuffixTap: () => setSheet(() => showNext = !showNext),
            ),
            _accountField(
              context: sheet,
              label: 'Confirm password',
              controller: confirm,
              hint: 'Type it again',
              obscureText: !showConfirm,
              suffixIcon: showConfirm
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              onSuffixTap: () => setSheet(() => showConfirm = !showConfirm),
            ),
          ],
          action: _accountSheetAction(
            context: sheet,
            label: 'Update password',
            loading: busy,
            onPressed: () async {
              if (next.text.length < 12 || next.text != confirm.text) {
                NovynAlert.show(
                  sheet,
                  next.text.length < 12
                      ? 'Use at least 12 characters.'
                      : 'Passwords do not match.',
                  isError: true,
                );
                return;
              }
              if (hasPassword && current.text.isEmpty) {
                NovynAlert.show(sheet, 'Enter your current password.', isError: true);
                return;
              }
              setSheet(() => busy = true);
              final error = await auth.changePassword(current.text, next.text);
              if (!sheet.mounted) return;
              if (error == null) {
                Navigator.pop(sheet, true);
              } else {
                setSheet(() => busy = false);
                NovynAlert.show(
                  sheet,
                  error,
                  isError: true,
                );
              }
            },
          ),
        ),
      ),
    );

    current.dispose();
    next.dispose();
    confirm.dispose();
    if (result == true && mounted) {
      NovynAlert.show(context, 'Password updated successfully.');
    }
  }

  Future<void> _forgotPassword(AuthService auth, String email) async {
    final code = TextEditingController();
    final password = TextEditingController();
    bool sent = false;
    bool showPassword = false;
    bool busy = false;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => _accountSheet(
          sheet: sheet,
          title: 'Forgot password?',
          icon: Icons.lock_reset_rounded,
          description: sent
              ? 'Enter the reset code and choose a new password.'
              : 'We’ll send a one-time reset code to your account email.',
          fields: sent
              ? [
                  _accountField(
                    context: sheet,
                    label: 'Reset code',
                    controller: code,
                    hint: 'Enter reset code',
                    keyboardType: TextInputType.number,
                  ),
                  _accountField(
                    context: sheet,
                    label: 'New password',
                    controller: password,
                    hint: 'Enter new password',
                    obscureText: !showPassword,
                    suffixIcon: showPassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    onSuffixTap: () => setSheet(() => showPassword = !showPassword),
                  ),
                ]
              : const [],
          action: _accountSheetAction(
            context: sheet,
            label: sent ? 'Reset password' : 'Send reset code',
            loading: busy,
            onPressed: () async {
              if (!sent) {
                setSheet(() => busy = true);
                try {
                  final response = await auth.requestAccountPasswordReset();
                  if (!sheet.mounted) return;
                  if (response['ok'] == true) {
                    setSheet(() {
                      sent = true;
                      busy = false;
                    });
                  } else {
                    setSheet(() => busy = false);
                    NovynAlert.show(
                      sheet,
                      response['message']?.toString() ?? 'Could not request a reset code.',
                      isError: true,
                    );
                  }
                } catch (error) {
                  if (sheet.mounted) {
                    setSheet(() => busy = false);
                    NovynAlert.show(
                      sheet,
                      error.toString().replaceFirst('Exception: ', ''),
                      isError: true,
                    );
                  }
                }
              } else {
                if (code.text.trim().isEmpty || password.text.length < 12) {
                  NovynAlert.show(
                    sheet,
                    code.text.trim().isEmpty
                        ? 'Enter the reset code.'
                        : 'Use at least 12 characters for the new password.',
                    isError: true,
                  );
                  return;
                }
                setSheet(() => busy = true);
                try {
                  final response = await auth.confirmPasswordReset(
                    identifier: email.trim(),
                    code: code.text.trim(),
                    newPassword: password.text,
                  );
                  if (!sheet.mounted) return;
                  if (response['ok'] == true) {
                    Navigator.pop(sheet, true);
                  } else {
                    setSheet(() => busy = false);
                    NovynAlert.show(
                      sheet,
                      response['message']?.toString() ?? 'Password reset failed.',
                      isError: true,
                    );
                  }
                } catch (error) {
                  if (sheet.mounted) {
                    setSheet(() => busy = false);
                    NovynAlert.show(
                      sheet,
                      error.toString().replaceFirst('Exception: ', ''),
                      isError: true,
                    );
                  }
                }
              }
            },
          ),
        ),
      ),
    );

    code.dispose();
    password.dispose();
    if (result == true && mounted) {
      NovynAlert.show(
        context,
        'Password reset successfully. Please sign in again.',
      );
    }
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

