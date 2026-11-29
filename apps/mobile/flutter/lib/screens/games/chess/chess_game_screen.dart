import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../services/chess_engine.dart';
import '../../../../services/chess_voice_service.dart';
import '../../../../services/socket_service.dart';
import '../../../../theme/novyn_theme.dart';

class ChessGameScreen extends StatefulWidget {
  const ChessGameScreen({
    super.key,
    required this.currentUsername,
    required this.initialGame,
    this.messageId,
    this.peerUsername = '',
    this.randomSessionId,
    this.opponentDisplayName,
    this.isOfflineBot = false,
  });

  final String currentUsername;
  final Map<String, dynamic> initialGame;
  final String? messageId;
  final String peerUsername;
  final String? randomSessionId;
  final String? opponentDisplayName;
  final bool isOfflineBot;

  @override
  State<ChessGameScreen> createState() => _ChessGameScreenState();
}

class _ChessGameScreenState extends State<ChessGameScreen> {
  static const _lightSquare = Color(0xFFEBE3CF);
  static const _darkSquare = Color(0xFF4F8379);
  static const _whitePieces = 'KQRBNP';
  static const _blackPieces = 'kqrbnp';

  final TextEditingController _chatController = TextEditingController();
  SocketService? _socket;
  Map<String, dynamic> _game = <String, dynamic>{};
  Timer? _clockTimer;
  final ValueNotifier<int> _clockNow =
      ValueNotifier<int>(DateTime.now().millisecondsSinceEpoch);
  int get _now => _clockNow.value;
  StreamSubscription<Map<String, dynamic>>? _gameUpdateSubscription;
  bool _lastSocketConnected = false;
  int? _selected;
  bool _busy = false;
  bool _botThinking = false;
  bool _sendingChat = false;
  bool _timeoutClaimSent = false;
  bool _voiceJoining = false;
  bool _voiceMediaStarting = false;
  bool _voiceMediaReady = false;
  bool _voiceIncoming = false;
  bool _voiceSpeakerEnabled = true;
  String _voiceStatus = 'off';
  String _voicePeerUsername = '';
  String? _voiceRoomId;
  final List<Map<String, dynamic>> _pendingVoiceSignals = <Map<String, dynamic>>[];
  ChessVoiceService? _voice;
  String _message = '';
  String _practiceChatBubble = '';
  Timer? _practiceBubbleTimer;
  Timer? _practiceStatusTimer;
  bool _practiceMicOff = false;
  bool _practiceSpeakerOff = false;
  bool _resignArmed = false;
  Timer? _resignArmTimer;

  String get _user => widget.currentUsername.trim().toLowerCase();
  Map<String, dynamic> get _data {
    final raw = _game['data'];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }
  String get _fen => _data['fen']?.toString() ??
      'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
  List<String> get _moves => (_data['moves'] is List)
      ? (_data['moves'] as List).map((e) => e.toString()).toList()
      : <String>[];
  List<String> get _legal => (_data['legalMoves'] is List)
      ? (_data['legalMoves'] as List).map((e) => e.toString()).toList()
      : <String>[];
  bool get _finished => _game['state']?.toString() == 'finished';
  bool get _offlineBot => widget.isOfflineBot || _game['isOfflineBot'] == true;
  String get _botUser => 'novyn_chess_bot';
  int get _botDepth {
    switch (_game['botDifficulty']?.toString().toLowerCase()) {
      case 'easy': return 1;
      case 'hard': return 3;
      default: return 2;
    }
  }

  int get _botThinkDelayMs {
    switch (_game['botDifficulty']?.toString().toLowerCase()) {
      case 'easy':
        return 1900;
      case 'hard':
        return 700;
      default:
        return 1250;
    }
  }
  bool get _isWhite =>
      (_data['white'] ?? _data['player1'])?.toString().trim().toLowerCase() == _user;
  bool get _isBlack =>
      (_data['black'] ?? _data['player2'])?.toString().trim().toLowerCase() == _user;
  bool get _myTurn => !_finished && _game['turn']?.toString().toLowerCase() == _user;
  String get _drawOffer => _data['drawOfferBy']?.toString().toLowerCase() ?? '';
  bool get _voiceAllowed {
    final white = (_data['white'] ?? _data['player1'])
            ?.toString()
            .trim()
            .toLowerCase() ??
        '';
    final black = (_data['black'] ?? _data['player2'])
            ?.toString()
            .trim()
            .toLowerCase() ??
        '';
    final peer = widget.peerUsername.trim().toLowerCase();
    final isMatchPlayerPair =
        (white == _user && black == peer) ||
        (black == _user && white == peer);

    return !_offlineBot &&
        widget.randomSessionId == null &&
        !(_game['id']?.toString().startsWith('random_') ?? false) &&
        widget.messageId?.trim().isNotEmpty == true &&
        peer.isNotEmpty &&
        white != _botUser &&
        black != _botUser &&
        isMatchPlayerPair;
  }

  @override
  void initState() {
    super.initState();
    _game = Map<String, dynamic>.from(widget.initialGame);
    // Offline bot practice is designed for one-handed portrait play.
    // Live multiplayer keeps the wider landscape board and side panels.
    final preferredOrientations = _offlineBot
        ? const [DeviceOrientation.portraitUp]
        : const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ];
    unawaited(SystemChrome.setPreferredOrientations(preferredOrientations));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      _clockNow.value = DateTime.now().millisecondsSinceEpoch;
      final whiteTurn = _fen.split(' ').length > 1 && _fen.split(' ')[1] != 'b';
      if (!_finished && !_timeoutClaimSent && _time(whiteTurn) <= 0) {
        _timeoutClaimSent = true;
        unawaited(_sendAction('claim_timeout'));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_offlineBot) {
        if (_game['turn']?.toString().toLowerCase() == _botUser) {
          unawaited(_playOfflineBotMove());
        }
        return;
      }
      _socket = context.read<SocketService>();
      _lastSocketConnected = _socket!.isConnected;
      _socket!.addListener(_handleSocketConnectionState);
      _gameUpdateSubscription = _socket!.gameUpdateStream.listen(_handleGameUpdatePacket);
      if (_voiceAllowed) {
        _socket!.onChessVoiceInviteCallback = _handleChessVoiceInvite;
        _socket!.onChessVoicePeerJoinedCallback = _handleChessVoicePeerJoined;
        _socket!.onChessVoiceSignalCallback = _handleChessVoiceSignal;
        _socket!.onChessVoicePeerLeftCallback = _handleChessVoicePeerLeft;
      }
      _syncFromSocket();
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _practiceBubbleTimer?.cancel();
    _practiceStatusTimer?.cancel();
    _resignArmTimer?.cancel();
    _clockNow.dispose();
    _socket?.removeListener(_handleSocketConnectionState);
    unawaited(_gameUpdateSubscription?.cancel());
    _socket?.onChessVoiceInviteCallback = null;
    _socket?.onChessVoicePeerJoinedCallback = null;
    _socket?.onChessVoiceSignalCallback = null;
    _socket?.onChessVoicePeerLeftCallback = null;
    _stopChessVoice(updateUi: false);
    _chatController.dispose();
    unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _handleSocketConnectionState() {
    if (!mounted || _socket == null || _offlineBot) return;
    final connected = _socket!.isConnected;
    if (connected == _lastSocketConnected) return;
    final reconnected = connected && !_lastSocketConnected;
    _lastSocketConnected = connected;
    setState(() {});
    if (reconnected) _syncFromSocket();
  }

  void _handleGameUpdatePacket(Map<String, dynamic> packet) {
    if (!mounted || _offlineBot) return;
    final isRandom = widget.randomSessionId?.isNotEmpty == true;
    final expectedId = isRandom ? widget.randomSessionId : widget.messageId;
    final packetId = (isRandom ? packet['sessionId'] : packet['messageId'])
            ?.toString() ??
        '';
    if (expectedId == null || expectedId.isEmpty || packetId != expectedId) return;
    final rawGame = packet['game'];
    if (rawGame is Map) {
      _applyIncomingGame(Map<String, dynamic>.from(rawGame));
    }
  }

  void _applyIncomingGame(Map<String, dynamic> latest) {
    final incomingUpdatedAt = (latest['updatedAt'] as num?)?.toInt() ?? 0;
    final currentUpdatedAt = (_game['updatedAt'] as num?)?.toInt() ?? 0;
    if (incomingUpdatedAt > 0 &&
        currentUpdatedAt > 0 &&
        incomingUpdatedAt < currentUpdatedAt) {
      return;
    }
    final currentFen = _fen;
    final nextData = latest['data'];
    final nextFen = nextData is Map
        ? nextData['fen']?.toString() ?? currentFen
        : currentFen;
    final unchanged = latest['state'] == _game['state'] &&
        latest['turn'] == _game['turn'] &&
        nextFen == currentFen &&
        latest['updatedAt'] == _game['updatedAt'];
    if (unchanged) return;
    setState(() {
      _game = latest;
      if (nextFen != currentFen) {
        _selected = null;
        _message = '';
      }
      _timeoutClaimSent = false;
    });
    if (_finished && _voiceRoomId != null) _stopChessVoice();
  }

  void _syncFromSocket() {
    if (!mounted || _socket == null || _offlineBot) return;
    Map<String, dynamic>? latest;
    final session = widget.randomSessionId;
    if (session != null && session.isNotEmpty) {
      final value = _socket!.randomGameFor(session);
      if (value != null) latest = Map<String, dynamic>.from(value);
    } else {
      for (final message in _socket!.messages) {
        if (message.id == widget.messageId && message.game != null) {
          latest = Map<String, dynamic>.from(message.game!);
          break;
        }
      }
    }
    if (latest != null) _applyIncomingGame(latest);
  }

  List<String> _boardFromFen() {
    final output = <String>[];
    final placement = _fen.split(' ').first;
    for (final rank in placement.split('/')) {
      for (final token in rank.split('')) {
        final count = int.tryParse(token);
        if (count != null) {
          output.addAll(List<String>.filled(count, ''));
        } else {
          output.add(token);
        }
      }
    }
    return output.length == 64 ? output : List<String>.filled(64, '');
  }

  String _square(int index) =>
      'abcdefgh'[index % 8] + (8 - index ~/ 8).toString();

  int _squareIndex(String value) {
    if (value.length != 2) return -1;
    final file = value.codeUnitAt(0) - 97;
    final rank = int.tryParse(value[1]);
    if (file < 0 || file > 7 || rank == null || rank < 1 || rank > 8) return -1;
    return (8 - rank) * 8 + file;
  }

  Set<int> get _targets {
    if (_selected == null) return <int>{};
    final from = _square(_selected!);
    return _legal
        .where((move) => move.length >= 4 && move.substring(0, 2) == from)
        .map((move) => _squareIndex(move.substring(2, 4)))
        .where((square) => square >= 0)
        .toSet();
  }

  Future<void> _tapSquare(int index, List<String> board) async {
    if (!_myTurn || _busy || _finished) return;
    final piece = board[index];
    final whiteToMove = (_fen.split(' ').length > 1 && _fen.split(' ')[1] != 'b');
    final owned = piece.isNotEmpty &&
        (whiteToMove ? _whitePieces.contains(piece) : _blackPieces.contains(piece));
    if (_selected == null) {
      if (owned) setState(() { _selected = index; _message = ''; });
      return;
    }
    if (owned) {
      setState(() => _selected = index == _selected ? null : index);
      return;
    }
    final from = _square(_selected!);
    final to = _square(index);
    final candidates = _legal.where((move) =>
        move.length >= 4 && move.substring(0, 2) == from && move.substring(2, 4) == to).toList();
    if (candidates.isEmpty) {
      setState(() {
        _selected = null;
        _message = 'That move is not legal.';
      });
      return;
    }
    var move = candidates.first;
    if (candidates.length > 1) {
      final promotion = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Promote pawn'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'q'), child: const Text('Queen')),
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'r'), child: const Text('Rook')),
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'b'), child: const Text('Bishop')),
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'n'), child: const Text('Knight')),
          ],
        ),
      );
      if (promotion == null || !mounted) return;
      move = candidates.firstWhere((candidate) => candidate.endsWith(promotion));
    }
    await _sendMove(move);
  }

  Future<void> _sendMove(String move) async {
    if (_offlineBot) {
      await _applyOfflineMove(move);
      return;
    }
    await _sendActionData({'move': move});
  }

  Future<void> _sendAction(String action) => _sendActionData({'action': action});

  Future<void> _applyOfflineMove(String uci, {bool byBot = false}) async {
    if (!_offlineBot || _busy || _finished) return;
    final fields = _fen.split(' ');
    if (fields.length < 2) return;
    final movingWhite = fields[1] != 'b';
    final actor = (movingWhite ? _data['white'] : _data['black'])
        ?.toString().toLowerCase() ?? '';
    if (byBot != (actor == _botUser)) return;
    if (!byBot && actor != _user) return;

    setState(() {
      _busy = true;
      _message = '';
      _selected = null;
    });
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final startedAt = (_data['lastMoveAt'] as num?)?.toInt() ?? 0;
      final elapsed = startedAt > 0 ? math.max(0, now - startedAt) : 0;
      var whiteTime = (_data['whiteTimeMs'] as num?)?.toInt() ?? 300000;
      var blackTime = (_data['blackTimeMs'] as num?)?.toInt() ?? 300000;
      if (movingWhite) {
        whiteTime = math.max(0, whiteTime - elapsed).toInt();
      } else {
        blackTime = math.max(0, blackTime - elapsed).toInt();
      }
      if ((movingWhite ? whiteTime : blackTime) <= 0) {
        _finishOfflineBotGame(
          winner: movingWhite ? 'black' : 'white',
          reason: 'timeout',
          whiteTime: whiteTime,
          blackTime: blackTime,
        );
        return;
      }

      final nextFen = ChessEngine.applyMove(_fen, uci);
      if (nextFen == null) {
        setState(() => _message = 'That move is not legal.');
        return;
      }
      final evaluation = ChessEngine.evaluate(nextFen);
      final nextMoves = List<String>.from(_moves)..add(uci);
      final nextTurnWhite = nextFen.split(' ')[1] != 'b';
      final nextTurn = nextTurnWhite
          ? _data['white']?.toString() ?? _user
          : _data['black']?.toString() ?? _botUser;
      final nextData = Map<String, dynamic>.from(_data)
        ..['fen'] = nextFen
        ..['legalMoves'] = evaluation.finished ? <String>[] : ChessEngine.legalMoves(nextFen)
        ..['moves'] = nextMoves
        ..['lastMove'] = uci
        ..['lastMoveAt'] = evaluation.finished ? 0 : now
        ..['whiteTimeMs'] = whiteTime
        ..['blackTimeMs'] = blackTime
        ..['check'] = evaluation.inCheck
        ..['endReason'] = evaluation.reason;
      final winner = evaluation.winner == 'white'
          ? nextData['white']?.toString()
          : evaluation.winner == 'black'
              ? nextData['black']?.toString()
              : evaluation.winner;
      setState(() {
        _game = <String, dynamic>{
          ..._game,
          'state': evaluation.finished ? 'finished' : 'in_progress',
          'winner': winner,
          'turn': evaluation.finished ? '' : nextTurn,
          'data': nextData,
        };
        _timeoutClaimSent = false;
        _message = evaluation.finished
            ? (evaluation.winner == 'draw'
                ? 'Draw · ' + evaluation.reason.replaceAll('_', ' ')
                : (winner == _user ? 'You won' : 'Chess Bot won'))
            : (evaluation.inCheck ? 'Check!' : '');
      });
      if (!evaluation.finished && nextTurn.toLowerCase() == _botUser) {
        if (mounted) setState(() => _busy = false);
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (mounted && !_finished) await _playOfflineBotMove();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _message = 'Chess practice could not continue. Start a new match.');
        debugPrint('[NovynChessBot] Move failed: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playOfflineBotMove() async {
    if (!_offlineBot || !mounted || _finished || _busy || _botThinking) return;
    _botThinking = true;
    try {
      // A short, difficulty-aware pause makes the bot feel less instant while
      // keeping Easy deliberately relaxed and Hard more responsive.
      final jitterMs = math.Random.secure().nextInt(350);
      await Future<void>.delayed(
        Duration(milliseconds: _botThinkDelayMs + jitterMs),
      );
      if (!mounted || _finished || !_offlineBot) return;

      final fields = _fen.split(' ');
      if (fields.length < 2) return;
      final movingWhite = fields[1] != 'b';
      final actor = (movingWhite ? _data['white'] : _data['black'])
          ?.toString()
          .toLowerCase() ?? '';
      if (actor != _botUser) return;

      final best = ChessEngine.bestMove(_fen, depth: _botDepth);
      if (best == null) {
        final evaluation = ChessEngine.evaluate(_fen);
        _finishOfflineBotGame(
          winner: evaluation.winner ?? 'draw',
          reason: evaluation.reason,
        );
        return;
      }
      await _applyOfflineMove(best, byBot: true);
    } finally {
      _botThinking = false;
    }
  }

  Future<void> _handleOfflineBotAction(Map<String, dynamic> payload) async {
    if (_busy || _finished) return;
    final action = payload['action']?.toString();
    if (action == 'resign' || action == 'claim_timeout') {
      final fields = _fen.split(' ');
      final whiteTurn = fields.length > 1 && fields[1] != 'b';
      final winner = action == 'resign'
          ? (_isWhite ? 'black' : 'white')
          : (whiteTurn ? 'black' : 'white');
      _finishOfflineBotGame(
        winner: winner,
        reason: action == 'resign' ? 'resignation' : 'timeout',
      );
      return;
    }
    if (action == 'draw_offer' || action == 'claim_draw' ||
        action == 'draw_accept' || action == 'draw_decline') {
      setState(() => _message = 'Draw offers are available in player matches.');
      return;
    }
    setState(() => _message = 'This action is not available in offline practice.');
  }

  void _resetOfflineBotMatch() {
    if (!_offlineBot) return;
    final userIsWhite = math.Random.secure().nextBool();
    final white = userIsWhite ? _user : _botUser;
    final black = userIsWhite ? _botUser : _user;
    final nextData = Map<String, dynamic>.from(_data)
      ..['white'] = white
      ..['black'] = black
      ..['whiteName'] = userIsWhite ? _playerNameFromUser() : 'Chess Bot'
      ..['blackName'] = userIsWhite ? 'Chess Bot' : _playerNameFromUser()
      ..['player1'] = white
      ..['player2'] = black
      ..['fen'] = ChessEngine.startFen
      ..['legalMoves'] = ChessEngine.legalMoves(ChessEngine.startFen)
      ..['moves'] = <String>[]
      ..['lastMove'] = ''
      ..['lastMoveAt'] = 0
      ..['whiteTimeMs'] = 300000
      ..['blackTimeMs'] = 300000
      ..['check'] = false
      ..['endReason'] = '';
    setState(() {
      _game = <String, dynamic>{
        ..._game,
        'state': 'in_progress',
        'winner': null,
        'turn': white,
        'data': nextData,
      };
      _selected = null;
      _busy = false;
      _timeoutClaimSent = false;
      _message = '';
    });
    if (white == _botUser) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_playOfflineBotMove());
      });
    }
  }

  String _playerNameFromUser() {
    final value = widget.currentUsername.trim();
    return value.isEmpty ? 'You' : value;
  }

  void _finishOfflineBotGame({
    required String winner,
    required String reason,
    int? whiteTime,
    int? blackTime,
  }) {
    final resolvedWinner = winner == 'white'
        ? _data['white']?.toString()
        : winner == 'black'
            ? _data['black']?.toString()
            : winner;
    final nextData = Map<String, dynamic>.from(_data)
      ..['lastMoveAt'] = 0
      ..['legalMoves'] = <String>[]
      ..['endReason'] = reason
      ..['whiteTimeMs'] = whiteTime ?? (_data['whiteTimeMs'] as num?)?.toInt() ?? 300000
      ..['blackTimeMs'] = blackTime ?? (_data['blackTimeMs'] as num?)?.toInt() ?? 300000;
    setState(() {
      _game = <String, dynamic>{
        ..._game,
        'state': 'finished',
        'winner': resolvedWinner,
        'turn': '',
        'data': nextData,
      };
      _selected = null;
      _timeoutClaimSent = true;
      _message = resolvedWinner == 'draw'
          ? 'Draw · ' + reason.replaceAll('_', ' ')
          : (resolvedWinner == _user ? 'You won' : 'Chess Bot won');
    });
  }

  Map<String, dynamic>? _optimisticMove(String move) {
    final nextFen = ChessEngine.applyMove(_fen, move);
    if (nextFen == null) return null;
    final fields = _fen.split(' ');
    if (fields.length < 2) return null;

    final movingWhite = fields[1] != 'b';
    final now = DateTime.now().millisecondsSinceEpoch;
    final lastMoveAt = (_data['lastMoveAt'] as num?)?.toInt() ?? 0;
    final elapsed = lastMoveAt > 0 ? math.max(0, now - lastMoveAt) : 0;
    var whiteTime = (_data['whiteTimeMs'] as num?)?.toInt() ?? 300000;
    var blackTime = (_data['blackTimeMs'] as num?)?.toInt() ?? 300000;
    if (movingWhite) {
      whiteTime = math.max(0, whiteTime - elapsed).toInt();
    } else {
      blackTime = math.max(0, blackTime - elapsed).toInt();
    }

    final evaluation = ChessEngine.evaluate(nextFen);
    final nextData = Map<String, dynamic>.from(_data)
      ..['fen'] = nextFen
      ..['moves'] = <String>[..._moves, move]
      ..['legalMoves'] = evaluation.finished
          ? <String>[]
          : ChessEngine.legalMoves(nextFen)
      ..['lastMove'] = move
      ..['lastMoveAt'] = evaluation.finished ? 0 : now
      ..['whiteTimeMs'] = whiteTime
      ..['blackTimeMs'] = blackTime
      ..['check'] = evaluation.inCheck
      ..['drawOfferBy'] = null
      ..['canClaimDraw'] = false
      ..['endReason'] = evaluation.finished ? evaluation.reason : null;

    final white = (_data['white'] ?? _data['player1'])?.toString() ?? '';
    final black = (_data['black'] ?? _data['player2'])?.toString() ?? '';
    final nextTurnWhite = nextFen.split(' ')[1] != 'b';
    final winner = evaluation.winner == 'white'
        ? white
        : evaluation.winner == 'black'
            ? black
            : evaluation.winner;
    return <String, dynamic>{
      ..._game,
      'state': evaluation.finished ? 'finished' : 'in_progress',
      'winner': winner,
      'turn': evaluation.finished ? '' : nextTurnWhite ? white : black,
      'data': nextData,
    };
  }

  Future<void> _sendActionData(Map<String, dynamic> payload) async {
    if (_offlineBot) {
      await _handleOfflineBotAction(payload);
      return;
    }
    if (_busy) return;
    final previousGame = _game;
    final move = payload['move']?.toString();
    final optimisticGame = move == null ? null : _optimisticMove(move);
    setState(() {
      _busy = true;
      _message = '';
      if (optimisticGame != null) {
        _game = optimisticGame;
        _selected = null;
      }
    });
    try {
      final socket = _socket ?? context.read<SocketService>();
      final result = widget.randomSessionId != null
          ? await socket.moveRandomGame(widget.randomSessionId!, payload)
          : await socket.makeGameMove(widget.messageId ?? '', widget.peerUsername, payload);
      if (result['game'] is Map && mounted) {
        _applyIncomingGame(Map<String, dynamic>.from(result['game'] as Map));
      }
    } catch (error) {
      if (mounted) setState(() {
        if (optimisticGame != null && identical(_game, optimisticGame)) {
          _game = previousGame;
        }
        _selected = null;
        if (payload['action'] == 'claim_timeout') _timeoutClaimSent = false;
        _message = error is StateError ? error.message.toString() : 'Could not sync this move. Reconnect and retry.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Leave Chess match?'),
        content: Text(_finished
            ? 'Return to Games?'
            : 'Leaving now will forfeit this match.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Stay')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Leave match')),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
  }

  Future<void> _sendChat() async {
    final text = _chatController.text.trim();
    if (text.isEmpty || _sendingChat) return;
    setState(() => _sendingChat = true);
    try {
      final socket = _socket ?? context.read<SocketService>();
      final sessionId = widget.randomSessionId;
      if (sessionId != null && sessionId.isNotEmpty) {
        await socket.sendRandomGameChat(sessionId, text);
      } else if (widget.peerUsername.trim().isNotEmpty) {
        await socket.sendMessage(text, widget.peerUsername);
      } else {
        return;
      }
      _chatController.clear();
    } catch (error) {
      if (mounted) setState(() => _message =
          error is StateError ? error.message.toString() : 'Message could not be sent.');
    } finally {
      if (mounted) setState(() => _sendingChat = false);
    }
  }

  bool _matchesChessVoiceMatch(Map<String, dynamic> packet) {
    return _voiceAllowed &&
        packet['scope'] == 'friend' &&
        packet['messageId']?.toString() == widget.messageId;
  }

  void _handleChessVoiceInvite(Map<String, dynamic> packet) {
    if (!mounted || !_matchesChessVoiceMatch(packet) || _voiceRoomId != null ||
        _voice != null || _finished) return;
    setState(() {
      _voiceIncoming = true;
      _voiceRoomId = packet['roomId']?.toString();
      _voicePeerUsername = packet['peerUsername']?.toString() ?? widget.peerUsername;
      _voiceStatus = 'incoming';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Your opponent invited you to Chess voice. Tap Join voice to connect.')),
    );
  }

  void _handleChessVoicePeerJoined(Map<String, dynamic> packet) {
    if (!mounted || packet['roomId']?.toString() != _voiceRoomId) return;
    _voicePeerUsername = packet['peerUsername']?.toString() ?? _voicePeerUsername;
    unawaited(_startChessVoiceMedia(
      _voicePeerUsername,
      packet['initiator'] == true,
    ));
  }

  Future<void> _handleChessVoiceSignal(Map<String, dynamic> packet) async {
    if (!mounted || packet['roomId']?.toString() != _voiceRoomId) return;
    final signal = packet['signal'];
    if (signal is! Map) return;
    final normalized = Map<String, dynamic>.from(signal);
    if (_voice == null || !_voiceMediaReady) {
      if (_pendingVoiceSignals.length < 32) _pendingVoiceSignals.add(normalized);
      return;
    }
    try {
      await _voice!.handleSignal(normalized);
    } catch (error) {
      debugPrint('[NovynChessVoice] Signal handling failed: $error');
    }
  }

  void _handleChessVoicePeerLeft(Map<String, dynamic> packet) {
    if (!mounted || packet['roomId']?.toString() != _voiceRoomId) return;
    _stopChessVoice(notifyServer: false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Your opponent left Chess voice. The match is still active.')),
    );
  }

  Future<void> _toggleChessVoice() async {
    if (!_voiceAllowed || _voiceJoining || _voiceMediaStarting || _finished) return;
    final activeVoice = _voice;
    if (activeVoice != null) {
      activeVoice.setMuted(!activeVoice.isMuted);
      return;
    }
    if (_voiceRoomId != null && _voiceStatus == 'waiting') {
      _stopChessVoice();
      return;
    }

    final socket = _socket ?? context.read<SocketService>();
    setState(() {
      _voiceJoining = true;
      _voiceIncoming = false;
      _voiceStatus = 'connecting';
    });
    try {
      final result = await socket.joinChessVoice(
        scope: 'friend',
        messageId: widget.messageId,
        peerUsername: widget.peerUsername,
      );
      if (!mounted) {
        socket.leaveChessVoice(result['roomId']?.toString() ?? '');
        return;
      }
      _voiceRoomId = result['roomId']?.toString();
      _voicePeerUsername = result['peerUsername']?.toString() ?? widget.peerUsername;
      if (result['peerReady'] == true) {
        await _startChessVoiceMedia(
          _voicePeerUsername,
          result['initiator'] == true,
        );
      } else {
        setState(() => _voiceStatus = 'waiting');
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _voiceStatus = 'off';
          _voiceIncoming = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error is StateError
              ? error.message.toString()
              : 'Could not join Chess voice. Please retry.')),
        );
      }
    } finally {
      if (mounted) setState(() => _voiceJoining = false);
    }
  }

  Future<void> _startChessVoiceMedia(String peerUsername, bool isOfferer) async {
    final roomId = _voiceRoomId;
    if (roomId == null || roomId.isEmpty || _voice != null ||
        _voiceMediaStarting || _finished) return;
    _voiceMediaStarting = true;
    final service = ChessVoiceService();
    _voice = service;
    service.addListener(_onChessVoiceChanged);
    if (mounted) setState(() => _voiceStatus = 'connecting');
    try {
      await service.start(
        socket: _socket ?? context.read<SocketService>(),
        roomId: roomId,
        isOfferer: isOfferer,
      );
      await service.setSpeakerEnabled(_voiceSpeakerEnabled);
      _voicePeerUsername = peerUsername;
      _voiceMediaReady = true;
      final pending = List<Map<String, dynamic>>.from(_pendingVoiceSignals);
      _pendingVoiceSignals.clear();
      for (final signal in pending) {
        await service.handleSignal(signal);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error is StateError
              ? error.message.toString()
              : 'Could not start the microphone. Check your connection and permission.')),
        );
      }
      _stopChessVoice();
    } finally {
      _voiceMediaStarting = false;
    }
  }

  void _onChessVoiceChanged() {
    if (!mounted || _voice == null) return;
    setState(() => _voiceStatus = _voice!.status);
  }

  Future<void> _toggleChessVoiceSpeaker() async {
    final next = !_voiceSpeakerEnabled;
    setState(() => _voiceSpeakerEnabled = next);
    try {
      if (_voice != null) {
        await _voice!.setSpeakerEnabled(next);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _voiceSpeakerEnabled = !next);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not change the audio output.')),
        );
      }
    }
  }

  void _stopChessVoice({bool notifyServer = true, bool updateUi = true}) {
    final roomId = _voiceRoomId;
    _voiceRoomId = null;
    if (notifyServer && roomId != null) {
      _socket?.leaveChessVoice(roomId);
    }
    final service = _voice;
    _voice = null;
    _voiceMediaReady = false;
    _pendingVoiceSignals.clear();
    service?.removeListener(_onChessVoiceChanged);
    service?.dispose();
    _voiceIncoming = false;
    _voiceMediaStarting = false;
    if (updateUi && mounted) {
      setState(() => _voiceStatus = 'off');
    } else {
      _voiceStatus = 'off';
    }
  }

  String get _voiceMicLabel {
    if (_voiceJoining || _voiceMediaStarting || _voiceStatus == 'connecting') return 'Connecting';
    if (_voiceStatus == 'incoming') return 'Join voice';
    if (_voiceStatus == 'waiting') return 'Waiting';
    if (_voice?.isMuted == true) return 'Unmute';
    if (_voice?.isConnected == true) return 'Mute';
    return 'Mic';
  }

  String get _voiceMicHint {
    if (_voiceStatus == 'incoming') return 'Opponent invite';
    if (_voiceStatus == 'waiting') return 'Tap to cancel';
    if (_voiceStatus == 'connecting') return 'Connecting audio';
    if (_voiceStatus == 'reconnecting') return 'Reconnecting';
    if (_voice?.isConnected == true) return _voice!.isMuted ? 'Mic muted' : 'Voice live';
    return 'In-game voice';
  }

  int _time(bool white) {
    final base = ((white ? _data['whiteTimeMs'] : _data['blackTimeMs']) as num?)?.toInt() ?? 300000;
    final whiteTurn = (_fen.split(' ').length > 1 && _fen.split(' ')[1] != 'b');
    if (white != whiteTurn || _finished) return math.max(0, base).toInt();
    final started = (_data['lastMoveAt'] as num?)?.toInt() ?? 0;
    if (started <= 0) return base;
    return math.max(0, base - math.max(0, _now - started)).toInt();
  }

  String _formatClock(bool white) {
    final seconds = (_time(white) / 1000).floor();
    return (seconds ~/ 60).toString().padLeft(2, '0') + ':' +
        (seconds % 60).toString().padLeft(2, '0');
  }

  String _playerName(bool white) {
    final isMe = white ? _isWhite : _isBlack;
    final opponentName = widget.opponentDisplayName?.trim() ?? '';
    if (!isMe && opponentName.isNotEmpty) return opponentName;
    final value = (white ? _data['whiteName'] : _data['blackName'])?.toString().trim() ?? '';
    if (value.isNotEmpty) return value;
    return (white ? _data['white'] : _data['black'])?.toString() ?? (white ? 'White' : 'Black');
  }

  String _status() {
    if (_finished) {
      final winner = _game['winner']?.toString() ?? '';
      if (winner == 'draw') return 'Draw · ' + (_data['endReason']?.toString() ?? '').replaceAll('_', ' ');
      return winner == _user ? 'You won' : (winner.isEmpty ? 'Match finished' : winner + ' won');
    }
    final whiteTurn = (_fen.split(' ').length > 1 && _fen.split(' ')[1] != 'b');
    return (whiteTurn ? 'White' : 'Black') + ' to move' + (_data['check'] == true ? ' · Check' : '');
  }

  Widget _playerCard(bool white) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final whiteToMove = _fen.split(' ').length > 1 && _fen.split(' ')[1] != 'b';
    final active = !_finished && whiteToMove == white;
    final mine = (white ? _data['white'] : _data['black'])
            ?.toString()
            .trim()
            .toLowerCase() ==
        _user;
    final name = _playerName(white);
    final cardBackground = white
        ? (dark ? colors.surfaceContainerHighest : Colors.white)
        : const Color(0xFF17191F);
    final cardForeground = white ? colors.onSurface : Colors.white;
    final cardMuted = white
        ? colors.onSurfaceVariant
        : Colors.white.withValues(alpha: .70);
    final accent = colors.primary;
    final timerBackground = active
        ? accent
        : white
            ? colors.surfaceContainerHighest
            : const Color(0xFF292D36);
    final timerForeground = active || !white ? Colors.white : colors.onSurface;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 7),
      decoration: BoxDecoration(
        color: cardBackground,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: active ? accent.withValues(alpha: .9) : colors.outlineVariant.withValues(alpha: .45),
          width: active ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .12 : .07),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: white
                ? (dark ? colors.surface : const Color(0xFFF0EEFB))
                : const Color(0xFF30343E),
            child: Text(
              name.isEmpty ? '?' : name[0].toUpperCase(),
              style: TextStyle(
                color: white ? accent : Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cardForeground,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  active
                      ? 'YOUR TURN'
                      : mine
                          ? 'You · ' + (white ? 'White' : 'Black')
                          : (white ? 'White' : 'Black'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? accent : cardMuted,
                    fontSize: 9,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    letterSpacing: active ? .2 : 0,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          Container(
            width: 54,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: timerBackground,
              borderRadius: BorderRadius.circular(11),
            ),
            child: ValueListenableBuilder<int>(
              valueListenable: _clockNow,
              builder: (context, _, __) => Text(
                _formatClock(white),
                style: TextStyle(
                  color: timerForeground,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
  Widget _board(Color accent) {
    final pieces = _boardFromFen();
    final targets = _targets;
    final last = _data['lastMove']?.toString() ?? '';
    final lastFrom = last.length >= 4 ? _squareIndex(last.substring(0, 2)) : -1;
    final lastTo = last.length >= 4 ? _squareIndex(last.substring(2, 4)) : -1;
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 64,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 8),
          itemBuilder: (context, index) {
            final row = index ~/ 8;
            final col = index % 8;
            final light = (row + col).isEven;
            final isLast = index == lastFrom || index == lastTo;
            final selected = index == _selected;
            final piece = pieces[index];
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _tapSquare(index, pieces),
              child: ColoredBox(
                color: light ? _lightSquare : _darkSquare,
                child: Stack(fit: StackFit.expand, children: [
                  if (isLast)
                    ColoredBox(color: const Color(0xFFFFD65A).withValues(alpha: .18)),
                  if (selected)
                    ColoredBox(color: accent.withValues(alpha: .24)),
                  if (piece.isNotEmpty)
                    Center(
                      child: FittedBox(
                        child: Text(
                          _glyph(piece),
                          style: TextStyle(
                            fontSize: 48,
                            color: _whitePieces.contains(piece)
                                ? const Color(0xFFFFFEF7)
                                : const Color(0xFF171717),
                            shadows: const [
                              Shadow(color: Colors.black54, blurRadius: 2, offset: Offset(1, 2)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (targets.contains(index))
                    Center(
                      child: Container(
                        width: piece.isNotEmpty ? 30 : 11,
                        height: piece.isNotEmpty ? 30 : 11,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: piece.isNotEmpty
                              ? Colors.transparent
                              : const Color(0x66336B3A),
                          border: piece.isNotEmpty
                              ? Border.all(color: const Color(0x88336B3A), width: 3)
                              : null,
                        ),
                      ),
                    ),
                  if (col == 0)
                    Positioned(
                      left: 3,
                      top: 1,
                      child: Text(
                        (8 - row).toString(),
                        style: TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                          color: light ? _darkSquare : _lightSquare,
                        ),
                      ),
                    ),
                  if (row == 7)
                    Positioned(
                      right: 3,
                      bottom: 0,
                      child: Text(
                        'abcdefgh'[col],
                        style: TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                          color: light ? _darkSquare : _lightSquare,
                        ),
                      ),
                    ),
                ]),
              ),
            );
          },
        ),
      ),
    );
  }
  String _glyph(String piece) {
    const glyphs = {
      'K': '♔', 'Q': '♕', 'R': '♖', 'B': '♗', 'N': '♘', 'P': '♙',
      'k': '♚', 'q': '♛', 'r': '♜', 'b': '♝', 'n': '♞', 'p': '♟︎',
    };
    return glyphs[piece] ?? '';
  }

  Future<void> _openMatchPanel() async {
    final screenSize = MediaQuery.sizeOf(context);
    final dialogWidth = math.min(screenSize.width * .76, 820.0).toDouble();
    final dialogHeight = math.min(screenSize.height * .84, 620.0).toDouble();
    var showMoves = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: .36),
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final theme = Theme.of(dialogContext);
          final foreground = theme.colorScheme.onSurface;
          final muted = theme.colorScheme.onSurfaceVariant;
          final accent = theme.colorScheme.primary;
          final dark = theme.brightness == Brightness.dark;
          final panelColor = theme.colorScheme.surfaceContainerHighest
              .withValues(alpha: dark ? .98 : 1);
          Widget content = _rightPanel(
            foreground,
            muted,
            panelColor,
            accent,
            showMoves,
            (value) => setDialogState(() => showMoves = value),
            () => Navigator.of(dialogContext).pop(),
          );
          final socket = _socket;
          if (socket != null) {
            content = AnimatedBuilder(
              animation: socket,
              builder: (context, _) => _rightPanel(
                foreground,
                muted,
                panelColor,
                accent,
                showMoves,
                (value) => setDialogState(() => showMoves = value),
                () => Navigator.of(dialogContext).pop(),
              ),
            );
          }
          return Dialog(
            backgroundColor: panelColor,
            surfaceTintColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
            constraints: BoxConstraints(
              maxWidth: dialogWidth,
              maxHeight: dialogHeight,
            ),
            child: SizedBox(
              width: dialogWidth,
              height: dialogHeight,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: content,
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _sendQuickChat(String text) async {
    if (_sendingChat || text.trim().isEmpty) return;
    _chatController.text = text;
    await _sendChat();
  }

  Widget _rightPanel(
    Color foreground,
    Color muted,
    Color panel,
    Color accent,
    bool showMoves,
    ValueChanged<bool> onTabChanged,
    VoidCallback onClose,
  ) {
    const quickMessages = <String>[
      'Good move! 👏', 'Well played!', 'Good luck! 🍀', 'GG! 🤝',
      'Your turn 😊', 'Oops 😅', 'Rematch?', 'Nice game!',
    ];
    const quickReactions = <String>[
      '😆','😉','🥲','😭','🥹','☺️','😬','🥺','😤','🤬','🙄','😒','😣','😵','😎','😈','👿',
    ];
    final canChat = widget.randomSessionId != null || widget.peerUsername.isNotEmpty;
    final sending = _sendingChat;
    return Container(
      color: panel,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: _tab('Quick chat', Icons.bolt_rounded, !showMoves,
                  foreground, accent, () => onTabChanged(false))),
              const SizedBox(width: 8),
              Expanded(child: _tab('Moves', Icons.history_rounded, showMoves,
                  foreground, accent, () => onTabChanged(true))),
              IconButton(onPressed: onClose, tooltip: 'Close',
                  icon: Icon(Icons.close_rounded, color: foreground)),
            ],
          ),
          Divider(height: 1, color: muted.withValues(alpha: .16)),
          const SizedBox(height: 12),
          Expanded(
            child: showMoves
                ? _moveHistory(foreground, muted)
                : !canChat
                    ? Center(child: Text('Quick chat unavailable for this match.',
                        style: TextStyle(color: muted)))
                    : SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('QUICK MESSAGES',
                                style: TextStyle(color: muted, fontSize: 11,
                                  fontWeight: FontWeight.w800, letterSpacing: .7)),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8, runSpacing: 8,
                              children: quickMessages.map((msg) => ActionChip(
                                label: Text(msg, style: TextStyle(color: foreground)),
                                backgroundColor: Theme.of(context).colorScheme.surface,
                                side: BorderSide(color: muted.withValues(alpha: .18)),
                                onPressed: sending ? null : () => _sendQuickChat(msg),
                              )).toList(),
                            ),
                            const SizedBox(height: 20),
                            Text('QUICK REACTIONS',
                                style: TextStyle(color: muted, fontSize: 11,
                                  fontWeight: FontWeight.w800, letterSpacing: .7)),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 5, runSpacing: 8,
                              children: quickReactions.map((emoji) => InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: sending ? null : () => _sendQuickChat(emoji),
                                child: Container(
                                  width: 44, height: 44,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.surface,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: muted.withValues(alpha: .14)),
                                  ),
                                  child: Text(emoji, style: const TextStyle(fontSize: 24)),
                                ),
                              )).toList(),
                            ),
                            if (sending) ...[
                              const SizedBox(height: 12),
                              const Center(child: SizedBox(width: 18, height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2))),
                            ],
                          ],
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _tab(String label, IconData icon, bool active, Color foreground, Color accent, VoidCallback onTap) =>
    InkWell(
      borderRadius: BorderRadius.circular(13),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 13),
        decoration: BoxDecoration(color: active ? accent : Colors.transparent, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 16, color: active ? Colors.white : foreground),
          const SizedBox(width: 7),
          Text(label, style: TextStyle(color: active ? Colors.white : foreground, fontSize: 14, fontWeight: FontWeight.w800)),
        ]),
      ),
    );

  Widget _moveHistory(Color foreground, Color muted) {
    if (_moves.isEmpty) {
      return Center(
        child: Text(
          'Moves will appear here',
          style: TextStyle(color: muted, fontSize: 13),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 5),
      itemCount: (_moves.length / 2).ceil(),
      separatorBuilder: (context, index) => Divider(
        height: 1,
        color: muted.withValues(alpha: .12),
      ),
      itemBuilder: (context, index) {
        final white = _moves[index * 2];
        final black = index * 2 + 1 < _moves.length ? _moves[index * 2 + 1] : '';
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 5),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Text(
                  (index + 1).toString() + '.',
                  style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
              Expanded(
                child: Text(
                  _prettyMove(white),
                  style: TextStyle(color: foreground, fontSize: 14, fontWeight: FontWeight.w800),
                ),
              ),
              Expanded(
                child: Text(
                  _prettyMove(black),
                  style: TextStyle(color: foreground, fontSize: 14),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _prettyMove(String move) => move.length < 4 ? move :
      move.substring(0, 2) + '–' + move.substring(2, 4) + (move.length > 4 ? '=' + move.substring(4).toUpperCase() : '');

  void _showPracticeBubble(String text) {
    _practiceBubbleTimer?.cancel();
    setState(() => _practiceChatBubble = text);
    _practiceBubbleTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _practiceChatBubble = '');
    });
  }

  void _openPracticeQuickChat() {
    const messages = ['Hello', 'Good luck', 'Play fast', 'Nice move', 'Oops!', 'Thinking…', 'Well played', 'Rematch?'];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: false,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final accent = theme.colorScheme.primary;
        final ink = theme.colorScheme.onSurface;
        final muted = theme.colorScheme.onSurfaceVariant;
        final dark = theme.brightness == Brightness.dark;
        return Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: .35)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 40, height: 4, decoration: BoxDecoration(
                  color: theme.colorScheme.outlineVariant, borderRadius: BorderRadius.circular(3))),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: Text('Quick chat', style: TextStyle(color: ink,fontSize: 18,fontWeight: FontWeight.w800))),
                  IconButton(onPressed: () => Navigator.pop(sheetContext), icon: Icon(Icons.close_rounded,color: ink)),
                ]),
                const SizedBox(height: 8),
                GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 3.1,
                  children: messages.map((message) => OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: dark ? theme.colorScheme.surfaceContainerHighest : const Color(0xFFF6F5FF),
                      side: BorderSide(color: const Color(0xFFD9D3FF)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
                    ),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _showPracticeBubble(message);
                    },
                    child: Text(message,style: TextStyle(color: ink,fontSize: 14,fontWeight: FontWeight.w600)),
                  )).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _offerPracticeDraw() {
    if (_finished) return;
    _practiceStatusTimer?.cancel();
    setState(() => _message = 'Draw offered to Chess Bot…');
    _practiceStatusTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted && !_finished) setState(() => _message = '');
    });
  }

  void _togglePracticeMic() => setState(() => _practiceMicOff = !_practiceMicOff);
  void _togglePracticeSpeaker() => setState(() => _practiceSpeakerOff = !_practiceSpeakerOff);

  void _practiceResignTap() {
    if (_finished) {
      _resetOfflineBotMatch();
      return;
    }
    if (!_resignArmed) {
      _resignArmTimer?.cancel();
      setState(() => _resignArmed = true);
      _resignArmTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _resignArmed = false);
      });
      return;
    }
    _resignArmTimer?.cancel();
    setState(() => _resignArmed = false);
    _sendAction('resign');
  }

  Widget _buildPracticeControl({
    required IconData icon,
    required String label,
    required Color accent,
    required Color muted,
    required VoidCallback onTap,
    bool active = false,
    bool warn = false,
  }) {
    final fg = warn ? const Color(0xFFB3261E) : muted;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 48, height: 48,
              decoration: BoxDecoration(
                color: warn ? const Color(0xFFFBE4E2) : active ? accent.withValues(alpha:.16) : const Color(0xFFEEEAFF),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(icon,size: 23,color: active ? accent : warn ? const Color(0xFFB3261E) : accent),
            ),
            const SizedBox(height: 4),
            Text(label,maxLines:1,overflow:TextOverflow.ellipsis,
              style: TextStyle(color:fg,fontSize:11,fontWeight:FontWeight.w700)),
          ]),
        ),
      ),
    );
  }

  Widget _buildPortraitPracticeLayout({
    required BoxConstraints constraints,
    required ThemeData theme,
    required Color foreground,
    required Color muted,
    required Color accent,
  }) {
    final userIsWhite = _isWhite;
    final botIsWhite = !userIsWhite;
    final width = constraints.maxWidth;
    final maxBoardByWidth = width - 24;
    // Match the HTML's fixed-phone composition (header, player cards, board,
    // status, and a four-control dock), shrinking only the board on short screens.
    const fixedHeight = 56 + 64 + 10 + 64 + 10 + 30 + 12 + 78 + 12;
    final maxBoardByHeight = constraints.maxHeight - fixedHeight;
    final boardSize = math.max(180.0, math.min(maxBoardByWidth, maxBoardByHeight)).toDouble();
    final dark = theme.brightness == Brightness.dark;
    final dockColor = dark ? theme.colorScheme.surfaceContainerHighest : Colors.white;
    final htmlChip = dark ? theme.colorScheme.surfaceContainerHighest : const Color(0xFFEEEAFF);
    final statusText = _message.isNotEmpty ? _message : _status();

    return SizedBox(
      key: const ValueKey('chess-practice-portrait-layout'),
      width: width,
      height: constraints.maxHeight,
      child: Column(
        children: [
          SizedBox(
            height: 56,
            child: Row(children: [
              IconButton(
                tooltip: 'Back',
                onPressed: _confirmLeave,
                icon: Icon(Icons.arrow_back_rounded,color: foreground),
              ),
              Expanded(child: Text('Chess · 1v1 Online',maxLines:1,overflow:TextOverflow.ellipsis,
                style: TextStyle(color:foreground,fontSize:17,fontWeight:FontWeight.w800))),
              Material(
                color: accent,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _openPracticeQuickChat,
                  child: const SizedBox(width:44,height:44,
                    child: Icon(Icons.chat_bubble_outline_rounded,color:Colors.white,size:22)),
                ),
              ),
              const SizedBox(width:8),
            ]),
          ),
          _playerCard(botIsWhite),
          const SizedBox(height:10),
          Expanded(
            child: Center(
              child: SizedBox(
                width: boardSize,
                height: boardSize,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _board(accent),
                    if (_finished)
                      Container(
                        color: const Color(0x991B1A3A),
                        alignment: Alignment.center,
                        child: Column(mainAxisSize:MainAxisSize.min,children:[
                          Text(_message.isNotEmpty ? _message : _status(),
                            textAlign:TextAlign.center,
                            style:const TextStyle(color:Colors.white,fontSize:22,fontWeight:FontWeight.w800)),
                          const SizedBox(height:14),
                          FilledButton(
                            style:FilledButton.styleFrom(backgroundColor:Colors.white,foregroundColor:const Color(0xFF4B3BE0)),
                            onPressed:_resetOfflineBotMatch,
                            child:const Text('Play again'),
                          ),
                        ]),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_practiceChatBubble.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                margin: const EdgeInsets.fromLTRB(12,0,14,4),
                padding: const EdgeInsets.symmetric(horizontal:14,vertical:9),
                decoration: BoxDecoration(color:const Color(0xFF4B3BE0),
                  borderRadius:const BorderRadius.only(topLeft:Radius.circular(16),topRight:Radius.circular(16),bottomLeft:Radius.circular(16),bottomRight:Radius.circular(4)),
                  boxShadow:[BoxShadow(color:accent.withValues(alpha:.22),blurRadius:12)],
                ),
                child:Text(_practiceChatBubble,style:const TextStyle(color:Colors.white,fontSize:14,fontWeight:FontWeight.w700)),
              ),
            ),
          Container(
            height:30,
            padding:const EdgeInsets.symmetric(horizontal:16),
            alignment:Alignment.center,
            decoration:BoxDecoration(color:htmlChip,borderRadius:BorderRadius.circular(15)),
            child:Text(statusText,maxLines:1,overflow:TextOverflow.ellipsis,
              style:TextStyle(color:_message.isNotEmpty?theme.colorScheme.error:accent,fontSize:13,fontWeight:FontWeight.w700)),
          ),
          const SizedBox(height:10),
          _playerCard(userIsWhite),
          const SizedBox(height:10),
          Container(
            margin:const EdgeInsets.fromLTRB(12,0,12,8),
            padding:const EdgeInsets.fromLTRB(4,9,4,7),
            decoration:BoxDecoration(
              color:dockColor,
              border:Border.all(color:const Color(0xFFD9D3FF)),
              borderRadius:BorderRadius.circular(26),
              boxShadow:[BoxShadow(color:accent.withValues(alpha:.07),blurRadius:18)],
            ),
            child:Row(children:[
              _buildPracticeControl(icon:_practiceMicOff?Icons.mic_off_rounded:Icons.mic_rounded,
                label:_practiceMicOff?'Mic off':'Mic',accent:accent,muted:muted,
                onTap:_togglePracticeMic,active:!_practiceMicOff),
              _buildPracticeControl(icon:_practiceSpeakerOff?Icons.volume_off_rounded:Icons.volume_up_rounded,
                label:_practiceSpeakerOff?'Speaker off':'Speaker',accent:accent,muted:muted,
                onTap:_togglePracticeSpeaker,active:!_practiceSpeakerOff),
              _buildPracticeControl(icon:Icons.handshake_rounded,label:'Offer draw',
                accent:accent,muted:muted,onTap:_offerPracticeDraw),
              _buildPracticeControl(icon:_finished?Icons.refresh_rounded:Icons.flag_rounded,
                label:_resignArmed?'Tap to confirm':_finished?'Play again':'Resign',
                accent:accent,muted:muted,onTap:_practiceResignTap,warn:_resignArmed),
            ]),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;
    final accent = theme.colorScheme.primary;
    final dark = theme.brightness == Brightness.dark;
    final panel = theme.colorScheme.surfaceContainerHighest.withValues(alpha: dark ? .88 : .98);

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        // The app-wide scaffold color is intentionally transparent; paint the
        // selected Novyn page background here so the Chess route never exposes
        // the navigator's black underlay in light mode.
        backgroundColor: NovynTheme.pageBg(context),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (_offlineBot) {
                return _buildPortraitPracticeLayout(
                  constraints: constraints,
                  theme: theme,
                  foreground: foreground,
                  muted: muted,
                  accent: accent,
                );
              }

              if (constraints.maxWidth < constraints.maxHeight) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.screen_rotation_rounded, color: accent, size: 42),
                      const SizedBox(height: 10),
                      Text(
                        'Rotate your phone to play Chess',
                        style: TextStyle(color: foreground, fontWeight: FontWeight.w800, fontSize: 17),
                      ),
                    ],
                  ),
                );
              }

              final sideWidth = (constraints.maxWidth * .205)
                  .clamp(132.0, 280.0)
                  .toDouble();

              return Padding(
                padding: const EdgeInsets.fromLTRB(5, 0, 5, 2),
                child: Column(
                  children: [
                    SizedBox(
                      height: 38,
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: _confirmLeave,
                            visualDensity: VisualDensity.compact,
                            icon: Icon(Icons.arrow_back_rounded, color: foreground),
                          ),
                          Expanded(
                            child: Text(
                              'Chess · 1v1 Online',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: foreground,
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          Icon(
                            _offlineBot
                                ? Icons.circle
                                : (_socket?.isConnected == true ? Icons.circle : Icons.circle_outlined),
                            color: _offlineBot ? accent : (_socket?.isConnected == true ? Colors.green : Colors.orange),
                            size: 10,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            _offlineBot ? 'Practice' : (_socket?.isConnected == true ? 'Live' : 'Reconnecting'),
                            style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          if (!_offlineBot) ...[
                            const SizedBox(width: 13),
                            Material(
                            color: accent,
                            shape: const CircleBorder(),
                            child: InkWell(
                              onTap: _openMatchPanel,
                              customBorder: const CircleBorder(),
                              child: const SizedBox(
                                width: 42,
                                height: 42,
                                child: Icon(
                                  Icons.chat_bubble_outline_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                          ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 3),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: sideWidth,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _playerCard(false),
                                const SizedBox(height: 24),
                                if (_offlineBot)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: .10),
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(Icons.smart_toy_rounded, color: accent, size: 18),
                                        const SizedBox(width: 8),
                                        Text('Offline practice', style: TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w800)),
                                      ],
                                    ),
                                  )
                                else if (_voiceAllowed)
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                    children: [
                                      _voiceControl(
                                        _voice?.isMuted == true
                                            ? Icons.mic_off_rounded
                                            : Icons.mic_none_rounded,
                                        _voiceMicLabel,
                                        foreground,
                                        muted,
                                        _toggleChessVoice,
                                        hint: _voiceMicHint,
                                        active: _voice?.isConnected == true && _voice?.isMuted != true,
                                      ),
                                      _voiceControl(
                                        _voiceSpeakerEnabled
                                            ? Icons.volume_up_rounded
                                            : Icons.hearing_rounded,
                                        _voiceSpeakerEnabled ? 'Speaker' : 'Earpiece',
                                        foreground,
                                        muted,
                                        _toggleChessVoiceSpeaker,
                                        hint: 'Audio output',
                                        active: _voiceSpeakerEnabled,
                                      ),
                                    ],
                                  )
                                else
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: .08),
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.lock_outline_rounded, color: muted, size: 19),
                                        const SizedBox(height: 6),
                                        Text(
                                          'Friends only',
                                          style: TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w800),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          'Voice chat is available in friend matches',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(color: muted, fontSize: 10),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Column(
                              children: [
                                Expanded(
                                  child: LayoutBuilder(
                                    builder: (context, boardConstraints) {
                                      final size = math.min(
                                        boardConstraints.maxWidth,
                                        boardConstraints.maxHeight,
                                      ).toDouble();
                                      return Center(
                                        child: SizedBox(
                                          width: size,
                                          height: size,
                                          child: _board(accent),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(top: 7),
                                  child: Text(
                                    _message.isNotEmpty ? _message : _status(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: _message.isNotEmpty ? theme.colorScheme.error : muted,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: sideWidth,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _playerCard(true),
                                const SizedBox(height: 24),
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 8,
                                  runSpacing: 12,
                                  children: [
                                    if (_offlineBot)
                                      _roundAction(
                                        _finished ? 'Play again' : 'Resign',
                                        _finished ? Icons.refresh_rounded : Icons.flag_rounded,
                                        foreground,
                                        accent,
                                        _finished ? _resetOfflineBotMatch : () => _sendAction('resign'),
                                      )
                                    else if (_finished)
                                      _roundAction(
                                        'Rematch',
                                        Icons.refresh_rounded,
                                        foreground,
                                        accent,
                                        () {
                                          final rematch = _data['rematch'];
                                          if (rematch is Map && rematch['status'] == 'pending') {
                                            _sendAction(
                                              rematch['requestedBy']?.toString().toLowerCase() == _user
                                                  ? 'rematch_cancel'
                                                  : 'rematch_accept',
                                            );
                                          } else {
                                            _sendAction('rematch_request');
                                          }
                                        },
                                      )
                                    else ...[
                                      if (_data['canClaimDraw'] == true)
                                        _roundAction(
                                          'Claim draw',
                                          Icons.handshake_rounded,
                                          foreground,
                                          accent,
                                          () => _sendAction('claim_draw'),
                                        )
                                      else if (_drawOffer.isNotEmpty && _drawOffer != _user) ...[
                                        _roundAction(
                                          'Accept draw',
                                          Icons.handshake_rounded,
                                          foreground,
                                          accent,
                                          () => _sendAction('draw_accept'),
                                        ),
                                        _roundAction(
                                          'Decline',
                                          Icons.close_rounded,
                                          foreground,
                                          accent,
                                          () => _sendAction('draw_decline'),
                                        ),
                                      ] else
                                        _roundAction(
                                          _drawOffer == _user ? 'Draw sent' : 'Offer draw',
                                          Icons.handshake_rounded,
                                          foreground,
                                          accent,
                                          _drawOffer.isNotEmpty ? null : () => _sendAction('draw_offer'),
                                        ),
                                      _roundAction(
                                        'Resign',
                                        Icons.flag_rounded,
                                        foreground,
                                        accent,
                                        () => _sendAction('resign'),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _roundAction(
    String label,
    IconData icon,
    Color foreground,
    Color accent,
    VoidCallback? action,
  ) {
    final enabled = action != null && !_busy;
    return SizedBox(
      width: 76,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: accent.withValues(alpha: enabled ? .07 : .035),
            shape: const CircleBorder(),
            child: InkWell(
              onTap: enabled ? action : null,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 46,
                height: 46,
                child: Icon(
                  icon,
                  size: 20,
                  color: enabled ? accent : foreground.withValues(alpha: .4),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _voiceControl(
    IconData icon,
    String label,
    Color foreground,
    Color muted,
    VoidCallback onTap, {
    String hint = '',
    bool active = false,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    final surface = Theme.of(context).colorScheme.surfaceContainerHighest;
    return SizedBox(
      width: 88,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: surface,
            shape: const CircleBorder(),
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 60,
                height: 60,
                child: Icon(
                  icon,
                  size: 26,
                  color: active ? accent : foreground,
                ),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: foreground, fontSize: 11, fontWeight: FontWeight.w800),
          ),
          if (hint.isNotEmpty)
            Text(
              hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 9),
            ),
        ],
      ),
    );
  }

}