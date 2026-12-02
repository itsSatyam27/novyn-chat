import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:novyn/screens/games/chess/chess_game_screen.dart';
import 'package:novyn/services/chess_engine.dart';
import 'package:novyn/services/socket_service.dart';

Map<String, dynamic> _game({
  bool offlineBot = true,
  bool userIsWhite = true,
}) {
  final fen = ChessEngine.startFen;
  return <String, dynamic>{
    'gameType': 'chess',
    'state': 'in_progress',
    'isOfflineBot': offlineBot,
    'botDifficulty': 'easy',
    'turn': 'tester',
    'data': <String, dynamic>{
      'white': userIsWhite ? 'tester' : 'opponent',
      'black': userIsWhite
          ? (offlineBot ? 'novyn_chess_bot' : 'opponent')
          : 'tester',
      'whiteName': userIsWhite ? 'zin' : 'Miyouna',
      'blackName': userIsWhite
          ? (offlineBot ? 'Chess Bot' : 'Miyouna')
          : 'zin',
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
  testWidgets('offline Chess bot hides chat and bottom controls', (tester) async {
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
    expect(find.text('You · White'), findsOneWidget);
    expect(find.text('Rotate your phone to play Chess'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);

    // White's rank-2 pawns must use the ivory vector painter while Black's
    // rank-7 pawns use the dark fill, independent of platform font fallback.
    final whitePawn = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('chess-piece-48')),
    );
    final blackPawn = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('chess-piece-8')),
    );
    expect((whitePawn.painter as ChessPawnPainter).isWhite, isTrue);
    expect((blackPawn.painter as ChessPawnPainter).isWhite, isFalse);

    expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsNothing);
    expect(find.text('Mic'), findsNothing);
    expect(find.text('Speaker'), findsNothing);
    expect(find.text('Offer draw'), findsNothing);
    expect(find.text('Resign'), findsNothing);

    final opponentY = tester.getTopLeft(find.text('Chess Bot')).dy;
    final boardY = tester.getTopLeft(find.byType(GridView)).dy;
    final playerY = tester.getTopLeft(find.text('zin')).dy;
    final statusY = tester.getTopLeft(find.text('White to move')).dy;
    expect(opponentY, lessThan(boardY));
    expect(boardY, lessThan(playerY));
    expect(playerY, lessThan(statusY));
  });

  testWidgets('friend Chess keeps portrait controls and renders solid white pieces', (tester) async {
    _setPortraitTestSize(tester);
    final socket = SocketService();
    addTearDown(socket.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<SocketService>.value(
        value: socket,
        child: MaterialApp(
          home: ChessGameScreen(
            currentUsername: 'tester',
            initialGame: _game(offlineBot: false, userIsWhite: false),
            peerUsername: 'opponent',
            messageId: 'friend-chess-test-message',
            opponentDisplayName: 'Miyouna',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('chess-practice-portrait-layout')), findsOneWidget);
    expect(find.text('Chess · 1v1 Online'), findsOneWidget);
    expect(find.text('Miyouna'), findsOneWidget);
    expect(find.text('You · Black'), findsOneWidget);
    expect(find.text('White'), findsWidgets);
    expect(find.text('Rotate your phone to play Chess'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);

    expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget);
    expect(find.text('Mic'), findsOneWidget);
    expect(find.text('Speaker'), findsOneWidget);
    expect(find.text('Offer draw'), findsOneWidget);
    expect(find.text('Resign'), findsOneWidget);

    // From Black's side the board reverses, but the piece glyphs stay
    // upright. White uses the same filled silhouette with an ivory fill.
    final whiteRook = tester.widget<Text>(
      find.byKey(const ValueKey('chess-piece-63')),
    );
    final blackRook = tester.widget<Text>(
      find.byKey(const ValueKey('chess-piece-0')),
    );
    expect(whiteRook.data, '♜');
    expect(blackRook.data, '♜');
    expect(whiteRook.style?.color, const Color(0xFFFFF8E8));
    expect(blackRook.style?.color, const Color(0xFF17231F));

    final opponentY = tester.getTopLeft(find.text('Miyouna')).dy;
    final boardY = tester.getTopLeft(find.byType(GridView)).dy;
    final playerY = tester.getTopLeft(find.text('zin')).dy;
    final statusY = tester.getTopLeft(find.text('White to move')).dy;
    expect(opponentY, lessThan(boardY));
    expect(boardY, lessThan(playerY));
    expect(playerY, lessThan(statusY));
  });

  testWidgets('public random Chess hides friend-only voice controls', (tester) async {
    _setPortraitTestSize(tester);
    final socket = SocketService();
    addTearDown(socket.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<SocketService>.value(
        value: socket,
        child: MaterialApp(
          home: ChessGameScreen(
            currentUsername: 'tester',
            initialGame: _game(offlineBot: false, userIsWhite: false),
            peerUsername: 'opponent',
            randomSessionId: 'public-random-session',
            opponentDisplayName: 'Miyouna',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('chess-practice-portrait-layout')), findsOneWidget);
    expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget);
    expect(find.text('Mic'), findsNothing);
    expect(find.text('Speaker'), findsNothing);
    expect(find.text('Offer draw'), findsOneWidget);
    expect(find.text('Resign'), findsOneWidget);
  });

  testWidgets('offline Chess briefly highlights both squares after a move', (tester) async {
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

    // White's e2 pawn moves to e4. Both the source and destination squares
    // must glow briefly, then return to their normal board colors.
    await tester.tap(find.byKey(const ValueKey('chess-square-52')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('chess-square-36')));
    await tester.pump();

    expect(find.byKey(const ValueKey('last-move-highlight-52')), findsOneWidget);
    expect(find.byKey(const ValueKey('last-move-highlight-36')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1501));
    expect(find.byKey(const ValueKey('last-move-highlight-52')), findsNothing);
    expect(find.byKey(const ValueKey('last-move-highlight-36')), findsNothing);

    // Let the bot finish its reply and the reply's own short highlight timer
    // expire before disposing the screen.
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pump(const Duration(milliseconds: 1501));
  });
}
