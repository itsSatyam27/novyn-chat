import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/novyn_dock.dart';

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

  testWidgets('dock contains only Messages, Games and Calls',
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

    for (var index = 0; index < 3; index++) {
      expect(find.byKey(ValueKey('dock-tab-$index')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('dock-tab-4')), findsNothing);
    expect(find.text('Messages'), findsOneWidget);
    expect(find.text('Discover'), findsNothing);
    expect(find.text('Games'), findsOneWidget);
    expect(find.text('Calls'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dock remains valid with no selected item while Settings is open',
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
      expect(find.byKey(const ValueKey('novyn-dock-shell')), findsOneWidget);
      expect(find.byKey(const ValueKey('dock-tab-0')), findsOneWidget,
          reason: style);
      expect(find.text('Settings'), findsNothing, reason: style);
      expect(tester.takeException(), isNull, reason: style);
    }
  });


  testWidgets('no off-screen active indicator remains while Settings is open',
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
    expect(find.text('Settings'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('main dock shows a separate Settings avatar action', (tester) async {
    var settingsOpened = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        bottomNavigationBar: NovynDock(
          selectedIndex: 0,
          onSelected: _ignoreDockSelection,
          onSettings: () => settingsOpened = true,
          settingsName: 'Novyn User',
        ),
      ),
    ));

    expect(find.byKey(const ValueKey('dock-settings')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-tab-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-tab-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-tab-2')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dock-settings')));
    expect(settingsOpened, isTrue);
    expect(tester.takeException(), isNull);
  });
}

void _ignoreDockSelection(int _) {}
