import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/screens/games/chess/chess_game_screen.dart';
import 'package:novyn/services/chess_engine.dart';

void main() {
  testWidgets('offline Chess practice renders in a portrait layout', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fen = ChessEngine.startFen;
    final game = <String, dynamic>{
      'gameType': 'chess',
      'state': 'in_progress',
      'isOfflineBot': true,
      'botDifficulty': 'easy',
      'turn': 'tester',
      'data': <String, dynamic>{
        'white': 'tester',
        'black': 'novyn_chess_bot',
        'whiteName': 'You',
        'blackName': 'Chess Bot',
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

    await tester.pumpWidget(
      MaterialApp(
        home: ChessGameScreen(
          currentUsername: 'tester',
          initialGame: game,
          isOfflineBot: true,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('chess-practice-portrait-layout')), findsOneWidget);
    expect(find.text('Chess Practice'), findsOneWidget);
    expect(find.text('Chess Bot'), findsOneWidget);
    expect(find.text('Rotate your phone to play Chess'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
  });
}
