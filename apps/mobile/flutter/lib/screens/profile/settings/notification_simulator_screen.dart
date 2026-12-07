// In-app notification simulation for Novyn.
//
// Reuses InAppNotificationBanner (capsule style) + NovynTheme so it follows
// light/dark + accent. No providers or services needed: push the route from
// anywhere, for example:
//   Navigator.push(context, MaterialPageRoute(
//     builder: (_) => const NotificationSimulatorScreen()));

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/novyn_theme.dart';
import '../../../widgets/in_app_notification_banner.dart';

enum _Kind { message, group, friend, call, gameTurn, gameResult }

class _Scenario {
  const _Scenario(this.kind, this.label, this.hint, this.icon, this.color);

  final _Kind kind;
  final String label;
  final String hint;
  final IconData icon;
  final Color color;
}

const _scenarios = <_Scenario>[
  _Scenario(_Kind.message, 'New message', 'Tap to open chat',
      Icons.chat_bubble_rounded, Color(0xFF6D5DFC)),
  _Scenario(_Kind.group, 'Group message', 'Mentions & replies',
      Icons.groups_rounded, Color(0xFF0E9AA7)),
  _Scenario(_Kind.friend, 'Friend request', 'Accept / Decline',
      Icons.person_add_alt_1_rounded, Color(0xFFE0589B)),
  _Scenario(_Kind.call, 'Incoming call', 'Answer / Decline',
      Icons.call_rounded, Color(0xFF15803D)),
  _Scenario(_Kind.gameTurn, 'Game turn', 'Ludo & chess moves',
      Icons.casino_rounded, Color(0xFFD97706)),
  _Scenario(_Kind.gameResult, 'Game result', 'Win / loss summary',
      Icons.emoji_events_rounded, Color(0xFF7C3AED)),
];

class NotificationSimulatorScreen extends StatefulWidget {
  const NotificationSimulatorScreen({super.key});

  @override
  State<NotificationSimulatorScreen> createState() =>
      _NotificationSimulatorScreenState();
}

class _NotificationSimulatorScreenState
    extends State<NotificationSimulatorScreen> {
  _Kind? _active;
  int _tick = 0; // forces a fresh banner when the same scenario repeats
  Timer? _timer;
  String? _lastAction;
  bool _sound = true;
  bool _vibrate = true;
  bool _playing = false;

  @override
  void dispose() {
    _playing = false;
    _timer?.cancel();
    super.dispose();
  }

  _Scenario _scenarioOf(_Kind kind) =>
      _scenarios.firstWhere((s) => s.kind == kind);

  void _show(_Kind kind, {Duration? duration}) {
    _timer?.cancel();
    setState(() {
      _active = kind;
      _tick++;
      _lastAction = null;
    });
    if (_vibrate) HapticFeedback.lightImpact();
    if (_sound) SystemSound.play(SystemSoundType.click);
    final life = duration ??
        (kind == _Kind.call
            ? const Duration(seconds: 8)
            : const Duration(milliseconds: 4200));
    _timer = Timer(life, _dismiss);
  }

  void _dismiss() {
    _timer?.cancel();
    if (!mounted) return;
    setState(() => _active = null);
  }

  void _act(String text) {
    _timer?.cancel();
    if (!mounted) return;
    setState(() {
      _active = null;
      _lastAction = text;
    });
  }

  Future<void> _togglePlayAll() async {
    if (_playing) {
      setState(() => _playing = false);
      _dismiss();
      return;
    }
    setState(() => _playing = true);
    for (final s in _scenarios) {
      if (!_playing || !mounted) break;
      _show(s.kind, duration: const Duration(milliseconds: 2800));
      await Future<void>.delayed(const Duration(milliseconds: 3500));
    }
    if (!mounted) return;
    setState(() => _playing = false);
    _dismiss();
  }

  // ── Banner content per scenario ─────────────────────────────────────────────────────────────

  Widget _avatar(String initials, Color c) => Container(
        decoration: BoxDecoration(
          color: c.withValues(alpha: .16),
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Text(
          initials,
          style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 14),
        ),
      );

  Widget _iconTile(IconData icon, Color c) => Container(
        decoration: BoxDecoration(
          color: c.withValues(alpha: .16),
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: c, size: 22),
      );

  Widget _banner(_Kind kind) {
    final s = _scenarioOf(kind);
    switch (kind) {
      case _Kind.message:
        return InAppNotificationBanner(
          title: 'Aarav Sharma',
          body: 'Bro kal ka plan final hai na? Ludo room bana diya 🎲',
          leading: _avatar('AS', s.color),
          onTap: () => _act('Opened chat with Aarav'),
          onDismiss: _dismiss,
        );
      case _Kind.group:
        return InAppNotificationBanner(
          title: 'Novyn Squad',
          body: 'Riya: @you chess ka rematch kab? Sab wait kar rahe hain',
          leading: _iconTile(Icons.groups_rounded, s.color),
          onTap: () => _act('Opened Novyn Squad'),
          onDismiss: _dismiss,
        );
      case _Kind.friend:
        return InAppNotificationBanner(
          title: 'Friend request',
          body: 'Kabir Mehta wants to connect with you',
          subtitle: '4 mutual friends',
          leading: _avatar('KM', s.color),
          onDismiss: _dismiss,
          actions: [
            InAppNotificationAction(
              label: 'Decline',
              destructive: true,
              onPressed: () => _act('Declined Kabir'),
            ),
            InAppNotificationAction(
              label: 'Accept',
              primary: true,
              onPressed: () => _act('You and Kabir are now friends'),
            ),
          ],
        );
      case _Kind.call:
        return InAppNotificationBanner(
          title: 'Incoming voice call',
          body: 'Priya Nair is calling you…',
          leading: _iconTile(Icons.call_rounded, s.color),
          onDismiss: _dismiss,
          actions: [
            InAppNotificationAction(
              label: 'Decline',
              destructive: true,
              onPressed: () => _act('Call declined'),
            ),
            InAppNotificationAction(
              label: 'Answer',
              primary: true,
              onPressed: () => _act('Call answered'),
            ),
          ],
        );
      case _Kind.gameTurn:
        return InAppNotificationBanner(
          title: 'Your turn · Ludo',
          body: 'Aarav rolled a 6 and captured your token',
          leading: _iconTile(Icons.casino_rounded, s.color),
          onDismiss: _dismiss,
          actions: [
            InAppNotificationAction(
              label: 'Later',
              onPressed: () => _act('Turn skipped for now'),
            ),
            InAppNotificationAction(
              label: 'Play now',
              primary: true,
              onPressed: () => _act('Joined game room #482'),
            ),
          ],
        );
      case _Kind.gameResult:
        return InAppNotificationBanner(
          title: 'You won! 🏆',
          body: 'Checkmate in 24 moves against Riya',
          leading: _iconTile(Icons.emoji_events_rounded, s.color),
          onTap: () => _act('Opened match summary'),
          onDismiss: _dismiss,
        );
    }
  }

  // ── UI ───────────────────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = NovynTheme.textPrimary(context);
    final meta = NovynTheme.textSecondary(context);

    return Container(
      color: NovynTheme.pageBg(context),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              Row(
                children: [
                  _RoundButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    onTap: () => Navigator.maybePop(context),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Notification preview',
                          style: TextStyle(
                            color: ink,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'See how in-app alerts look & behave',
                          style: TextStyle(color: meta, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _Stage(
                banner: _active == null
                    ? null
                    : KeyedSubtree(
                        key: ValueKey('${_active!.name}-$_tick'),
                        child: _banner(_active!),
                      ),
                lastAction: _lastAction,
                playing: _playing,
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 48,
                child: FilledButton.icon(
                  onPressed: _togglePlayAll,
                  icon: Icon(
                    _playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                  ),
                  label: Text(
                    _playing ? 'Stop simulation' : 'Play full simulation',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'Try a scenario',
                style: TextStyle(
                  color: ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.5,
                children: [
                  for (final s in _scenarios)
                    _ScenarioTile(
                      scenario: s,
                      selected: _active == s.kind,
                      onTap: () {
                        if (_playing) setState(() => _playing = false);
                        _show(s.kind);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 22),
              Container(
                decoration: BoxDecoration(
                  color: NovynTheme.cardBg(context),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Column(
                  children: [
                    SwitchListTile(
                      value: _sound,
                      onChanged: (v) => setState(() => _sound = v),
                      secondary:
                          Icon(Icons.volume_up_rounded, color: colors.primary),
                      title: Text('In-app sound',
                          style: TextStyle(
                              color: ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 14)),
                      subtitle: Text('Soft tick when an alert arrives',
                          style: TextStyle(color: meta, fontSize: 12)),
                    ),
                    Divider(height: 1, color: NovynTheme.divider(context)),
                    SwitchListTile(
                      value: _vibrate,
                      onChanged: (v) => setState(() => _vibrate = v),
                      secondary:
                          Icon(Icons.vibration_rounded, color: colors.primary),
                      title: Text('In-app vibration',
                          style: TextStyle(
                              color: ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 14)),
                      subtitle: Text('Light haptic on every alert',
                          style: TextStyle(color: meta, fontSize: 12)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Center(
                child: Text(
                  'Swipe a capsule up to dismiss it',
                  style: TextStyle(color: meta, fontSize: 11.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Stage (fake chat screen where the banner drops in) ────────────────────────────────────────────────────

class _Stage extends StatelessWidget {
  const _Stage({
    required this.banner,
    required this.lastAction,
    required this.playing,
  });

  final Widget? banner;
  final String? lastAction;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bubble = colors.primary.withValues(alpha: dark ? .22 : .10);
    final bubbleMine = colors.primary.withValues(alpha: dark ? .45 : .22);

    Widget bar(double w, {bool mine = false}) => Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: w,
            height: 34,
            decoration: BoxDecoration(
              color: mine ? bubbleMine : bubble,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        );

    return Container(
      height: 330,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: colors.outlineVariant),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF14142B), Color(0xFF0C0D16)]
              : const [Color(0xFFF1EEFF), Color(0xFFFFFFFF)],
        ),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 84, 16, 16),
            child: Column(
              children: [
                bar(170),
                const SizedBox(height: 10),
                bar(120),
                const SizedBox(height: 10),
                bar(210, mine: true),
                const SizedBox(height: 10),
                bar(140, mine: true),
                const SizedBox(height: 10),
                bar(190),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Container(
              height: 62,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              color: colors.surface.withValues(alpha: .6),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: colors.primary.withValues(alpha: .2),
                    child: Icon(Icons.person_rounded,
                        size: 18, color: colors.primary),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 96,
                    height: 10,
                    decoration: BoxDecoration(
                      color: colors.onSurface.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (banner == null && lastAction == null)
            Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: .85),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'Pick a scenario below',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          if (lastAction != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.check_rounded,
                          size: 16, color: Colors.white),
                      const SizedBox(width: 6),
                      Text(
                        lastAction!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (playing)
            Positioned(
              right: 12,
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFFDECEC),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  '● LIVE',
                  style: TextStyle(
                    color: Color(0xFFC62828),
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: .4,
                  ),
                ),
              ),
            ),
          Positioned(
            left: 10,
            right: 10,
            top: 10,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 380),
              reverseDuration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) => SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, -.6),
                  end: Offset.zero,
                ).animate(anim),
                child: FadeTransition(opacity: anim, child: child),
              ),
              child: banner ?? const SizedBox.shrink(key: ValueKey('none')),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Scenario tile ──────────────────────────────────────────────────────────────────────────────

class _ScenarioTile extends StatelessWidget {
  const _ScenarioTile({
    required this.scenario,
    required this.selected,
    required this.onTap,
  });

  final _Scenario scenario;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final c = scenario.color;

    return Material(
      color: NovynTheme.cardBg(context),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? c : colors.outlineVariant,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: c.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(scenario.icon, color: c, size: 20),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    scenario.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    scenario.hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: NovynTheme.cardBg(context),
      shape: CircleBorder(side: BorderSide(color: colors.outlineVariant)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 17, color: colors.onSurface),
        ),
      ),
    );
  }
}
