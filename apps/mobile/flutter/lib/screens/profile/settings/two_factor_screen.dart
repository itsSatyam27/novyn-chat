import 'package:flutter/material.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../services/api_service.dart';
import '../../../services/auth_service.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class TwoFactorScreen extends StatefulWidget {
  const TwoFactorScreen({super.key});

  @override
  State<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends State<TwoFactorScreen> {
  bool _loading = true;
  bool _working = false;
  bool _enabled = false;
  int _backupCount = 0;
  String? _error;
  String? _setupToken;
  String? _secret;
  String? _otpauthUri;
  bool _reuseExistingSecret = false;
  List<String> _backupCodes = const [];

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    setState(() { _loading = true; _error = null; });
    final result = await ApiService.getTwoFactorStatus();
    if (!mounted) return;
    if (result['enabled'] is bool) {
      setState(() {
        _enabled = result['enabled'] == true;
        _backupCount = (result['backupCodesCount'] as num?)?.toInt() ?? 0;
        _loading = false;
      });
    } else {
      setState(() {
        _error = result['message']?.toString() ?? 'Could not load security status.';
        _loading = false;
      });
    }
  }

  Future<void> _beginSetup() async {
    setState(() { _working = true; _error = null; });
    final result = await ApiService.beginTwoFactorSetup();
    if (!mounted) return;
    if (result['setupToken'] is String && result['reuseExisting'] == true) {
      setState(() {
        _setupToken = result['setupToken'].toString();
        _secret = null;
        _otpauthUri = null;
        _reuseExistingSecret = true;
        _working = false;
      });
    } else if (result['setupToken'] is String &&
        result['secret'] is String &&
        result['otpauthUri'] is String) {
      setState(() {
        _setupToken = result['setupToken'].toString();
        _secret = result['secret'].toString();
        _otpauthUri = result['otpauthUri'].toString();
        _reuseExistingSecret = false;
        _working = false;
      });
    } else {
      setState(() {
        _error = result['message']?.toString() ?? 'Could not start setup.';
        _working = false;
      });
    }
  }

  Future<void> _copySetupKey() async {
    final key = _secret;
    if (key == null || key.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: key));
    if (!mounted) return;
    context.showNovynAlert(const SnackBar(
        content: Text('Setup key copied. Paste it into your authenticator app.'),
        behavior: SnackBarBehavior.floating,
      ));
  }

  Future<void> _confirmSetup() async {
    final codeController = TextEditingController();
    String? dialogError;
    bool submitting = false;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(_reuseExistingSecret ? 'Re-enable two-factor authentication' : 'Verify authenticator'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_reuseExistingSecret
                ? 'Your existing authenticator is still linked. Enter its current 6-digit code to turn protection back on.'
                : 'Enter the current 6-digit code shown in your authenticator app.'),
            const SizedBox(height: 14),
            TextField(
              controller: codeController,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: const InputDecoration(labelText: '6-digit code', counterText: ''),
            ),
            if (dialogError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(dialogError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ]),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: submitting ? null : () async {
                final token = _setupToken;
                if (token == null) return;
                if (!RegExp(r'^\d{6}$').hasMatch(codeController.text.trim())) {
                  setDialogState(() => dialogError = 'Enter all 6 digits.');
                  return;
                }
                setDialogState(() { submitting = true; dialogError = null; });
                final response = await ApiService.enableTwoFactor(
                  setupToken: token,
                  code: codeController.text.trim(),
                );
                if (!dialogContext.mounted) return;
                if (response['enabled'] == true && response['backupCodes'] is List) {
                  Navigator.pop(dialogContext, response);
                } else {
                  setDialogState(() {
                    submitting = false;
                    dialogError = response['message']?.toString() ?? 'Code verification failed.';
                  });
                }
              },
              child: submitting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_reuseExistingSecret ? 'Verify & re-enable' : 'Verify & enable'),
            ),
          ],
        ),
      ),
    );
    codeController.dispose();
    if (!mounted || result == null) return;
    final codes = (result['backupCodes'] as List).map((value) => value.toString()).toList();
    setState(() {
      _enabled = true;
      _backupCount = codes.length;
      _backupCodes = codes;
      _setupToken = null;
      _secret = null;
      _otpauthUri = null;
      _reuseExistingSecret = false;
    });
    await _showBackupCodes();
  }

  Future<void> _showBackupCodes() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Row(children: [
          NovynIcon(Icons.check_circle_rounded, color: Color(0xFF16A36A)),
          SizedBox(width: 9),
          Expanded(child: Text('Save your backup codes')),
        ]),
        content: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Each code can be used once if you cannot access your authenticator. Save them somewhere private. They will not be shown again.'),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SelectableText(
                _backupCodes.join('\n'),
                style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700, height: 1.8),
              ),
            ),
          ]),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('I saved my codes'),
          ),
        ],
      ),
    );
    if (mounted) setState(() => _backupCodes = const []);
  }

  Future<void> _disable() async {
    final auth = context.read<AuthService>();
    final passwordController = TextEditingController();
    final codeController = TextEditingController();
    String? dialogError;
    bool submitting = false;
    final user = auth.user;
    final requiresPassword = user?.hasPassword == true;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Turn off two-factor authentication?'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(requiresPassword
                ? 'Confirm with your current account password.'
                : 'Confirm with a current authenticator code.'),
            const SizedBox(height: 12),
            if (requiresPassword)
              TextField(
                controller: passwordController,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Current password'),
              )
            else
              TextField(
                controller: codeController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(labelText: 'Authenticator code', counterText: ''),
              ),
            if (dialogError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(dialogError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ]),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: submitting ? null : () async {
                setDialogState(() { submitting = true; dialogError = null; });
                final response = await ApiService.disableTwoFactor(
                  currentPassword: passwordController.text,
                  code: codeController.text,
                );
                if (!dialogContext.mounted) return;
                if (response['enabled'] == false) {
                  Navigator.pop(dialogContext, true);
                } else {
                  setDialogState(() {
                    submitting = false;
                    dialogError = response['message']?.toString() ?? 'Could not disable 2FA.';
                  });
                }
              },
              child: submitting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Disable'),
            ),
          ],
        ),
      ),
    );
    passwordController.dispose();
    codeController.dispose();
    if (result == true && mounted) {
      setState(() { _enabled = false; _backupCount = 0; _setupToken = null; _reuseExistingSecret = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xFF211B36);
    final muted = dark ? Colors.white70 : const Color(0xFF71698B);
    final page = dark ? const Color(0xFF111019) : const Color(0xFFFBF9FF);
    final surface = dark ? const Color(0xFF201D2A) : Colors.white;
    final border = dark ? const Color(0xFF39344B) : const Color(0xFFE8E1F4);
    const purple = Color(0xFF6555E8);

    Widget panel({required Widget child, EdgeInsets padding = const EdgeInsets.all(18)}) {
      return Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: border),
        ),
        child: child,
      );
    }

    Widget step({
      required IconData icon,
      required String label,
    }) {
      return Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: const BoxDecoration(color: Color(0xFFFFE9A5), shape: BoxShape.circle),
              child: NovynIcon(icon, color: const Color(0xFF211B36), size: 25),
            ),
            const SizedBox(height: 12),
            Text(label, textAlign: TextAlign.center,
              style: TextStyle(color: ink, fontSize: 11.5, height: 1.2, fontWeight: FontWeight.w700)),
          ],
        ),
      );
    }

    Widget statusPill() {
      final active = _enabled;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 9),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFDDF4EA) : const Color(0xFFFFEADB),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          NovynIcon(Icons.circle, size: 10, color: active ? const Color(0xFF14996D) : const Color(0xFFF05A0A)),
          const SizedBox(width: 9),
          Text(active ? 'Currently on' : 'Currently off',
            style: TextStyle(color: active ? const Color(0xFF146B4F) : const Color(0xFF8C3911), fontSize: 14, fontWeight: FontWeight.w800)),
        ]),
      );
    }

    Widget hero() {
      return Column(children: [
        Container(
          width: 158,
          height: 158,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(colors: [Color(0xFFEDE8FF), Color(0x00EDE8FF)]),
          ),
          alignment: Alignment.center,
          child: Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(29),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF8B7BFF), Color(0xFF5B4BE0)],
              ),
              boxShadow: const [BoxShadow(color: Color(0x335B4BE0), blurRadius: 28, offset: Offset(0, 12))],
            ),
            child: NovynIcon(_enabled ? Icons.verified_user_rounded : Icons.shield_outlined, color: Colors.white, size: 48),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          _enabled ? 'Your account is protected' : 'Add a second step',
          textAlign: TextAlign.center,
          style: TextStyle(color: ink, fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.5),
        ),
        const SizedBox(height: 13),
        statusPill(),
      ]);
    }

    Widget setupInstructions() {
      return panel(
        padding: const EdgeInsets.fromLTRB(14, 22, 14, 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            step(icon: Icons.download_rounded, label: 'Install an authenticator'),
            Container(width: 28, height: 3, margin: const EdgeInsets.only(top: 29, left: 4, right: 4),
              decoration: BoxDecoration(color: const Color(0xFFE7E0F5), borderRadius: BorderRadius.circular(4))),
            step(icon: Icons.qr_code_2_rounded, label: 'Scan the QR code'),
            Container(width: 28, height: 3, margin: const EdgeInsets.only(top: 29, left: 4, right: 4),
              decoration: BoxDecoration(color: const Color(0xFFE7E0F5), borderRadius: BorderRadius.circular(4))),
            step(icon: Icons.key_rounded, label: 'Enter the one-time code'),
          ],
        ),
      );
    }

    Widget backupCodesCard() {
      return panel(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: dark ? const Color(0xFF302B40) : const Color(0xFFF3F0FA), borderRadius: BorderRadius.circular(17)),
            child: NovynIcon(Icons.description_outlined, color: muted, size: 25),
          ),
          const SizedBox(width: 13),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Backup codes', style: TextStyle(color: ink, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(_enabled ? '$_backupCount codes remaining' : 'Available after setup',
              style: TextStyle(color: muted, fontSize: 12.5)),
          ])),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            decoration: BoxDecoration(color: dark ? const Color(0xFF302B40) : const Color(0xFFF3F0FA), borderRadius: BorderRadius.circular(22)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (!_enabled) NovynIcon(Icons.lock_outline_rounded, color: muted, size: 16),
              if (!_enabled) const SizedBox(width: 6),
              Text(_enabled ? '$_backupCount left' : 'After setup',
                style: TextStyle(color: muted, fontSize: 11.5, fontWeight: FontWeight.w800)),
            ]),
          ),
        ]),
      );
    }

    Widget qrSetupCard() {
      return panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: const Color(0xFFF0ECFF), borderRadius: BorderRadius.circular(14)),
              child: const NovynIcon(Icons.qr_code_2_rounded, color: purple, size: 23),
            ),
            const SizedBox(width: 11),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Connect your authenticator', style: TextStyle(color: ink, fontSize: 14.5, fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              Text('Scan the code or enter the setup key', style: TextStyle(color: muted, fontSize: 12)),
            ])),
          ]),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: dark ? const Color(0xFF2B2738) : const Color(0xFFF3F0FA), borderRadius: BorderRadius.circular(18)),
            child: Text(
              'If Novyn is open on this phone, use another device to scan the QR code or copy the setup key below.',
              style: TextStyle(color: ink, fontSize: 12, height: 1.45),
            ),
          ),
          const SizedBox(height: 18),
          Center(child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), border: Border.all(color: border)),
            child: QrImageView(
              data: _otpauthUri!,
              size: 168,
              backgroundColor: Colors.white,
              eyeStyle: const QrEyeStyle(color: Color(0xFF172033)),
              dataModuleStyle: const QrDataModuleStyle(color: Color(0xFF172033)),
            ),
          )),
          const SizedBox(height: 16),
          Text('Your setup key', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(13, 11, 6, 11),
            decoration: BoxDecoration(color: dark ? const Color(0xFF2B2738) : const Color(0xFFF7F5FC), borderRadius: BorderRadius.circular(16), border: Border.all(color: border)),
            child: Row(children: [
              Expanded(child: SelectableText(_secret ?? '',
                style: TextStyle(color: ink, fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 1))),
              IconButton.filledTonal(onPressed: _copySetupKey, icon: const NovynIcon(Icons.copy_rounded, size: 18)),
            ]),
          ),
          const SizedBox(height: 10),
          Text('Keep this key private. Anyone with it could generate your sign-in codes.',
            style: TextStyle(color: muted, fontSize: 11.5, height: 1.4)),
        ]),
      );
    }

    Widget primaryAction() {
      final label = _enabled
          ? 'Turn off two-factor authentication'
          : _reuseExistingSecret
              ? 'Re-enable authenticator'
              : _setupToken == null
                  ? 'Set up authenticator'
                  : 'Verify & enable';
      final onPressed = _enabled
          ? _disable
          : _setupToken == null
              ? _beginSetup
              : _confirmSetup;
      return SizedBox(
        width: double.infinity,
        height: 52,
        child: _enabled
            ? OutlinedButton(
                onPressed: _working ? null : onPressed,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFB42318),
                  side: const BorderSide(color: Color(0xFFE7B8B4), width: 1.4),
                  shape: const StadiumBorder(),
                ),
                child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              )
            : FilledButton.icon(
                onPressed: _working ? null : onPressed,
                icon: _working
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : NovynIcon(_setupToken == null ? Icons.qr_code_2_rounded : Icons.verified_user_rounded, size: 22),
                label: Text(_working ? 'Please wait…' : label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: theme.colorScheme.onPrimary,
                  shape: const StadiumBorder(),
                ),
              ),
      );
    }

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        child: _loading
            ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(color: purple),
                const SizedBox(height: 14),
                Text('Checking your security settings…', style: TextStyle(color: muted)),
              ]))
            : RefreshIndicator(
                onRefresh: _loadStatus,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                  children: [
                    Row(children: [
                      Material(
                        color: surface,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.maybePop(context),
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: border)),
                            child: NovynIcon(Icons.arrow_back_rounded, color: ink, size: 25),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: Text('Two-factor authentication',
                        style: TextStyle(color: ink, fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -.3))),
                    ]),
                    const SizedBox(height: 16),
                    hero(),
                    const SizedBox(height: 30),
                    if (_error != null)
                      panel(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        NovynIcon(Icons.error_outline_rounded, color: theme.colorScheme.error, size: 21),
                        const SizedBox(width: 10),
                        Expanded(child: Text(_error!, style: TextStyle(color: theme.colorScheme.error, height: 1.4))),
                      ])),
                    if (!_enabled && _setupToken == null && !_reuseExistingSecret) ...[
                      setupInstructions(),
                      const SizedBox(height: 18),
                      backupCodesCard(),
                      const SizedBox(height: 17),
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        NovynIcon(Icons.info_outline_rounded, color: muted, size: 19),
                        const SizedBox(width: 9),
                        Flexible(child: Text('Keep your backup codes private and safe.',
                          style: TextStyle(color: muted, fontSize: 13.5))),
                      ]),
                    ] else if (_enabled) ...[
                      panel(child: Row(children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(color: const Color(0xFFDDF4EA), borderRadius: BorderRadius.circular(16)),
                          child: const NovynIcon(Icons.verified_user_rounded, color: Color(0xFF14996D), size: 25),
                        ),
                        const SizedBox(width: 13),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Authenticator protection is active', style: TextStyle(color: ink, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text('Your sign-in needs a second step.', style: TextStyle(color: muted, fontSize: 12)),
                        ])),
                        const NovynIcon(Icons.check_circle_rounded, color: Color(0xFF14996D), size: 24),
                      ])),
                      const SizedBox(height: 15),
                      backupCodesCard(),
                    ] else if (_reuseExistingSecret) ...[
                      panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Reuse your existing authenticator', style: TextStyle(color: ink, fontSize: 14.5, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        Text('Your previously linked authenticator is still connected. Enter its current six-digit code to turn protection back on.',
                          style: TextStyle(color: muted, fontSize: 13, height: 1.45)),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: _working ? null : () => setState(() { _setupToken = null; _reuseExistingSecret = false; }),
                          child: const Text('Cancel'),
                        ),
                      ])),
                    ] else if (_setupToken != null) ...[
                      qrSetupCard(),
                      const SizedBox(height: 16),
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        NovynIcon(Icons.lock_outline_rounded, color: muted, size: 17),
                        const SizedBox(width: 8),
                        Flexible(child: Text('Your authenticator key stays private.',
                          style: TextStyle(color: muted, fontSize: 12.5))),
                      ]),
                    ],
                    const SizedBox(height: 20),
                  ],
                ),
              ),
      ),
      bottomNavigationBar: _loading
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: primaryAction(),
              ),
            ),
    );
  }
}