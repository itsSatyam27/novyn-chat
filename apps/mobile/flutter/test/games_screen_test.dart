import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/screens/games/home/games_screen.dart';
import 'package:novyn/screens/games/invitations/game_invitations_screen.dart';
import 'package:novyn/screens/games/invitations/game_invitation_utils.dart';
import 'package:novyn/screens/games/shared/room/game_room_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('game invitation expiry guard rejects stale entries safely', () {
    const now = 1800000000000;
    expect(
      isGameInvitationExpired(
        <String, dynamic>{'expiresAt': now - 1},
        nowMilliseconds: now,
      ),
      isTrue,
    );
    expect(
      isGameInvitationExpired(
        <String, dynamic>{'expiresAt': now + 1},
        nowMilliseconds: now,
      ),
      isFalse,
    );
    expect(
      isGameInvitationExpired(
        <String, dynamic>{},
        nowMilliseconds: now,
      ),
      isFalse,
    );
    expect(
      gameInvitationExpiryTimestamp(
        <String, dynamic>{'expiresAt': '1800000000000'},
      ),
      now,
    );
  });

  test('invitation refresh keeps live arrivals and drops resolved/expired IDs', () {
    final merged = mergeGameInvitationLists(
      snapshot: [
        {'messageId': 'invite-old', 'expiresAt': 1200, 'displayName': 'Snapshot'},
        {'messageId': 'invite-expired', 'expiresAt': 999},
        {'messageId': 'invite-resolved', 'expiresAt': 1600},
      ],
      live: [
        {'messageId': 'invite-old', 'expiresAt': 1200, 'displayName': 'Live'},
        {'messageId': 'invite-new', 'expiresAt': 1500},
      ],
      resolvedIds: {'invite-resolved'},
      nowMillis: 1000,
    );

    expect(merged.map((invite) => invite['messageId']).toList(), [
      'invite-new',
      'invite-old',
    ]);
    expect(merged.last['displayName'], 'Live');
  });

  test('game room status reflects match and connection state', () {
    expect(
      resolveGameRoomStatusLabel(
        isFinished: true,
        isOfflineBot: true,
        isConnected: false,
      ),
      'Finished',
    );
    expect(
      resolveGameRoomStatusLabel(
        isFinished: false,
        isOfflineBot: true,
        isConnected: false,
      ),
      'Practice',
    );
    expect(
      resolveGameRoomStatusLabel(
        isFinished: false,
        isOfflineBot: false,
        isConnected: false,
      ),
      'Offline',
    );
    expect(
      resolveGameRoomStatusLabel(
        isFinished: false,
        isOfflineBot: false,
        isConnected: true,
      ),
      'Live',
    );
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Games hub lists each game as its own entry point', (tester) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: GamesScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Games'), findsOneWidget);
    expect(find.text('2 Player'), findsOneWidget);
    expect(find.text('3–4 Player'), findsOneWidget);
    expect(find.text('Tic-Tac-Toe'), findsOneWidget);
    expect(find.text('Rock Paper'), findsOneWidget);
    expect(find.text('Chess'), findsOneWidget);
    expect(find.text('Raja Mantri'), findsOneWidget);
    expect(find.text('Connect 4'), findsNothing);
    expect(find.text('Doodle Duel'), findsNothing);
    expect(find.text('Number Clash'), findsNothing);
    expect(find.text('Up or Down'), findsNothing);

    // The player summary stays fixed like the compact profile reference.
    // It has no expand/collapse control and shows only the three key stats.
    expect(find.text('PvP'), findsNothing);
    expect(find.text('Wins'), findsOneWidget);
    expect(find.text('Win rate'), findsOneWidget);
    expect(find.text('Best streak'), findsOneWidget);
    expect(find.text('Losses'), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
    // The account's cloud history has not been loaded in this isolated
    // widget test, so the Games screen must not present a fabricated Level 1
    // or zero-XP snapshot as if it were confirmed account progress.
    expect(find.text('Lv—'), findsOneWidget);
    expect(find.text('Game progress not loaded'), findsOneWidget);
    // Detailed per-game statistics are available in Profile → Games.
    expect(find.text('By game'), findsNothing);
    expect(find.byKey(const ValueKey('game-streak-tictactoe')), findsOneWidget);
    expect(find.byKey(const ValueKey('game-streak-rps')), findsOneWidget);
    expect(find.byKey(const ValueKey('game-streak-chess')), findsOneWidget);
    expect(find.byKey(const ValueKey('game-streak-rajamantri')), findsOneWidget);
    expect(find.byIcon(Icons.local_fire_department_rounded), findsNWidgets(4));
    // History, leaderboard and achievements now live under Profile → Games.
    expect(find.text('Game History'), findsNothing);
    expect(find.text('Leaderboard'), findsNothing);
    expect(find.text('Achievements'), findsNothing);

    // The Games overflow menu is reserved for game invitations.
    expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Game invitations'), findsOneWidget);
    expect(find.text('Match history'), findsNothing);
    expect(find.text('Achievements'), findsNothing);
    expect(find.text('Leaderboard'), findsNothing);
    expect(find.text('Play with Random'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a game card opens its info sheet', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: GamesScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Chess'));
    await tester.pumpAndSettle();

    expect(find.text('How to play'), findsOneWidget);
    expect(find.text('Your stats'), findsOneWidget);
    expect(find.text('Play Chess'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the filter control narrows the game list', (tester) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: GamesScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('3–4 Player'));
    await tester.pumpAndSettle();
    expect(find.text('Raja Mantri'), findsOneWidget);
    expect(find.text('Chess'), findsNothing);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('Chess'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('games hub highlights the last selected featured game', (tester) async {
    SharedPreferences.setMockInitialValues({'games_last_played_v1': 'rps'});
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: GamesScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Tic-Tac-Toe'), findsOneWidget);
    expect(find.text('Rock Paper'), findsOneWidget);
    expect(find.byKey(const ValueKey('last-played-rps')), findsOneWidget);
    expect(find.byKey(const ValueKey('last-played-tictactoe')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown last-played preference is ignored safely', (tester) async {
    SharedPreferences.setMockInitialValues({'games_last_played_v1': 'unknown-game'});
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: GamesScreen()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('last-played-unknown-game')), findsNothing);
    expect(find.text('Tic-Tac-Toe'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
