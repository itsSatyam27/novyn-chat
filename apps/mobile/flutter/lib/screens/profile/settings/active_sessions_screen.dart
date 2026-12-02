import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import '../../../services/api_service.dart';
import '../../../services/haptic_service.dart';
import '../../../theme/novyn_theme.dart';
import 'pair_web_device_screen.dart';

class ActiveSessionsScreen extends StatefulWidget {
  const ActiveSessionsScreen({super.key});

  @override
  State<ActiveSessionsScreen> createState() => _ActiveSessionsScreenState();
}

class _ActiveSessionsScreenState extends State<ActiveSessionsScreen> {
  List<Map<String, dynamic>>? _sessions;
  bool _loading = true;
  String? _revokingId;
  bool _isRevokingAll = false;

  @override
  void initState() {
    super.initState();
    _loadSessions();
  }

  Future<void> _loadSessions() async {
    final sessions = await ApiService.getActiveSessions();
    if (!mounted) return;
    setState(() {
      _sessions = sessions;
      _loading = false;
    });
  }

  Future<void> _revokeOne(Map<String, dynamic> session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (dialogContext) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: _ConfirmRevokeDialog(
          title: 'Sign out this device?',
          content: 'Novyn will be signed out on ${session['deviceName'] ?? 'this device'}.',
          confirmLabel: 'Sign out',
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final id = session['id']?.toString() ?? '';
    if (id.isEmpty) return;
    setState(() => _revokingId = id);
    HapticService.vibrate(NovynHapticType.medium, category: HapticCategory.buttons);
    final result = await ApiService.revokeSession(id);
    if (!mounted) return;
    setState(() => _revokingId = null);
    if (result['ok'] == true) {
      await _loadSessions();
      if (!mounted) return;
      HapticService.vibrate(NovynHapticType.selection, category: HapticCategory.buttons);
      context.showNovynAlert(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Device signed out.'),
        ),
      );
    } else {
      context.showNovynAlert(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(result['message']?.toString() ?? 'Could not sign out this device.'),
        ),
      );
    }
  }

  Future<void> _revokeAll() async {
    final remoteCount =
        (_sessions ?? []).where((s) => s['current'] != true).length;
    final countText = remoteCount == 1 ? '1 device' : '$remoteCount devices';

    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (dialogContext) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: _ConfirmRevokeDialog(
          title: 'Sign out all other devices?',
          content: '$countText will be signed out. It will need to sign in or pair again.',
          confirmLabel: 'Sign out',
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _isRevokingAll = true);
    HapticService.vibrate(NovynHapticType.medium, category: HapticCategory.buttons);
    final result = await ApiService.revokeOtherSessions();
    if (!mounted) return;
    setState(() => _isRevokingAll = false);
    if (result['ok'] == true) {
      await _loadSessions();
      if (!mounted) return;
      final count = (result['revoked'] as num?)?.toInt() ?? 0;
      context.showNovynAlert(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(count == 0
              ? 'No other active sessions were found.'
              : 'Signed out of $count other session(s).'),
        ),
      );
    } else {
      context.showNovynAlert(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(result['message']?.toString() ?? 'Could not sign out other devices.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final sessions = _sessions ?? const <Map<String, dynamic>>[];
    final remote = sessions.where((session) => session['current'] != true).toList();
    final currentSessions = sessions.where((session) => session['current'] == true).toList();
    final current = currentSessions.isEmpty ? null : currentSessions.first;

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadSessions,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 36),
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            children: [
              _ActiveSessionsHeader(
                title: 'Active Sessions',
                onBack: () => Navigator.maybePop(context),
                onRefresh: () {
                  HapticService.vibrate(NovynHapticType.light);
                  _loadSessions();
                },
              ),
              const SizedBox(height: 20),

              _sectionLabel('THIS DEVICE', colors.onSurfaceVariant),
              const SizedBox(height: 12),
              _ThisDeviceCard(session: current),
              const SizedBox(height: 18),

              _PairWebDeviceCard(
                onTap: () {
                  HapticService.vibrate(NovynHapticType.selection);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PairWebDeviceScreen()),
                  ).then((_) => _loadSessions());
                },
              ),
              const SizedBox(height: 22),

              Row(
                children: [
                  Expanded(
                    child: _sectionLabel('OTHER DEVICES', colors.onSurfaceVariant),
                  ),
                  if (!_loading && remote.isNotEmpty)
                    Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF211F35) : Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isDark ? const Color(0xFF49435F) : const Color(0xFFE8DFD6),
                        ),
                      ),
                      child: Text(
                        '${remote.length}',
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(
                    child: CircularProgressIndicator(color: Color(0xFF6D5DFC)),
                  ),
                )
              else if (_sessions == null)
                _emptyMessage(
                  context,
                  Icons.cloud_off_rounded,
                  'Could not load sessions',
                  'Check your connection and pull down to retry.',
                )
              else if (remote.isEmpty)
                _emptyMessage(
                  context,
                  Icons.devices_rounded,
                  'No other active sessions',
                  'Paired web devices and other signed-in devices will appear here.',
                )
              else
                Column(
                  children: [
                    for (var index = 0; index < remote.length; index++) ...[
                      _RemoteDeviceCard(
                        session: remote[index],
                        revoking: _revokingId == remote[index]['id']?.toString(),
                        onSignOut: () => _revokeOne(remote[index]),
                        showDivider: false,
                      ),
                      if (index != remote.length - 1)
                        const SizedBox(height: 12),
                    ],
                  ],
                ),

              if (!_loading && remote.isNotEmpty) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 56,
                  child: OutlinedButton.icon(
                    onPressed: _isRevokingAll ? null : _revokeAll,
                    icon: _isRevokingAll
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFFB42318),
                            ),
                          )
                        : const Icon(Icons.logout_rounded, size: 20),
                    label: Text(
                      _isRevokingAll ? 'Signing out…' : 'Sign out all other devices',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.2,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFB42318),
                      side: const BorderSide(color: Color(0xFFE98B82), width: 1.4),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 18),

              Container(
                padding: const EdgeInsets.all(17),
                decoration: BoxDecoration(
                  color: isDark
                      ? NovynTheme.cardBg(context)
                      : const Color(0xFFECE5FF),
                  borderRadius: BorderRadius.circular(26),
                  border: isDark
                      ? Border.all(color: const Color(0xFF2E2D3A))
                      : null,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 20,
                      color: isDark ? const Color(0xFFC9BEFF) : const Color(0xFF5143CF),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Signing out a device revokes its Novyn session. It will need to sign in or pair again.',
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.5,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String text, Color color) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.2,
        color: color,
      ),
    );
  }

  Widget _emptyMessage(
      BuildContext context, IconData icon, String title, String subtitle) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: NovynTheme.cardBg(context),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        children: [
          Icon(icon, size: 36, color: colors.onSurfaceVariant),
          const SizedBox(height: 10),
          Text(
            title,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: colors.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActiveSessionsHeader extends StatelessWidget {
  final String title;
  final VoidCallback onBack;
  final VoidCallback onRefresh;

  const _ActiveSessionsHeader({
    required this.title,
    required this.onBack,
    required this.onRefresh,
  });

  Widget _circleButton(BuildContext context, IconData icon, VoidCallback onTap) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: dark ? const Color(0xFF211F35) : Colors.white,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: dark ? const Color(0xFF49435F) : const Color(0xFFE8DFD6),
            ),
          ),
          child: Icon(
            icon,
            color: Theme.of(context).colorScheme.onSurface,
            size: 23,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 7),
      child: Row(
        children: [
          _circleButton(context, Icons.chevron_left_rounded, onBack),
          Expanded(
            child: Center(
              child: Text(
                title,
                style: TextStyle(
                  color: ink,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.4,
                ),
              ),
            ),
          ),
          _circleButton(context, Icons.refresh_rounded, onRefresh),
        ],
      ),
    );
  }
}

class _PairWebDeviceCard extends StatelessWidget {
  final VoidCallback onTap;
  const _PairWebDeviceCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Theme.of(context).colorScheme.onSurface;
    return Material(
      color: dark ? NovynTheme.cardBg(context) : const Color(0xFFE2D9FF),
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(28),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 24),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: dark ? Border.all(color: const Color(0xFF494064)) : null,
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.qr_code_2_rounded,
                  color: Color(0xFF29243F),
                  size: 27,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Pair a web device',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Scan a code to link a browser',
                      style: TextStyle(
                        fontSize: 13,
                        color: ink.withValues(alpha: .78),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: ink, size: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThisDeviceCard extends StatelessWidget {
  final Map<String, dynamic>? session;
  const _ThisDeviceCard({this.session});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Colors.white;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: dark ? NovynTheme.cardBg(context) : const Color(0xFF211B3C),
        borderRadius: BorderRadius.circular(30),
        border: dark ? Border.all(color: const Color(0xFF2E2D3A)) : null,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFF6D5DFC),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Icon(
                  Icons.phone_android_rounded,
                  color: Colors.white,
                  size: 29,
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'This device',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Android · Current session',
                      style: TextStyle(
                        fontSize: 14,
                        color: const Color(0xFFD4CFE4),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFFD8F5E9),
              borderRadius: BorderRadius.circular(24),
            ),
            child: const Row(
              children: [
                Icon(Icons.circle, size: 10, color: Color(0xFF19A875)),
                SizedBox(width: 11),
                Text(
                  'Active now',
                  style: TextStyle(
                    color: Color(0xFF126D4E),
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteDeviceCard extends StatelessWidget {
  final Map<String, dynamic> session;
  final bool revoking;
  final VoidCallback onSignOut;
  final bool showDivider;

  const _RemoteDeviceCard({
    required this.session,
    required this.revoking,
    required this.onSignOut,
    this.showDivider = true,
  });

  String _relativeTime(DateTime time) {
    final difference = DateTime.now().difference(time.toLocal());
    if (difference.inMinutes < 1) return 'just now';
    if (difference.inHours < 1) return '${difference.inMinutes} minutes ago';
    if (difference.inDays < 1) return '${difference.inHours} hours ago';
    if (difference.inDays == 1) return 'yesterday';
    return '${difference.inDays} days ago';
  }

  @override
  Widget build(BuildContext context) {
    final isWeb = session['client'] == 'web';
    final deviceName = session['deviceName']?.toString().trim() ?? '';
    final title = deviceName.isNotEmpty
        ? deviceName
        : (isWeb ? 'Web browser' : 'Novyn mobile app');
    final rawActiveAt = session['lastActiveAt'];
    final activeAt = rawActiveAt is num && rawActiveAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(rawActiveAt.toInt())
        : rawActiveAt is String ? DateTime.tryParse(rawActiveAt) : null;
    final activeLabel = activeAt == null
        ? (isWeb ? 'Web · Signed in' : 'Mobile · Signed in')
        : '${isWeb ? 'Web' : 'Mobile'} · Active ${_relativeTime(activeAt)}';
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: EdgeInsets.only(bottom: showDivider ? 10 : 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: dark ? NovynTheme.cardBg(context) : Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: dark ? const Color(0xFF2E2D3A) : const Color(0xFFE9E0D7),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF29283A) : const Color(0xFFE2D9FF),
              borderRadius: BorderRadius.circular(17),
            ),
            child: Icon(
              isWeb ? Icons.laptop_rounded : Icons.phone_android_rounded,
              color: dark ? const Color(0xFFD4CEFF) : const Color(0xFF29243F),
              size: 24,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  activeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Material(
            color: dark ? const Color(0xFF4A292F) : const Color(0xFFFFDAD4),
            shape: const CircleBorder(),
            child: InkWell(
              onTap: revoking ? null : onSignOut,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 46,
                height: 46,
                child: Center(
                  child: revoking
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFFB42318),
                          ),
                        )
                      : const Icon(
                          Icons.logout_rounded,
                          color: Color(0xFFB42318),
                          size: 22,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfirmRevokeDialog extends StatelessWidget {
  final String title;
  final String content;
  final String confirmLabel;

  const _ConfirmRevokeDialog({
    required this.title,
    required this.content,
    required this.confirmLabel,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Dialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: colors.outlineVariant),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF381F26) : const Color(0xFFFEE8E8),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.logout_rounded,
                color: Color(0xFFDC2626),
                size: 26,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              content,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      style: TextButton.styleFrom(
                        backgroundColor: isDark
                            ? const Color(0xFF252538)
                            : const Color(0xFFF3F4F6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        'Cancel',
                        style: TextStyle(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFE11D48),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        confirmLabel,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
