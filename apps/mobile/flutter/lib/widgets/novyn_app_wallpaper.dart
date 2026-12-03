import 'package:flutter/material.dart';

/// Shared Novyn app wallpaper behind app routes and main tabs.
/// Individual conversations retain their own wallpaper setting.
class NovynAppWallpaper extends StatelessWidget {
  const NovynAppWallpaper({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: ColorFiltered(
              colorFilter: ColorFilter.mode(
                accent.withValues(alpha: isDark ? 0.30 : 0.20),
                BlendMode.color,
              ),
              child: Image.asset(
                'assets/images/novyn_app_wallpaper.webp',
                fit: BoxFit.cover,
                alignment: Alignment.center,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
              ),
            ),
          ),
        ),
        if (isDark)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.74),
            ),
          ),
        if (isDark)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accent.withValues(alpha: 0.08),
                    Colors.transparent,
                    accent.withValues(alpha: 0.11),
                  ],
                ),
              ),
            ),
          ),
        if (!isDark)
          Positioned.fill(
            child: ColoredBox(
              color: accent.withValues(alpha: 0.025),
            ),
          ),
      ],
    );
  }
}
