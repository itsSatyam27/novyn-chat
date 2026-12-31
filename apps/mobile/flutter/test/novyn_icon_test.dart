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
