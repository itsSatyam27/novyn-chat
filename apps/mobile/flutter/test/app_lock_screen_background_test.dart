import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/screens/security/app_lock_screen.dart';

void main() {
  test('App Lock keeps its opaque light page background', () {
    expect(
      AppLockScreen.backgroundColorForBrightness(Brightness.light),
      const Color(0xFFF7F5FF),
    );
  });

  test('App Lock keeps its opaque dark page background', () {
    expect(
      AppLockScreen.backgroundColorForBrightness(Brightness.dark),
      const Color(0xFF15131C),
    );
  });
}
