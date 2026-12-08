import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:provider/provider.dart';

import '../services/settings_service.dart';

class InAppNotificationAction {
  const InAppNotificationAction({
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.destructive = false,
    this.enabled = true,
    this.icon,
  });

  final String label;
  final VoidCallback onPressed;
  final bool primary;
  final bool destructive;
  final bool enabled;

  /// Optional icon used by the capsule style. When null, an icon is chosen
  /// from the label (Answer, Accept, Decline, Play...) and the flags above.
  final IconData? icon;
}

/// Compact in-app notification surface shared by messages, social events,
/// calls and game results.
///
/// The default look is the Novyn capsule (a dark "Dynamic Island" pill that
/// morphs open, with round icon buttons for actions). Set
/// [InAppNotificationBanner.capsuleEnabled] to false to get the previous
/// theme-aware card.
class InAppNotificationBanner extends StatelessWidget {
  const InAppNotificationBanner({
    super.key,
    required this.title,
    required this.body,
    required this.leading,
    this.subtitle,
    this.actions = const [],
    this.onTap,
    this.onDismiss,
    this.capsuleEnabled,
  });

  final String title;
  final String body;
  final Widget leading;
  final String? subtitle;
  final List<InAppNotificationAction> actions;
  final VoidCallback? onTap;
  final VoidCallback? onDismiss;
  final bool? capsuleEnabled;

  @override
  Widget build(BuildContext context) {
    final useCapsule = capsuleEnabled ??
        context.watch<SettingsService?>()?.capsuleNotificationsEnabled ?? true;
    if (useCapsule) {
      return _CapsuleBanner(
        title: title,
        body: body,
        leading: leading,
        subtitle: subtitle,
        actions: actions,
        onTap: onTap,
        onDismiss: onDismiss,
      );
    }
    return _ClassicBanner(
      title: title,
      body: body,
      leading: leading,
      subtitle: subtitle,
      actions: actions,
      onTap: onTap,
      onDismiss: onDismiss,
    );
  }
}

// ── Capsule style ────────────────────────────────────────────────────────────────────────────────────
//
// Motion spec:
//  • Expand  : circle (58px) widens to the full pill, easeOutCubic, 0-75% of 520ms
//  • Content : text + buttons fade in at 35-90% so they never look squashed
//  • Settle  : tiny scale 0.94 -> 1 with easeOutBack (soft overshoot)
//  • Swipe up: pill follows the finger, dismisses past 18px or a 350px/s flick
//  • Cancel  : spring back (mass 1, stiffness 320, damping 26)
//  • Ringing : two green rings pulse around the avatar (calls only)
//  • Press   : action buttons scale to 0.88 for 120ms
// The slide-in from above is provided by the overlay that hosts the banner.

class _CapsuleBanner extends StatefulWidget {
  const _CapsuleBanner({
    required this.title,
    required this.body,
    required this.leading,
    required this.actions,
    this.subtitle,
    this.onTap,
    this.onDismiss,
  });

  final String title;
  final String body;
  final Widget leading;
  final String? subtitle;
  final List<InAppNotificationAction> actions;
  final VoidCallback? onTap;
  final VoidCallback? onDismiss;

  @override
  State<_CapsuleBanner> createState() => _CapsuleBannerState();
}

class _DotStyle {
  const _DotStyle(this.icon, this.color, {this.foreground = Colors.white});
  final IconData icon;
  final Color color;
  final Color foreground;
}

class _CapsuleBannerState extends State<_CapsuleBanner>
    with TickerProviderStateMixin {
  static const double _height = 58;
  static const double _maxWidth = 360;
  static const double _collapsedWidth = 58;
  static const Color _green = Color(0xFF22C55E);
  static const Color _red = Color(0xFFEF4444);
  static const Color _neutral = Color(0x2EFFFFFF);

  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  late final AnimationController _exit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final AnimationController _drag = AnimationController.unbounded(vsync: this);
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  late final Animation<double> _width = CurvedAnimation(
    parent: _enter,
    curve: const Interval(0, .75, curve: Curves.easeOutCubic),
  );
  late final Animation<double> _content = CurvedAnimation(
    parent: _enter,
    curve: const Interval(.35, .9, curve: Curves.easeOut),
  );
  late final Animation<double> _settle = CurvedAnimation(
    parent: _enter,
    curve: const Interval(0, .8, curve: Curves.easeOutBack),
  );

  bool _started = false;
  bool _closing = false;

  bool get _ringing =>
      widget.actions.any((a) => a.label.trim().toLowerCase() == 'answer');

  @override
  void initState() {
    super.initState();
    if (_ringing) _pulse.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Respect the system "remove animations" setting.
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _enter.value = 1;
    } else {
      _enter.forward();
    }
  }

  @override
  void didUpdateWidget(covariant _CapsuleBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ringing && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!_ringing && _pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    _exit.dispose();
    _drag.dispose();
    _pulse.dispose();
    super.dispose();
  }

  // ── Gestures ───────────────────────────────────────────────────────────────────

  // Only dismissible banners react to swipes; banners controlled by their
  // owner (for example the game invitation overlay) stay put.
  bool get _canSwipe => widget.onDismiss != null && !_closing;

  void _onDragUpdate(DragUpdateDetails d) {
    if (!_canSwipe) return;
    _drag.stop();
    var dy = d.delta.dy;
    if (dy > 0 && _drag.value >= 0) dy *= .25; // rubber-band when pulled down
    _drag.value = (_drag.value + dy).clamp(-120.0, 24.0);
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_canSwipe) return;
    final velocity = d.primaryVelocity ?? 0;
    if (_drag.value < -18 || velocity < -350) {
      _dismissWithExit();
    } else {
      _drag.animateWith(SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 320, damping: 26),
        _drag.value,
        0,
        velocity,
      ));
    }
  }

  Future<void> _dismissWithExit() async {
    if (_closing) return;
    _closing = true;
    try {
      await _exit.forward();
    } catch (_) {
      // Overlay removed while the exit animation was running.
    }
    widget.onDismiss?.call();
  }

  // ── Actions ────────────────────────────────────────────────────────────────────

  /// Navigation-style actions are hidden when the whole capsule is tappable,
  /// and "Dismiss" is replaced by the swipe gesture. At most two round
  /// buttons fit in the pill.
  List<InAppNotificationAction> _visibleActions() {
    final list = widget.actions.where((a) {
      final label = a.label.trim().toLowerCase();
      if (label == 'dismiss') return false;
      final navigation = a.primary &&
          !a.destructive &&
          (label.startsWith('open') || label.startsWith('view'));
      if (navigation && widget.onTap != null) return false;
      return true;
    }).toList();
    return list.length > 2 ? list.sublist(list.length - 2) : list;
  }

  _DotStyle _dotFor(InAppNotificationAction a) {
    final label = a.label.trim().toLowerCase();
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final neutral = dark ? _neutral : colors.surfaceContainerHighest;
    final neutralForeground = dark ? Colors.white : colors.onSurfaceVariant;
    if (a.icon != null) {
      return _DotStyle(
        a.icon!,
        a.destructive ? _red : (a.primary ? _green : neutral),
        foreground: a.destructive || a.primary ? Colors.white : neutralForeground,
      );
    }
    if (a.destructive) {
      return _DotStyle(
        _ringing ? Icons.call_end_rounded : Icons.close_rounded,
        _red,
      );
    }
    if (label == 'answer' || label == 'join' || label == 'call back') {
      return const _DotStyle(Icons.call_rounded, _green);
    }
    if (label == 'accept') return const _DotStyle(Icons.check_rounded, _green);
    if (label.startsWith('play')) {
      return const _DotStyle(Icons.play_arrow_rounded, _green);
    }
    if (a.primary) {
      return const _DotStyle(Icons.arrow_forward_rounded, _green);
    }
    return _DotStyle(Icons.close_rounded, neutral, foreground: neutralForeground);
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final pillTop = colors.surfaceContainerHighest;
    final pillBottom = colors.surface;
    final titleColor = colors.onSurface;
    final bodyColor = colors.onSurfaceVariant;
    final borderColor = colors.outlineVariant.withValues(alpha: dark ? .34 : .72);
    final shadowColor = Colors.black.withValues(alpha: dark ? .34 : .12);
    final actions = _visibleActions();
    final subtitle = widget.subtitle?.trim() ?? '';

    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final available =
              constraints.maxWidth.isFinite ? constraints.maxWidth : _maxWidth;
          final full = math.min(available, _maxWidth);
          final row = _buildRow(actions, subtitle, full, titleColor, bodyColor);

          return Align(
            alignment: Alignment.topCenter,
            heightFactor: 1,
            child: Semantics(
              container: true,
              liveRegion: true,
              label: '${widget.title}. ${widget.body}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap,
                onVerticalDragUpdate: _onDragUpdate,
                onVerticalDragEnd: _onDragEnd,
                // Only transform/opacity/width change per frame; the row is
                // built once and passed as the AnimatedBuilder child.
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_enter, _exit, _drag]),
                    child: row,
                    builder: (context, child) {
                      final open = _width.value.clamp(0.0, 1.0);
                      final w = lerpDouble(_collapsedWidth, full, open)!;
                      final scale = .94 + .06 * _settle.value;
                      final drop = (1 - open) * -14;
                      final exit = Curves.easeInCubic.transform(_exit.value);
                      final y = drop + _drag.value - exit * (_height + 70);
                      return Transform.translate(
                        offset: Offset(0, y),
                        child: Transform.scale(
                          scale: scale,
                          child: Opacity(
                            opacity: (1 - _exit.value).clamp(0.0, 1.0),
                            child: Container(
                              width: w,
                              height: _height,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(_height / 2),
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [pillTop, pillBottom],
                                ),
                                border: Border.all(
                                  color: borderColor,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: shadowColor,
                                    blurRadius: dark ? 28 : 20,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(_height / 2),
                                child: OverflowBox(
                                  minWidth: full,
                                  maxWidth: full,
                                  alignment: Alignment.center,
                                  child: Opacity(
                                    opacity: _content.value.clamp(0.0, 1.0),
                                    child: child,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRow(
    List<InAppNotificationAction> actions,
    String subtitle,
    double full,
    Color titleColor,
    Color bodyColor,
  ) {
    return SizedBox(
      width: full,
      height: _height,
      child: Row(
        children: [
          const SizedBox(width: 8),
          _buildLeading(),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: titleColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.1,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  widget.body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: bodyColor,
                    fontSize: 11.5,
                    height: 1.2,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: bodyColor.withValues(alpha: .82),
                      fontSize: 10.5,
                      height: 1.2,
                    ),
                  ),
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: 8),
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              _CapsuleActionButton(
                label: actions[i].label,
                style: _dotFor(actions[i]),
                enabled: actions[i].enabled,
                onPressed: actions[i].onPressed,
              ),
            ],
            const SizedBox(width: 8),
          ] else if (widget.onTap != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 12),
              child: Icon(
                Icons.chevron_right_rounded,
                color: bodyColor,
                size: 22,
              ),
            )
          else
            const SizedBox(width: 14),
        ],
      ),
    );
  }

  Widget _buildLeading() {
    final base = SizedBox(
      width: 42,
      height: 42,
      child: ClipOval(child: widget.leading),
    );
    if (!_ringing) return base;
    return SizedBox(
      width: 42,
      height: 42,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          // Two rings half a cycle apart. Scale stays <= 1.3 so the rings are
          // never clipped by the pill's 58px height.
          for (final phase in const [0.0, .5])
            AnimatedBuilder(
              animation: _pulse,
              builder: (_, __) {
                final t = (_pulse.value + phase) % 1.0;
                return Opacity(
                  opacity: (1 - t) * .9,
                  child: Transform.scale(
                    scale: 1 + t * .3,
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
                      ),
                    ),
                  ),
                );
              },
            ),
          base,
        ],
      ),
    );
  }
}

class _CapsuleActionButton extends StatefulWidget {
  const _CapsuleActionButton({
    required this.label,
    required this.style,
    required this.enabled,
    required this.onPressed,
  });

  final String label;
  final _DotStyle style;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  State<_CapsuleActionButton> createState() => _CapsuleActionButtonState();
}

class _CapsuleActionButtonState extends State<_CapsuleActionButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final glow = widget.enabled && style.color.a > .5;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.enabled ? widget.onPressed : null,
        child: AnimatedOpacity(
          opacity: widget.enabled ? 1 : .4,
          duration: const Duration(milliseconds: 150),
          child: AnimatedScale(
            scale: _pressed ? .88 : 1,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: style.color,
                shape: BoxShape.circle,
                boxShadow: glow
                    ? [
                        BoxShadow(
                          color: style.color.withValues(alpha: .45),
                          blurRadius: 14,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: Icon(style.icon, color: style.foreground, size: 21),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Classic card (previous design, kept as a fallback) ───────────────────────────────────────────────

class _ClassicBanner extends StatelessWidget {
  const _ClassicBanner({
    required this.title,
    required this.body,
    required this.leading,
    required this.actions,
    this.subtitle,
    this.onTap,
    this.onDismiss,
  });

  final String title;
  final String body;
  final Widget leading;
  final String? subtitle;
  final List<InAppNotificationAction> actions;
  final VoidCallback? onTap;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;

    final content = Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: dark ? .62 : .72),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .28 : .12),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(width: 42, height: 42, child: leading),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colors.onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontSize: 12.5,
                        height: 1.28,
                      ),
                    ),
                    if (subtitle?.trim().isNotEmpty == true) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant.withValues(alpha: .82),
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onDismiss != null) ...[
                const SizedBox(width: 3),
                IconButton(
                  onPressed: onDismiss,
                  tooltip: 'Dismiss',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                for (var index = 0; index < actions.length; index++) ...[
                  if (index > 0) const SizedBox(width: 8),
                  Expanded(child: _ActionButton(action: actions[index])),
                ],
              ],
            ),
          ],
        ],
      ),
    );

    return Material(
      color: Colors.transparent,
      child: onTap == null
          ? content
          : InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(19),
              child: content,
            ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.action});

  final InAppNotificationAction action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    if (action.destructive) {
      return OutlinedButton(
        onPressed: action.enabled ? action.onPressed : null,
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.error,
          minimumSize: const Size(0, 34),
          maximumSize: const Size(double.infinity, 34),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: shape,
          side: BorderSide(color: colors.error.withValues(alpha: .42)),
        ),
        child: Text(
          action.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      );
    }
    if (action.primary) {
      return FilledButton(
        onPressed: action.enabled ? action.onPressed : null,
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          minimumSize: const Size(0, 34),
          maximumSize: const Size(double.infinity, 34),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: shape,
        ),
        child: Text(
          action.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      );
    }
    return OutlinedButton(
      onPressed: action.enabled ? action.onPressed : null,
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.onSurface,
        minimumSize: const Size(0, 34),
        maximumSize: const Size(double.infinity, 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: shape,
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Text(
        action.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }
}
