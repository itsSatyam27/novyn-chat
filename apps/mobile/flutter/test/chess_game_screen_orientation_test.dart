import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:novyn/screens/games/chess/chess_game_screen.dart';
import 'package:novyn/services/chess_engine.dart';
import 'package:novyn/services/socket_service.dart';

Map<String, dynamic> _game({bool offlineBot = true}) {
  final fen = ChessEngine.startFen;
  return <String, dynamic>{
    'gameType': 'chess',
    'state': 'in_progress',
    'isOfflineBot': offlineBot,
    'botDifficulty': 'easy',
    'turn': 'tester',
    'data': <String, dynamic>{
      'white': 'tester',
      'black': offlineBot ? 'novyn_chess_bot' : 'opponent',
      'whiteName': 'zin',
      'blackName': offlineBot ? 'Chess Bot' : 'Miyouna',
      'fen': fen,
      'legalMoves': ChessEngine.legalMoves(fen),
      'moves': <String>[],
      'lastMove': '',
      'lastMoveAt': DateTime.now().millisecondsSinceEpoch,
      'whiteTimeMs': 300000,
      'blackTimeMs': 300000,
      'check': false,
      'canClaimDraw': false,
    },
  };
}

void _setPortraitTestSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('offline Chess practice matches the portrait reference layout', (tester) async {
    _setPortraitTestSize(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: ChessGameScreen(
          currentUsername: 'tester',
          initialGame: _game(),
          isOfflineBot: true,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('chess-practice-portrait-layout')), findsOneWidget);
    expect(find.text('Chess · 1v1 Online'), findsOneWidget);
    expect(find.text('Chess Bot'), findsOneWidget);
    expect(find.text('Rotate your phone to play Chess'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.text('Mic'), findsOneWidget);
    expect(find.text('Speaker'), findsOneWidget);
    expect(find.text('Offer draw'), findsOneWidget);
    expect(find.text('Resign'), findsOneWidget);

    final opponentY = tester.getTopLeft(find.text('Chess Bot')).dy;
    final boardY = tester.getTopLeft(find.byType(GridView)).dy;
    final playerY = tester.getTopLeft(find.text('zin')).dy;
    final statusY = tester.getTopLeft(find.text('White to move')).dy;
    expect(opponentY, lessThan(boardY));
    expect(boardY, lessThan(playerY));
    expect(playerY, lessThan(statusY));

    await tester.tap(find.byIcon(Icons.chat_bubble_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Quick chat'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);
    await tester.tap(find.text('Hello'));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsWidgets);
  });

  testWidgets('live multiplayer Chess also uses portrait layout', (tester) async {
    _setPortraitTestSize(tester);
    final socket = SocketService();
    addTearDown(socket.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<SocketService>.value(
        value: socket,
        child: MaterialApp(
          home: ChessGameScreen(
            currentUsername: 'tester',
            initialGame: _game(offlineBot: false),
            peerUsername: 'opponent',
            randomSessionId: 'portrait-test-session',
            opponentDisplayName: 'Miyouna',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('chess-practice-portrait-layout')), findsOneWidget);
    expect(find.text('Chess · 1v1 Online'), findsOneWidget);
    expect(find.text('Miyouna'), findsOneWidget);
    expect(find.text('Rotate your phone to play Chess'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.text('Mic'), findsOneWidget);
    expect(find.text('Speaker'), findsOneWidget);
    expect(find.text('Offer draw'), findsOneWidget);
    expect(find.text('Resign'), findsOneWidget);

    final opponentY = tester.getTopLeft(find.text('Miyouna')).dy;
    final boardY = tester.getTopLeft(find.byType(GridView)).dy;
    final playerY = tester.getTopLeft(find.text('zin')).dy;
    final statusY = tester.getTopLeft(find.text('White to move')).dy;
    expect(opponentY, lessThan(boardY));
    expect(boardY, lessThan(playerY));
    expect(playerY, lessThan(statusY));
  });
}
