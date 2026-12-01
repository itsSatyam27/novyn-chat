import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/novyn_chat_wallpaper.dart';

void main() {
  testWidgets('chat wallpaper adapts to viewport size and theme accent',
      (tester) async {
    Future<void> pumpWallpaper({
      required Size size,
      required Color accent,
    }) async {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: accent,
              brightness: Brightness.light,
            ),
          ),
          home: const Scaffold(
            body: NovynChatWallpaper(
              child: Center(child: Text('Chats remain readable')),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Chats remain readable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await pumpWallpaper(
      size: const Size(320, 640),
      accent: const Color(0xFF6D5DFC),
    );
    await pumpWallpaper(
      size: const Size(600, 1000),
      accent: const Color(0xFF0D9488),
    );

    await tester.binding.setSurfaceSize(null);
  });
}
