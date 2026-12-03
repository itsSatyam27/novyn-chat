import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/novyn_app_wallpaper.dart';

void main() {
  testWidgets('app wallpaper renders and follows the active accent',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));

    Future<ColorFilter> pumpWithAccent(Color accent) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: accent,
              brightness: Brightness.light,
            ),
          ),
          home: const Scaffold(body: NovynAppWallpaper()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(ColorFiltered), findsOneWidget);
      expect(tester.takeException(), isNull);
      return tester.widget<ColorFiltered>(find.byType(ColorFiltered)).colorFilter;
    }

    final violetFilter = await pumpWithAccent(const Color(0xFF8B5CF6));
    final tealFilter = await pumpWithAccent(const Color(0xFF0D9488));
    expect(tealFilter, isNot(violetFilter));

    await tester.binding.setSurfaceSize(null);
  });
}
