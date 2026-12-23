import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/novyn_dock.dart';
import 'package:novyn/utils/main_tab_swipe.dart';

void main() {
  const styles = [
    'slide_pill',
    'expand_capsule',
    'edge_to_edge',
    'dot_minimal',
    'soft_glow_glass',
    'liquid_stretch',
    'flip_tiles',
    'draw_ring',
  ];

  group('main dock horizontal swipe navigation', () {
    test('left swipe from Calls opens Settings', () {
      expect(
        mainTabIndexAfterHorizontalSwipe(
          currentIndex: 2,
          horizontalDistance: -80,
        ),
        3,
      );
    });

    test('right swipe from Calls returns to Games', () {
      expect(
        mainTabIndexAfterHorizontalSwipe(
          currentIndex: 2,
          horizontalDistance: 80,
        ),
        1,
      );
    });

    test('Settings can swipe right back to Calls', () {
      expect(
        mainTabIndexAfterHorizontalSwipe(
          currentIndex: 3,
          horizontalDistance: 80,
        ),
        2,
      );
    });

    test('swipes stop at both dock edges', () {
      expect(
        mainTabIndexAfterHorizontalSwipe(
          currentIndex: 0,
          horizontalDistance: 80,
        ),
        0,
      );
      expect(
        mainTabIndexAfterHorizontalSwipe(
          currentIndex: 3,
          horizontalDistance: -80,
        ),
        3,
      );
    });

    test('short drags do not change the selected tab', () {
      expect(
        mainTabIndexAfterHorizontalSwipe(
          currentIndex: 2,
          horizontalDistance: -30,
        ),
        2,
      );
    });
  });

  testWidgets('dock keeps a stable footprint across all styles',
      (tester) async {
    var selectedStyle = styles.first;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: const SizedBox.expand(),
        bottomNavigationBar: StatefulBuilder(
          builder: (context, setState) => NovynDock(
            selectedIndex: 0,
            onSelected: (_) {},
            style: selectedStyle,
          ),
        ),
      ),
    ));

    final shell = find.byKey(const ValueKey('novyn-dock-shell'));
    expect(tester.getSize(shell).height, 96);

    for (final style in styles.skip(1)) {
      selectedStyle = style;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: const SizedBox.expand(),
          bottomNavigationBar: NovynDock(
            selectedIndex: 0,
            onSelected: (_) {},
            style: selectedStyle,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.getSize(shell).height, 96, reason: style);
      expect(tester.takeException(), isNull, reason: style);
    }
  });

  testWidgets('dock contains Messages, Games, Calls and Settings',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        bottomNavigationBar: NovynDock(
          selectedIndex: 0,
          onSelected: _ignoreDockSelection,
          style: 'slide_pill',
        ),
      ),
    ));

    for (var index = 0; index < 4; index++) {
      expect(find.byKey(ValueKey('dock-tab-$index')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('dock-tab-4')), findsNothing);
    expect(find.text('Messages'), findsOneWidget);
    expect(find.text('Discover'), findsNothing);
    expect(find.text('Games'), findsOneWidget);
    expect(find.text('Calls'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings dock tab shows the signed-in account avatar',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        bottomNavigationBar: NovynDock(
          selectedIndex: 0,
          onSelected: _ignoreDockSelection,
          settingsName: 'Novyn User',
          settingsPhotoUrl: '',
        ),
      ),
    ));

    expect(find.text('N'), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-tab-3')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dock keeps Settings selected across all appearance styles',
      (tester) async {
    for (final style in styles) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          bottomNavigationBar: NovynDock(
            selectedIndex: 3,
            onSelected: _ignoreDockSelection,
            style: style,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('novyn-dock-shell')), findsOneWidget);
      expect(find.byKey(const ValueKey('dock-tab-0')), findsOneWidget,
          reason: style);
      expect(tester.takeException(), isNull, reason: style);
    }
  });


  testWidgets('no off-screen active indicator remains when no tab is selected',
      (tester) async {
    for (final style in styles) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          bottomNavigationBar: NovynDock(
            selectedIndex: 4,
            onSelected: _ignoreDockSelection,
            style: style,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(AnimatedPositioned), findsNothing, reason: style);
      expect(tester.takeException(), isNull, reason: style);
    }
  });

  testWidgets('four dock tabs remain tappable and message badge stays visible',
      (tester) async {
    var selected = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        bottomNavigationBar: StatefulBuilder(
          builder: (context, setState) => NovynDock(
            selectedIndex: selected,
            unreadCount: 3,
            requestCount: 1,
            onSelected: (index) => setState(() => selected = index),
            style: 'slide_pill',
          ),
        ),
      ),
    ));

    expect(find.byKey(const ValueKey('dock-tab-1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dock-tab-1')));
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(find.text('Games'), findsOneWidget);

    final calls = find.byKey(const ValueKey('dock-tab-2'));
    expect(calls, findsOneWidget);
    await tester.tap(calls);
    await tester.pumpAndSettle();
    expect(selected, 2);
    expect(find.text('3'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('dock-tab-3')));
    await tester.pumpAndSettle();
    expect(selected, 3);
    expect(find.text('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

void _ignoreDockSelection(int _) {}
