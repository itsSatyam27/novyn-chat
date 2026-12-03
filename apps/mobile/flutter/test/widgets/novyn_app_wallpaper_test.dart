import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/novyn_app_wallpaper.dart';

void main() {
  testWidgets('app background is a solid pastel derived from the accent',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));

    Future<Color> pumpWithAccent(Color accent) async {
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

      expect(find.byType(Image), findsNothing);
      expect(find.byType(DecoratedBox), findsNothing);
      expect(tester.takeException(), isNull);
      return tester.widget<ColoredBox>(find.byType(ColoredBox)).color;
    }

    final violet = await pumpWithAccent(const Color(0xFF8B5CF6));
    final teal = await pumpWithAccent(const Color(0xFF0D9488));

    expect(violet, isNot(teal));
    expect(violet.computeLuminance(), greaterThan(0.8));
    expect(teal.computeLuminance(), greaterThan(0.8));

    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('dark mode uses a solid dark accent-tinted surface',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF8B5CF6),
            brightness: Brightness.dark,
          ),
        ),
        home: const Scaffold(body: NovynAppWallpaper()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Image), findsNothing);
    final background = tester.widget<ColoredBox>(find.byType(ColoredBox)).color;
    expect(background.computeLuminance(), lessThan(0.2));
    expect(tester.takeException(), isNull);
  });
}
