import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/theme/novyn_theme.dart';
import 'package:novyn/widgets/novyn_page_route.dart';

void main() {
  test('Novyn morph transitions are configured on every platform', () {
    final theme = NovynTheme.lightTheme();

    for (final platform in TargetPlatform.values) {
      expect(
        theme.pageTransitionsTheme.builders[platform],
        isA<NovynPageTransitionsBuilder>(),
        reason: '$platform should use the shared Novyn transition',
      );
    }
  });

  test('explicit Novyn routes keep short, purposeful timings', () {
    final standard = NovynPageRoute<void>(
      child: const SizedBox.shrink(),
    );
    final settings = NovynPageRoute<void>(
      child: const SizedBox.shrink(),
      settingsPage: true,
    );
    final chat = NovynPageRoute<void>(
      child: const SizedBox.shrink(),
      chatPage: true,
    );

    expect(standard.transitionDuration, const Duration(milliseconds: 220));
    expect(settings.transitionDuration, const Duration(milliseconds: 195));
    expect(chat.transitionDuration, const Duration(milliseconds: 210));
    expect(standard.reverseTransitionDuration, const Duration(milliseconds: 185));
    expect(settings.reverseTransitionDuration, const Duration(milliseconds: 175));
    expect(chat.reverseTransitionDuration, const Duration(milliseconds: 190));
  });
}
