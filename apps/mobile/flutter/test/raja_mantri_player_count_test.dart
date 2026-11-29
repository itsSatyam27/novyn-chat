import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/screens/games/raja_mantri/raja_mantri_screen.dart';
import 'package:novyn/screens/games/raja_mantri/raja_mantri_lobby_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpMatch(
    WidgetTester tester, {
    required int playerCount,
    Size physicalSize = const Size(900, 1200),
    double devicePixelRatio = 1,
  }) async {
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: RajaMantriScreen(
          currentUsername: 'tester',
          customOpponents: List<String>.generate(
            playerCount - 1,
            (index) => 'Bot ${index + 1}',
          ),
          playerCount: playerCount,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('legacy three-player setting is normalized to four classic roles', (tester) async {
    await pumpMatch(tester, playerCount: 3);

    expect(find.text('Round 1/5'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Bot 1'), findsOneWidget);
    expect(find.text('Bot 2'), findsOneWidget);
    expect(find.text('Bot 3'), findsOneWidget);
    final grid = tester.widget<GridView>(
      find.byKey(const ValueKey('raja-mantri-player-grid')),
    );
    expect(
      (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount,
      2,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Raja Mantri practice board fits the phone viewport without scrolling', (tester) async {
    await pumpMatch(
      tester,
      playerCount: 4,
      physicalSize: const Size(690, 1536),
      devicePixelRatio: 1.75,
    );
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();

    expect(find.byType(SingleChildScrollView), findsNothing);
    expect(find.text('?'), findsNWidgets(4));

    final playerGrid = tester.widget<GridView>(
      find.byKey(const ValueKey('raja-mantri-player-grid')),
    );
    expect(
      (playerGrid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
          .mainAxisExtent!,
      lessThanOrEqualTo(94),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Raja Mantri chit picker renders four cards in a 2x2 grid', (tester) async {
    await pumpMatch(tester, playerCount: 4);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();

    final cards = find.text('?');
    expect(cards, findsNWidgets(4));

    final first = tester.getTopLeft(cards.at(0));
    final second = tester.getTopLeft(cards.at(1));
    final third = tester.getTopLeft(cards.at(2));
    final fourth = tester.getTopLeft(cards.at(3));

    expect(first.dy, closeTo(second.dy, 0.5));
    expect(third.dy, closeTo(fourth.dy, 0.5));
    expect(first.dx, closeTo(third.dx, 0.5));
    expect(second.dx, closeTo(fourth.dx, 0.5));
    expect(third.dy, greaterThan(first.dy));
    expect(tester.takeException(), isNull);
  });

  test('Raja Mantri only fills unoccupied slots after a human friend accepts', () {
    expect(
      computeRajaMantriBotFillSlotIndexes(
        acceptedHumanSlots: [false, false, false],
        occupiedSlots: [false, false, false],
      ),
      isEmpty,
    );

    expect(
      computeRajaMantriBotFillSlotIndexes(
        acceptedHumanSlots: [true, false, false],
        occupiedSlots: [true, false, false],
      ),
      [1, 2],
    );

    // The accepted friend and an already-added bot stay in their seats.
    expect(
      computeRajaMantriBotFillSlotIndexes(
        acceptedHumanSlots: [true, false, false],
        occupiedSlots: [true, false, true],
      ),
      [1],
    );

    expect(
      computeRajaMantriBotFillSlotIndexes(
        acceptedHumanSlots: [true, false, false],
        occupiedSlots: [true, true, true],
      ),
      isEmpty,
    );
  });

  testWidgets('Raja Mantri practice asks before leaving and can stay', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const RajaMantriScreen(
                        currentUsername: 'tester',
                        customOpponents: ['Bot 1', 'Bot 2', 'Bot 3'],
                        playerCount: 4,
                      ),
                    ),
                  );
                },
                child: const Text('Open Raja Mantri'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Raja Mantri'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Round 1/5'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump();
    expect(find.text('Leave Raja Mantri?'), findsOneWidget);
    expect(
      find.text('Your current practice game will be lost. Do you want to leave?'),
      findsOneWidget,
    );

    await tester.tap(find.text('Stay'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Round 1/5'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Leave Raja Mantri?'), findsOneWidget);
    await tester.tap(find.text('Leave game'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Open Raja Mantri'), findsOneWidget);
    expect(find.text('Round 1/5'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('four-player Raja Mantri mode keeps the classic four roles roster', (tester) async {
    await pumpMatch(tester, playerCount: 4);

    expect(find.text('Round 1/5'), findsOneWidget);
    expect(find.text('Bot 1'), findsOneWidget);
    expect(find.text('Bot 2'), findsOneWidget);
    expect(find.text('Bot 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
