import 'package:flutter/material.dart';

/// Solid accent-tinted app background behind app routes and main tabs.
/// Individual conversations retain their own wallpaper setting.
class NovynAppWallpaper extends StatelessWidget {
  const NovynAppWallpaper({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;

    // Keep light mode airy and pastel; in dark mode tint the existing dark
    // surface so foreground content remains comfortably readable.
    final background = isDark
        ? Color.lerp(theme.colorScheme.surface, accent, 0.12)!
        : Color.lerp(Colors.white, accent, 0.10)!;

    return ColoredBox(color: background);
  }
}
