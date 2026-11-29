import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/screens/games/raja_mantri/raja_mantri_player_grid.dart';

void main() {
  testWidgets('Raja Mantri player cards always render in two columns', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: RajaMantriPlayerGrid(
              children: List<Widget>.generate(
                4,
                (index) => Container(
                  key: ValueKey('player-card-$index'),
                  alignment: Alignment.center,
                  color: Colors.white,
                  child: Text('Player ${index + 1}'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final grid = tester.widget<GridView>(
      find.byKey(const ValueKey('raja-mantri-player-grid')),
    );
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2);

    final first = tester.getRect(find.byKey(const ValueKey('player-card-0')));
    final second = tester.getRect(find.byKey(const ValueKey('player-card-1')));
    final third = tester.getRect(find.byKey(const ValueKey('player-card-2')));
    final fourth = tester.getRect(find.byKey(const ValueKey('player-card-3')));

    expect(first.top, second.top);
    expect(first.left, lessThan(second.left));
    expect(third.top, greaterThan(first.top));
    expect(third.left, first.left);
    expect(fourth.top, third.top);
    expect(third.left, lessThan(fourth.left));
    expect(tester.takeException(), isNull);
  });
}
