import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:novyn/widgets/novyn_icon.dart';

void main() {
  group('NovynIcon', () {
    test('maps common Material and Lucide icon data to Hugeicons', () {
      expect(NovynIcon.hasHugeiconsMapping(Icons.search_rounded), isTrue);
      expect(NovynIcon.hasHugeiconsMapping(Icons.call_rounded), isTrue);
      expect(NovynIcon.hasHugeiconsMapping(Icons.notifications_off_rounded), isTrue);
      expect(NovynIcon.hasHugeiconsMapping(LucideIcons.settings), isTrue);
      expect(NovynIcon.hasHugeiconsMapping(LucideIcons.gamepad2), isTrue);
    });

    testWidgets('renders a HugeIcon and remains compatible with Icon finders',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NovynIcon(
              Icons.search_rounded,
              size: 24,
              color: Colors.deepPurple,
            ),
          ),
        ),
      );

      expect(find.byType(HugeIcon), findsOneWidget);
      expect(find.byIcon(Icons.search_rounded), findsOneWidget);
    });

    testWidgets('compacts navigation glyphs and preserves tiny inline icons',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                NovynIcon(Icons.search_rounded, size: 24),
                NovynIcon(Icons.close_rounded, size: 18),
                NovynIcon(Icons.info_outline_rounded, size: 15),
              ],
            ),
          ),
        ),
      );

      final glyphs = tester.widgetList<HugeIcon>(find.byType(HugeIcon)).toList();
      expect(glyphs, hasLength(3));
      expect(glyphs[0].size, closeTo(19.2, 0.001));
      expect(glyphs[1].size, closeTo(14.4, 0.001));
      expect(glyphs[2].size, 15);
    });

    testWidgets('compacts icons that use the default Material size',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NovynIcon(Icons.settings_outlined),
          ),
        ),
      );

      final glyph = tester.widget<HugeIcon>(find.byType(HugeIcon));
      expect(glyph.size, closeTo(19.2, 0.001));
    });

    testWidgets('uses a Hugeicons fallback for unmapped IconData',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NovynIcon(IconData(0xE001, fontFamily: 'TestIcons')),
          ),
        ),
      );

      expect(find.byType(HugeIcon), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
