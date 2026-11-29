import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/services/game_achievement_rewards_service.dart';
import 'package:novyn/services/game_history_service.dart';
import 'package:novyn/screens/games/achievements/game_achievements_screen.dart';
import 'package:novyn/theme/novyn_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

GameHistoryEntry _match(String id, String game, int day, {String result = 'win'}) {
  return GameHistoryEntry(
    id: id,
    gameType: game,
    opponent: 'opponent',
    result: result,
    playedAt: DateTime(2026, 11, day, 12),
  );
}

Future<void> _dragVerticalUntilFound(
  WidgetTester tester,
  Finder target,
) async {
  final scrollView = find.byType(CustomScrollView);
  for (var attempt = 0; attempt < 10 && target.evaluate().isEmpty; attempt++) {
    await tester.drag(scrollView, const Offset(0, -360));
    await tester.pumpAndSettle();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GameAchievementRewardsService.resetTestHandlers();
  });

  testWidgets('achievements screen follows the active light theme', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: NovynTheme.lightTheme(),
        home: const GameAchievementsScreen(matches: []),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Achievements'), findsOneWidget);
    expect(find.text('Game milestones'), findsOneWidget);
    expect(find.text('0 / 8'), findsOneWidget);
    expect(find.text('Daily play streak'), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Unlocked'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);
    await _dragVerticalUntilFound(tester, find.text('???'));
    expect(find.text('???'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('achievements screen follows the active dark theme', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: NovynTheme.darkTheme(),
        home: const GameAchievementsScreen(matches: []),
      ),
    );
    await tester.pumpAndSettle();

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.backgroundColor, const Color(0xFF08090D));
    expect(find.text('Achievements'), findsOneWidget);
    expect(find.text('Game milestones'), findsOneWidget);
    expect(find.text('Daily play streak'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('game category filters show a game-specific next-goal nudge', (tester) async {
    final matches = List<GameHistoryEntry>.generate(
      4,
      (index) => _match('chess-$index', 'chess', 10 + index),
    );
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: NovynTheme.lightTheme(),
        home: GameAchievementsScreen(matches: matches),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Chess'),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Chess'));
    await tester.pumpAndSettle();

    expect(find.text('Unstoppable'), findsWidgets);
    expect(find.text('4 / 5'), findsOneWidget);
    expect(find.textContaining('1 more win in a row'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unlocked achievement can claim its server-verified XP reward', (tester) async {
    var claimCalls = 0;
    GameAchievementRewardsService.loadHandlerForTesting = () async => {
          'ok': true,
          'claimedIds': <String>[],
          'totalBonusXp': 0,
        };
    GameAchievementRewardsService.claimHandlerForTesting = (id) async {
      claimCalls++;
      return {
        'ok': true,
        'claimed': true,
        'rewardXp': GameAchievementRewardsService.rewardXp[id],
      };
    };
    final matches = List<GameHistoryEntry>.generate(
      5,
      (index) => _match('chess-$index', 'chess', 10 + index),
    );

    // Keep the full unlocked grid inside the test viewport so its lazy
    // sliver children are built before exercising the Claim buttons.
    tester.view.physicalSize = const Size(780, 4000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: NovynTheme.lightTheme(),
        home: GameAchievementsScreen(
          matches: matches,
          username: 'alice',
        ),
      ),
    );
    await tester.pumpAndSettle();

    final claimButton = find.text('Claim');
    expect(claimButton, findsWidgets);
    await tester.tap(claimButton.first);
    await tester.pumpAndSettle();

    expect(claimCalls, 1);
    expect(find.text('Claimed'), findsWidgets);
    expect(find.textContaining('XP added to your game level'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
