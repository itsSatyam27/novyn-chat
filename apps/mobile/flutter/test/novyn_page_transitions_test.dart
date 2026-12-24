import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/novyn_page_route.dart';

void main() {
  test('shared Novyn page transition builder is available', () {
    const builder = NovynPageTransitionsBuilder();
    expect(builder, isA<PageTransitionsBuilder>());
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
