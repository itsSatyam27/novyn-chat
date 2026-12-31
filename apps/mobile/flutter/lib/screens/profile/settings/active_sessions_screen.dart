import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import '../../../services/api_service.dart';
import '../../../services/haptic_service.dart';
import '../../../theme/novyn_theme.dart';
import 'pair_web_device_screen.dart';
import 'package:novyn/widgets/novyn_icon.dart';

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
    final page = isDark ? const Color(0xFF111019) : const Color(0xFFFBF9FF);
    final surface = isDark ? const Color(0xFF201D2A) : Colors.white;
    final border = isDark ? const Color(0xFF39344B) : const Color(0xFFE8E1F4);
    final sessions = _sessions ?? const <Map<String, dynamic>>[];
    final remote = sessions.where((session) => session['current'] != true).toList();
    final currentSessions = sessions.where((session) => session['current'] == true).toList();
    final current = currentSessions.isEmpty ? null : currentSessions.first;

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadSessions,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            children: [
              _ActiveSessionsHeader(
                title: 'Active sessions',
                onBack: () => Navigator.maybePop(context),
                onRefresh: () {
                  HapticService.vibrate(NovynHapticType.light);
                  _loadSessions();
                },
              ),
              const SizedBox(height: 22),
              _sectionLabel('THIS DEVICE', colors.onSurfaceVariant),
              const SizedBox(height: 12),
              _ThisDeviceCard(session: current),
              const SizedBox(height: 16),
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
              Row(children: [
                Expanded(child: _sectionLabel('OTHER DEVICES', colors.onSurfaceVariant)),
                Container(
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 40),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF29243D) : const Color(0xFFF3F0FA),
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Text('${remote.length}',
                    style: const TextStyle(color: Color(0xFF5142C8), fontSize: 15, fontWeight: FontWeight.w900)),
                ),
              ]),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(28),
                  child: Center(child: CircularProgressIndicator(color: Color(0xFF6555E8))),
                )
              else if (_sessions == null)
                _emptyMessage(context, Icons.cloud_off_rounded, 'Could not load sessions',
                  'Check your connection and pull down to retry.')
              else if (remote.isEmpty)
                _emptyMessage(context, Icons.devices_rounded, 'No other active sessions',
                  'Paired web devices and other signed-in devices will appear here.')
              else
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: border),
                  ),
                  child: Column(children: [
                    for (var index = 0; index < remote.length; index++) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        child: _RemoteDeviceCard(
                          session: remote[index],
                          revoking: _revokingId == remote[index]['id']?.toString(),
                          onSignOut: () => _revokeOne(remote[index]),
                        ),
                      ),
                    ],
                  ]),
                ),
              if (!_loading && remote.isNotEmpty) ...[
                const SizedBox(height: 12),
                Center(child: Text('Swipe left on a device to sign it out',
                  style: TextStyle(color: colors.onSurfaceVariant, fontSize: 14, fontWeight: FontWeight.w500))),
                const SizedBox(height: 22),
                SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: _isRevokingAll ? null : _revokeAll,
                    icon: _isRevokingAll
                        ? const SizedBox(width: 19, height: 19, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFB42318)))
                        : const NovynIcon(Icons.logout_rounded, size: 22),
                    label: Text(_isRevokingAll ? 'Signing out…' : 'Sign out all other devices',
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                    style: FilledButton.styleFrom(
                      backgroundColor: isDark ? const Color(0xFF4B2229) : const Color(0xFFFCE4E4),
                      foregroundColor: const Color(0xFFB42318),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
              ],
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
          NovynIcon(icon, size: 36, color: colors.onSurfaceVariant),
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
    final border = dark ? const Color(0xFF39344B) : const Color(0xFFE8E1F4);
    return Material(
      color: dark ? const Color(0xFF201D2A) : Colors.white,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: border)),
          child: NovynIcon(icon, color: Theme.of(context).colorScheme.onSurface, size: 24),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    return Row(children: [
      _circleButton(context, Icons.arrow_back_rounded, onBack),
      const SizedBox(width: 16),
      Expanded(child: Text(title,
        style: TextStyle(color: ink, fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -.35))),
      const SizedBox(width: 10),
      _circleButton(context, Icons.refresh_rounded, onRefresh),
    ]);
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
      color: dark ? const Color(0xFF29243D) : const Color(0xFFF0EBFF),
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: dark ? const Color(0xFF4C426F) : const Color(0xFFD8CEF7), width: 1.5),
          ),
          child: Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(color: dark ? const Color(0xFF39324D) : Colors.white, borderRadius: BorderRadius.circular(19)),
              child: NovynIcon(Icons.qr_code_2_rounded, color: dark ? const Color(0xFFDCD3FF) : const Color(0xFF5142D4), size: 29),
            ),
            const SizedBox(width: 15),
            Expanded(child: Text('Pair a web device',
              style: TextStyle(color: dark ? const Color(0xFFDCD3FF) : const Color(0xFF40318F), fontSize: 14.5, fontWeight: FontWeight.w800))),
            NovynIcon(Icons.chevron_right_rounded, color: dark ? const Color(0xFFDCD3FF) : const Color(0xFF40318F), size: 27),
          ]),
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
    final ink = Theme.of(context).colorScheme.onSurface;
    final border = dark ? const Color(0xFF39344B) : const Color(0xFFE8E1F4);
    final rawName = session?['deviceName']?.toString().trim() ?? '';
    final deviceName = rawName.isEmpty ? 'Android' : rawName;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF201D2A) : Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border),
      ),
      child: Row(children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(color: const Color(0xFFE4DEFF), borderRadius: BorderRadius.circular(20)),
          child: const NovynIcon(Icons.phone_android_rounded, color: Color(0xFF211B36), size: 29),
        ),
        const SizedBox(width: 15),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(deviceName, style: TextStyle(color: ink, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Current session', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 14)),
        ])),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          decoration: BoxDecoration(color: const Color(0xFFDDF4EA), borderRadius: BorderRadius.circular(24)),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            NovynIcon(Icons.circle, size: 9, color: Color(0xFF16A477)),
            SizedBox(width: 8),
            Text('Active now', style: TextStyle(color: Color(0xFF126D4E), fontSize: 12.5, fontWeight: FontWeight.w800)),
          ]),
        ),
      ]),
    );
  }
}

class _RemoteDeviceCard extends StatefulWidget {
  final Map<String, dynamic> session;
  final bool revoking;
  final VoidCallback onSignOut;

  const _RemoteDeviceCard({
    required this.session,
    required this.revoking,
    required this.onSignOut,
  });

  @override
  State<_RemoteDeviceCard> createState() => _RemoteDeviceCardState();
}

class _RemoteDeviceCardState extends State<_RemoteDeviceCard> {
  double _offset = 0;
  static const double _actionWidth = 96;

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
    final session = widget.session;
    final isWeb = session['client'] == 'web';
    final deviceName = session['deviceName']?.toString().trim() ?? '';
    final title = deviceName.isNotEmpty ? deviceName : (isWeb ? 'Web browser' : 'Novyn mobile app');
    final rawActiveAt = session['lastActiveAt'];
    final activeAt = rawActiveAt is num && rawActiveAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(rawActiveAt.toInt())
        : rawActiveAt is String ? DateTime.tryParse(rawActiveAt) : null;
    final activeLabel = activeAt == null
        ? (isWeb ? 'Web · Signed in' : 'Mobile · Signed in')
        : '${isWeb ? 'Web' : 'Mobile'} · Active ${_relativeTime(activeAt)}';
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Theme.of(context).colorScheme.onSurface;

    return SizedBox(
      height: 78,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: _actionWidth,
                child: Material(
                  color: const Color(0xFFE32424),
                  child: InkWell(
                    onTap: widget.revoking ? null : () {
                      setState(() => _offset = 0);
                      widget.onSignOut();
                    },
                    child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      widget.revoking
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const NovynIcon(Icons.logout_rounded, color: Colors.white, size: 24),
                      const SizedBox(height: 6),
                      const Text('Sign out', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
                    ])),
                  ),
                ),
              ),
            ),
          ),
          Transform.translate(
            offset: Offset(_offset, 0),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (details) {
                setState(() => _offset = (_offset + details.delta.dx).clamp(-_actionWidth, 0).toDouble());
              },
              onHorizontalDragEnd: (_) {
                setState(() => _offset = _offset <= -_actionWidth / 2 ? -_actionWidth : 0);
              },
              child: Container(
                color: dark ? const Color(0xFF201D2A) : Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                child: Row(children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF39324D) : const Color(0xFFE4DEFF),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: NovynIcon(isWeb ? Icons.laptop_rounded : Icons.phone_android_rounded,
                      color: dark ? const Color(0xFFDCD3FF) : const Color(0xFF211B36), size: 25),
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: ink, fontSize: 14.5, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(activeLabel, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5)),
                    ],
                  )),
                  const SizedBox(width: 8),
                  NovynIcon(Icons.chevron_right_rounded,
                    color: dark ? const Color(0xFFBEB6DD) : const Color(0xFFB8B0D4), size: 25),
                ]),
              ),
            ),
          ),
        ]),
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
              child: const NovynIcon(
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
