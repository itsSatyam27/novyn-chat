import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../services/settings_service.dart';
import '../../../theme/novyn_theme.dart';
import 'package:novyn/services/haptic_service.dart';

const _accessibilityChannel = MethodChannel('com.example.novyn/accessibility');

class AccessibilityScreen extends StatelessWidget {
  const AccessibilityScreen({super.key});

  // Keep the existing 95% default exactly as it is.
  static const _fontScales = <double>[0.85, 0.95, 1.20, 1.28, 1.35];
  static const _fontLabels = <String>[
    'Small',
    'Default',
    'Large',
    'Larger',
    'Largest',
  ];

  int _fontLevel(double value) {
    var closest = 0;
    var distance = double.infinity;
    for (var i = 0; i < _fontScales.length; i++) {
      final nextDistance = (value - _fontScales[i]).abs();
      if (nextDistance < distance) {
        closest = i;
        distance = nextDistance;
      }
    }
    return closest;
  }

  Future<void> _openAndroidAccessibility(BuildContext context) async {
    if (!Platform.isAndroid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Open your device Settings and choose Accessibility.'),
        ),
      );
      return;
    }
    try {
      await _accessibilityChannel.invokeMethod<void>(
        'openAccessibilitySettings',
      );
    } on PlatformException {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open Android Accessibility settings.'),
        ),
      );
    } on MissingPluginException {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Accessibility settings are not available right now.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final level = _fontLevel(settings.fontSize);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final page = NovynTheme.pageBg(context);
    final surface = NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    final border = NovynTheme.settingsCardOutline(context, lightColor: const Color(0xFFE8E2F2));
    final ink = Theme.of(context).colorScheme.onSurface;
    const lavender = Color(0xFFE2D9FF);
    const yellow = Color(0xFFFFEAA8);
    const mint = Color(0xFFD4F1E7);

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 30),
          children: [
            _ScreenHeader(
              title: 'Accessibility',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 8),
            _sectionHeader(context, 'DISPLAY'),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 17),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: border),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      _iconBox(context, Icons.text_fields_rounded, lavender),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('Font size', style: TextStyle(
                          fontSize: 15.5, fontWeight: FontWeight.w700, color: ink)),
                      ),
                      _valuePill(context, '${(settings.fontSize * 100).round()}%'),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
                      decoration: BoxDecoration(
                        color: dark ? const Color(0xFF292536) : const Color(0xFFF7F3FE),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        'Hey! Are we still on for today?',
                        style: TextStyle(color: ink, fontSize: 15 * settings.fontSize,
                          fontWeight: FontWeight.w500),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: List.generate(_fontLabels.length, (index) {
                      final selected = level == index;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: index == _fontLabels.length - 1 ? 0 : 6,
                          ),
                          child: _FontSizeChoice(
                            label: _fontLabels[index],
                            value: _fontScales[index],
                            selected: selected,
                            onTap: () {
                              if (settings.fontSize == _fontScales[index]) return;
                              HapticService.vibrate(NovynHapticType.selection);
                              settings.setFontSize(_fontScales[index]);
                            },
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _ToggleSurface(
              icon: Icons.contrast_rounded,
              title: 'High contrast',
              value: settings.highContrast,
              onChanged: settings.setHighContrast,
              fill: yellow,
            ),
            const SizedBox(height: 22),
            _sectionHeader(context, 'MOTION'),
            _ToggleSurface(
              icon: Icons.trending_up_rounded,
              title: 'Reduce motion',
              value: settings.reduceMotion,
              onChanged: settings.setReduceMotion,
              fill: mint,
            ),
            const SizedBox(height: 18),
            Material(
              color: surface,
              borderRadius: BorderRadius.circular(26),
              child: InkWell(
                onTap: () {
                  HapticService.vibrate(NovynHapticType.selection);
                  _openAndroidAccessibility(context);
                },
                borderRadius: BorderRadius.circular(26),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: border, width: 1.2),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('Android accessibility settings', style: TextStyle(
                        color: ink, fontSize: 15, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 9),
                      Icon(Icons.open_in_new_rounded, color: ink, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static BoxDecoration _surfaceDecoration(BuildContext context, Color fill) {
    return BoxDecoration(
      color: NovynTheme.settingsCardSurface(context, lightColor: fill),
      borderRadius: BorderRadius.circular(26),
      border: Border.all(color: NovynTheme.settingsCardOutline(context, lightColor: const Color(0xFFE8DED5))),
    );
  }

  static Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 9),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  static Widget _iconBox(BuildContext context, IconData icon, Color fill) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: Icon(icon, color: const Color(0xFF211829), size: 21),
    );
  }

  static Widget _valuePill(BuildContext context, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        value,
        style: TextStyle(
          color: const Color(0xFF211829),
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _FontSizeChoice extends StatelessWidget {
  const _FontSizeChoice({
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final double value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = colors.onSurface;
    const selectedForeground = Colors.white;
    return Material(
      color: selected
          ? const Color(0xFF211728)
          : NovynTheme.settingsCardSurface(context, lightColor: const Color(0xFFF7F3FE)),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          constraints: const BoxConstraints(minHeight: 92),
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? const Color(0xFF211728)
                  : NovynTheme.settingsCardOutline(
                      context,
                      lightColor: const Color(0xFFE8DED5),
                    ),
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'A',
                style: TextStyle(
                  color: selected ? selectedForeground : foreground,
                  fontSize: 15 + ((value - .85) * 20),
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                  color: selected ? selectedForeground : foreground,
                  fontSize: 10.5,
                  height: 1.05,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToggleSurface extends StatelessWidget {
  const _ToggleSurface({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    required this.fill,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Color fill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final surface = NovynTheme.settingsCardSurface(context, lightColor: Colors.white);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: NovynTheme.settingsCardOutline(
            context, lightColor: const Color(0xFFE8E2F2)),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(icon, color: const Color(0xFF211829), size: 21),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(title, style: TextStyle(
              color: ink, fontSize: 15.5, fontWeight: FontWeight.w700)),
          ),
          Switch.adaptive(
            value: value,
            activeColor: Colors.white,
            activeTrackColor: const Color(0xFFF05A16),
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: theme.brightness == Brightness.dark
                ? const Color(0xFF454252)
                : const Color(0xFFCFC8E6),
            trackOutlineColor: MaterialStateProperty.all(Colors.transparent),
            onChanged: (next) {
              HapticService.vibrate(NovynHapticType.selection);
              onChanged(next);
            },
          ),
        ],
      ),
    );
  }
}

class _ScreenHeader extends StatelessWidget {
  const _ScreenHeader({required this.title, required this.onBack});
  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: Row(
        children: [
          Material(
            color: theme.colorScheme.surface,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () {
                HapticService.vibrate(NovynHapticType.light);
                onBack();
              },
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(Icons.arrow_back_ios_new_rounded,
                    size: 18, color: theme.colorScheme.onSurface),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: theme.colorScheme.onSurface,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
