import 'package:flutter/material.dart';

/// Shared title/action/avatar row for the main Novyn destinations.
///
/// Keeping the avatar and action area in fixed trailing slots makes the
/// header land in the same place on every tab while only the title changes.
class NovynMainTabHeader extends StatelessWidget {
  const NovynMainTabHeader({
    super.key,
    required this.title,
    this.leading,
    this.actions,
    this.avatarAction,
    this.padding = const EdgeInsets.fromLTRB(20, 12, 14, 8),
  });

  final String title;
  final Widget? leading;
  final Widget? actions;
  final Widget? avatarAction;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Padding(
      padding: padding,
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            if (leading != null) ...[
              SizedBox(
                width: 40,
                height: 44,
                child: Center(child: leading),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: ClipRect(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 230),
                  reverseDuration: const Duration(milliseconds: 190),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    final slide = Tween<Offset>(
                      begin: const Offset(0, .14),
                      end: Offset.zero,
                    ).animate(animation);
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(position: slide, child: child),
                    );
                  },
                  child: Align(
                    key: ValueKey<String>(title),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 28,
                        height: 1.08,
                        letterSpacing: -1.15,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (actions != null) ...[
              const SizedBox(width: 8),
              actions!,
            ],
            if (avatarAction != null) ...[
              const SizedBox(width: 8),
              SizedBox(
                width: 42,
                height: 42,
                child: avatarAction!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
