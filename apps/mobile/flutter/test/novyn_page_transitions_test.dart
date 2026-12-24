import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/novyn_page_route.dart';
import 'package:novyn/utils/main_tab_swipe.dart';

void main() {
  test('shared Novyn page transition builder is available', () {
    const builder = NovynPageTransitionsBuilder();
    expect(builder, isA<PageTransitionsBuilder>());
  });

  test('shared profile header morph is limited to Games, Calls and Settings', () {
    expect(
      usesSharedProfileHeaderMorph(fromIndex: 1, toIndex: 2),
      isTrue,
    );
    expect(
      usesSharedProfileHeaderMorph(fromIndex: 2, toIndex: 3),
      isTrue,
    );
    expect(
      usesSharedProfileHeaderMorph(fromIndex: 3, toIndex: 1),
      isTrue,
    );
    expect(
      usesSharedProfileHeaderMorph(fromIndex: 0, toIndex: 1),
      isFalse,
    );
    expect(
      usesSharedProfileHeaderMorph(fromIndex: 2, toIndex: 0),
      isFalse,
    );
    expect(
      usesSharedProfileHeaderMorph(fromIndex: 2, toIndex: 2),
      isFalse,
    );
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
