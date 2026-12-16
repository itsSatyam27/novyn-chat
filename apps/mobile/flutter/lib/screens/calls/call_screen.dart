import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:novyn/widgets/novyn_alert.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import '../main_screen.dart';
import '../chats/chat_detail_screen.dart';
import '../../services/call_platform_service.dart';
import '../../services/call_overlay_service.dart';
import '../../models/user_model.dart';
import '../../services/socket_service.dart';
import '../../services/webrtc_service.dart';
import '../../services/friend_service.dart';
import '../../services/api_service.dart';
import '../../services/auth_service.dart';
import '../../services/audio_manager_service.dart';
import '../../services/settings_service.dart';
import '../../services/notification_service.dart';
import '../../widgets/user_avatar.dart';
import 'package:novyn/services/haptic_service.dart';
import 'group_call_screen.dart';

enum CallState { calling, connected, ended }

class CallScreen extends StatefulWidget {
  final UserModel peer;
  final String callType;
  final bool isIncoming;
  final String? callerId;
  final String? callId;
  final DateTime? callExpiresAt;
  final bool autoAccept;

  const CallScreen({
    super.key,
    required this.peer,
    required this.callType,
    this.isIncoming = false,
    this.callerId,
    this.callId,
    this.callExpiresAt,
    this.autoAccept = false,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  CallState _state = CallState.calling;
  bool _muted = false;
  bool _speakerOn = true;
  bool _speakerRouteChanging = false;
  bool _ringAudioRouteOverridden = false;
  String _requestedAudioRoute = 'speaker';
  bool _cameraSwitching = false;
  bool _acceptingCall = false;
  List<Map<String, dynamic>> _audioRoutes = const [];
  String _activeAudioRoute = 'speaker';
  bool _autoBluetoothRouteAttempted = false;
  StreamSubscription<List<Map<String, dynamic>>>? _audioRouteSubscription;
  bool _cameraOff = false;
  bool _frontCamera = true;
  // Use ValueNotifier so only the timer text widget rebuilds each second
  final ValueNotifier<int> _seconds = ValueNotifier(0);
  Timer? _timer;
  Timer? _videoControlsHideTimer;
  bool _videoControlsVisible = true;
  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;
  final AudioPlayer _audioPlayer = AudioPlayer();
  late final WebRTCService _webrtc;
  late Future<void> _webrtcInit;
  Timer? _callTimeoutTimer;
  Timer? _reconnectGraceTimer;
  StreamSubscription<void>? _socketAuthenticatedSubscription;
  bool _hasEstablishedWebRTCConnection = false;
  bool _isReconnecting = false;
  late String _callId;
  bool _hasLoggedCall = false;
  bool _isMinimized = false;
  bool _isSystemPip = false;
  DateTime? _callStartedAt;
  Route<dynamic>? _callRoute;
  bool _mediaStarted = false;
  bool _mediaInitializing = false;
  Future<void>? _callAudioModeFuture;
  String? _mediaError;
  String? _endReason;

  // Backend call routing is keyed by Novyn username, not a Firebase UID.
  String get _peerId => widget.peer.username.isNotEmpty ? widget.peer.username : widget.peer.uid;

  // Draggable PiP position
  Offset _pipPosition = const Offset(0, 0); // Will be set in initState
  final double _pipWidth = 132;
  final double _pipHeight = 176;

  bool _isVideo = false;
  bool _localVideoExpanded = false;
  bool _networkAudioOnly = false;
  bool get _showVideo => _isVideo && !_networkAudioOnly;
  bool _isScreenSharingLocal = false;
  bool _controlsExpanded = false;
  bool _screenShareTransitioning = false;
  bool _showSharedScreenFirst = true;
  bool _videoUpgradeQueued = false;
  bool _groupTransitioning = false;
  bool _groupRouteOpening = false;
  bool _webrtcDisposedForGroup = false;
  String? _remoteScreenStreamId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _callRoute ??= ModalRoute.of(context);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..repeat(reverse: true);

    _pulse = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurveTween(curve: Curves.easeInOut).animate(_pulseCtrl),
    );

    _webrtc = WebRTCService();
    NotificationService.setActiveCallActionHandler(_handleNotificationCallAction);
    _isVideo = widget.callType == 'video';
    _webrtc.onRemoteScreenShareChanged = (streamId) {
      if (!mounted) return;
      setState(() => _remoteScreenStreamId = streamId);
    };
    _webrtc.onLocalScreenShareChanged = (sharing) {
      if (!mounted) return;
      setState(() => _isScreenSharingLocal = sharing);
    };
    _webrtc.onNetworkRecovered = () {
      if (mounted) {
        _handleWebRTCConnectionChanged();
        SystemSound.play(SystemSoundType.alert);
        context.showNovynAlert(
          const SnackBar(content: Text('Call reconnected'), duration: Duration(seconds: 2)),
        );
      }
    };
    _webrtc.onAutomaticVideoFallback = (audioOnly) {
      if (!mounted) return;
      setState(() => _networkAudioOnly = audioOnly);
      context.showNovynAlert(
        SnackBar(
          content: Text(audioOnly
              ? 'Weak network: switched to audio-only to keep your call connected'
              : 'Network recovered: video restored'),
          duration: const Duration(seconds: 3),
        ),
      );
      _refreshMiniOverlay();
    };
    _webrtc.addListener(_handleWebRTCConnectionChanged);
    CallPlatformService.setPipListener((inPip) {
      if (!mounted) return;
      setState(() => _isSystemPip = inPip);
      if (inPip) {
        _videoControlsHideTimer?.cancel();
      } else {
        _keepVideoControlsVisible();
      }
      _refreshMiniOverlay();
    });
    CallPlatformService.setCallNotificationListeners(
      onTap: _expandCall,
      onAction: _handleNotificationCallAction,
    );
    unawaited(CallPlatformService.setCallActive(true, isVideo: _isVideo));
    _callId = widget.callId ?? '';
    _socketAuthenticatedSubscription =
        context.read<SocketService>().authenticatedEvents.listen((_) {
      if (!mounted ||
          _state != CallState.connected ||
          !_hasEstablishedWebRTCConnection ||
          !_isWebRTCConnectionHealthy) return;
      final socket = context.read<SocketService>();
      socket.resumeCall(_callId);
      if (_isReconnecting) _recoverCallConnection();
    });
    _webrtcInit = _initWebRTC();
    _listenToAudioRoutes();
    _playRingtone();
    _listenToCallEvents();

    if (!widget.isIncoming) {
      _callId = context.read<SocketService>().sendCallInvite(
        _peerId,
        isVideo: _showVideo,
      );
    }

    // Honor the original server deadline so tapping an old push cannot
    // restart the incoming call's 45-second ring window.
    final ringTimeLeft = widget.callExpiresAt == null
        ? const Duration(seconds: 45)
        : widget.callExpiresAt!.difference(DateTime.now());
    if (ringTimeLeft <= Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _state != CallState.ended) {
          widget.isIncoming ? _rejectCall() : _endCall();
        }
      });
    } else {
      _callTimeoutTimer = Timer(ringTimeLeft, () {
        if (_state == CallState.calling && mounted) {
          widget.isIncoming ? _rejectCall() : _endCall();
        }
      });
    }

    // Set initial PiP position (top-right) after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final size = MediaQuery.of(context).size;
        setState(() {
          _pipPosition = Offset(
            size.width - _pipWidth - 16, // 16px from right
            80, // Below top bar
          );
        });
      }
    });
    if (widget.autoAccept) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _state == CallState.calling) unawaited(_acceptCall());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.isIncoming &&
        _state == CallState.calling &&
        !_hasLoggedCall) {
      if (widget.callExpiresAt != null &&
          !widget.callExpiresAt!.isAfter(DateTime.now())) {
        _rejectCall();
      } else {
        unawaited(_revalidateIncomingCall());
      }
    }
  }

  Future<void> _revalidateIncomingCall() async {
    final socket = context.read<SocketService>();
    for (var attempt = 0;
        attempt < 24 && !(socket.isConnected && socket.isAuthenticated);
        attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted || _state != CallState.calling) return;
    }
    if (!mounted || _state != CallState.calling) return;
    final status = await socket.checkCallStatus(_peerId, _callId);
    if (!mounted || _state != CallState.calling || status == null) return;
    if (status != 'ringing') {
      _stopRingtone();
      _handleCallEnded(logStatus: 'missed', logCall: false);
    }
  }

  Future<void> _applyConnectedAudioDefault() async {
    final route = _isVideo ? 'speaker' : 'earpiece';
    _requestedAudioRoute = route;
    _ringAudioRouteOverridden = false;
    try {
      await _ensureCallAudioMode();
      await _setPlayerAudioRoute(route);
      if (!WebRTC.platformIsAndroid) {
        await _webrtc.toggleSpeaker(route == 'speaker');
      }
      final changed = WebRTC.platformIsAndroid
          ? await AudioManagerService.setAudioRoute(route)
          : true;
      if (changed && mounted) {
        setState(() {
          _activeAudioRoute = route;
          _speakerOn = route == 'speaker';
        });
        if (WebRTC.platformIsAndroid) await _refreshAudioRoutes();
      } else if (!changed) {
        debugPrint('[NovynCalls] Native audio route change was not confirmed: $route');
      }
    } catch (error) {
      debugPrint('[NovynCalls] Could not apply connected audio route: $error');
    }
  }

  Future<void> _initWebRTC() async {
    try {
      await _webrtc.init();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _mediaError = 'Call audio/video could not be initialized. Check device permissions.');
    }
  }

  Future<void> _ensureCallAudioMode() {
    return _callAudioModeFuture ??= () async {
      await _webrtcInit;
      if (WebRTC.platformIsAndroid) {
        await AudioManagerService.startCallMode();
      }
    }();
  }

  Future<void> _ensureVideoCallForegroundService() async {
    if (!WebRTC.platformIsAndroid) return;
    final cameraPermission = await Permission.camera.request();
    if (!cameraPermission.isGranted) {
      throw StateError('Camera permission was not granted.');
    }
    await CallPlatformService.startForegroundCall(
      peerName: widget.peer.name,
      isVideo: true,
    );
    await CallPlatformService.setCallActive(true, isVideo: true);
    _publishActiveCallNotification();
  }

  Future<void> _ensureLocalMedia() async {
    await _ensureCallAudioMode();
    if (!mounted || _state == CallState.ended) return;
    if (_mediaStarted) return;
    if (_mediaInitializing) {
      while (_mediaInitializing) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (!mounted || _state == CallState.ended) return;
      }
      if (_mediaStarted) return;
    }
    _mediaInitializing = true;
    try {
      if (WebRTC.platformIsAndroid) {
        final microphonePermission = await Permission.microphone.request();
        if (!microphonePermission.isGranted) {
          throw StateError('Microphone permission was not granted.');
        }
        if (_isVideo) {
          final cameraPermission = await Permission.camera.request();
          if (!cameraPermission.isGranted) {
            throw StateError('Camera permission was not granted.');
          }
        }
        await CallPlatformService.startForegroundCall(
          peerName: widget.peer.name,
          isVideo: _isVideo,
        );
        if (_state == CallState.connected) _publishActiveCallNotification();
      }
      await _webrtc.startLocalStream(video: _isVideo);
      if (!mounted || _state == CallState.ended) {
        await _webrtc.stopLocalMediaCapture();
        return;
      }
      if (_muted) _webrtc.toggleMute(true);
      if (_cameraOff) _webrtc.toggleCamera(true);
      _mediaStarted = true;
      _mediaError = null;
    } catch (_) {
      if (WebRTC.platformIsAndroid) {
        await CallPlatformService.stopForegroundCall();
      }
      if (!mounted || _state == CallState.ended) return;
      rethrow;
    } finally {
      _mediaInitializing = false;
    }
  }

  Future<void> _playRingtone() async {
    try {
      await _ensureCallAudioMode();
      if (!mounted || _state != CallState.calling) return;

      // Speaker is the default while ringing, but the user's tap wins even if
      // it happens while audio mode/player initialization is still awaiting.
      var route = _ringAudioRouteOverridden ? _requestedAudioRoute : 'speaker';
      final playerRoute = route;
      await _setPlayerAudioRoute(playerRoute);
      route = _ringAudioRouteOverridden ? _requestedAudioRoute : playerRoute;
      if (route != playerRoute) await _setPlayerAudioRoute(route);
      var routed = WebRTC.platformIsAndroid
          ? await AudioManagerService.setAudioRoute(route)
          : true;

      // A route tap may arrive while Android is applying the default speaker
      // route. Re-apply the requested route after that in-flight operation.
      final latestRoute = _ringAudioRouteOverridden ? _requestedAudioRoute : route;
      if (latestRoute != route) {
        route = latestRoute;
        await _setPlayerAudioRoute(route);
        routed = WebRTC.platformIsAndroid
            ? await AudioManagerService.setAudioRoute(route)
            : true;
      }
      if (routed && mounted && _state == CallState.calling) {
        setState(() {
          _activeAudioRoute = route;
          _speakerOn = route == 'speaker';
        });
      }
      if (WebRTC.platformIsAndroid) await _refreshAudioRoutes();
    } catch (error) {
      debugPrint('[NovynCalls] Could not route call ringtone: $error');
    }
    if (!mounted || _state != CallState.calling ||
        context.read<AuthService>().user?.presenceMode == 'busy') return;
    final preferences = context.read<SettingsService>();
    if (preferences.callRingtone == 'None') return;
    await _audioPlayer.setReleaseMode(ReleaseMode.loop);
    await _audioPlayer.setVolume(preferences.callVolume.clamp(0.0, 1.0).toDouble());

    Source ringSource;
    if (!widget.isIncoming) {
      // The caller hears the standard ringback while waiting for the peer.
      ringSource = AssetSource('audio/call_ring.mp3');
    } else if (preferences.callRingtone == 'Custom') {
      final customPath = preferences.customRingtonePath;
      if (customPath != null && await File(customPath).exists()) {
        ringSource = DeviceFileSource(customPath);
      } else {
        // A custom file is stored locally. If it was removed or is not present
        // on this device, safely fall back to the built-in ringtone.
        debugPrint('[NovynCalls] Custom ringtone is unavailable; using default.');
        ringSource = AssetSource('audio/ringtone.mp3');
      }
    } else {
      final asset = switch (preferences.callRingtone) {
        'Classic' => 'audio/call_ring.mp3',
        'Soft chime' => 'audio/notification.mp3',
        _ => 'audio/ringtone.mp3', // Includes the legacy Binary setting.
      };
      ringSource = AssetSource(asset);
    }
    await _audioPlayer.play(ringSource);
  }

  Future<void> _setPlayerAudioRoute(String routeId) async {
    // audioplayers defaults to a media stream, which can ignore Android's
    // communication-device route. Use a voice-communication audio context so
    // ringtone/ringback follows the same speaker/earpiece choice as WebRTC.
    final route = routeId == 'speaker'
        ? AudioContextConfigRoute.speaker
        : routeId == 'earpiece'
            ? AudioContextConfigRoute.earpiece
            : AudioContextConfigRoute.system;
    try {
      await _audioPlayer.setAudioContext(AudioContextConfig(route: route).build());
    } catch (_) {
      // WebRTC/native route selection remains available if a platform rejects
      // the optional player-specific audio context.
    }
  }

  void _stopRingtone() async {
    await _audioPlayer.stop();
  }

  Future<void> _listenToAudioRoutes() async {
    if (!WebRTC.platformIsAndroid) return;
    _audioRouteSubscription = AudioManagerService.routeChanges.listen(
      (routes) {
        if (!mounted) return;
        _applyAudioRoutes(routes);
      },
      onError: (_) {},
    );

    // Android 12+ requires runtime BLUETOOTH_CONNECT permission to enumerate
    // communication devices. Keep calls usable if permission is declined.
    try {
      await Permission.bluetoothConnect.request();
    } catch (_) {}
    if (WebRTC.platformIsAndroid) await _refreshAudioRoutes();
  }

  Future<void> _refreshAudioRoutes() async {
    if (!WebRTC.platformIsAndroid) return;
    final routes = await AudioManagerService.getAvailableRoutes();
    if (!mounted) return;
    _applyAudioRoutes(routes);
  }

  void _applyAudioRoutes(List<Map<String, dynamic>> routes) {
    final bluetooth = routes.where((route) => route['kind'] == 'bluetooth').toList();
    final active = routes.where((route) => route['selected'] == true);
    setState(() {
      _audioRoutes = routes;
      if (active.isNotEmpty) {
        _activeAudioRoute = active.first['id']?.toString() ?? 'earpiece';
      }
      _speakerOn = _activeAudioRoute == 'speaker';
      if (bluetooth.isEmpty) _autoBluetoothRouteAttempted = false;
    });

    // Prefer a connected headset for calls, just like native dialers.
    if (bluetooth.isNotEmpty &&
        !_activeAudioRoute.startsWith('bluetooth:') &&
        !_autoBluetoothRouteAttempted) {
      _autoBluetoothRouteAttempted = true;
      _selectAudioRoute(bluetooth.first['id'].toString());
    }
  }

  Future<void> _selectAudioRoute(String routeId) async {
    if (!mounted || _state == CallState.ended) return;
    if (_state == CallState.calling) _ringAudioRouteOverridden = true;
    _requestedAudioRoute = routeId;
    HapticService.vibrate(NovynHapticType.selection, category: HapticCategory.calls);
    try {
      await _ensureCallAudioMode();
      if (!mounted || _state == CallState.ended) return;
      await _setPlayerAudioRoute(routeId);
      // Android routes communication audio through AudioManager's selected
      // communication device. The legacy WebRTC speaker flag can override it.
      if (!WebRTC.platformIsAndroid &&
          (routeId == 'speaker' || routeId == 'earpiece')) {
        await _webrtc.toggleSpeaker(routeId == 'speaker');
      }
      final changed = WebRTC.platformIsAndroid
          ? await AudioManagerService.setAudioRoute(routeId)
          : (routeId == 'speaker' || routeId == 'earpiece');
      if (changed && mounted) {
        setState(() {
          _activeAudioRoute = routeId;
          _speakerOn = routeId == 'speaker';
        });
        if (WebRTC.platformIsAndroid) await _refreshAudioRoutes();
      } else if (mounted) {
        context.showNovynAlert(
          const SnackBar(content: Text('Could not switch call audio device.')),
        );
      }
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(content: Text('Could not switch call audio device: $error')),
        );
      }
    }
  }

  Future<void> _toggleSpeaker() async {
    if (_speakerRouteChanging || _state == CallState.ended) return;
    _speakerRouteChanging = true;
    final target = _speakerOn ? 'earpiece' : 'speaker';
    try {
      await _selectAudioRoute(target);
      _refreshMiniOverlay();
      _publishActiveCallNotification();
    } finally {
      _speakerRouteChanging = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _switchCamera() async {
    if (_cameraSwitching || _screenShareTransitioning || !_mediaStarted || !_isVideo ||
        _state != CallState.connected) return;
    setState(() => _cameraSwitching = true);
    try {
      await _webrtc.switchCamera();
      if (mounted) setState(() => _frontCamera = !_frontCamera);
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(content: Text('Could not switch camera: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _cameraSwitching = false);
    }
  }


  void _toggleCamera() {
    if (!_mediaStarted || !_isVideo || _state != CallState.connected ||
        _screenShareTransitioning) return;
    HapticService.vibrate(NovynHapticType.selection, category: HapticCategory.calls);
    setState(() => _cameraOff = !_cameraOff);
    _webrtc.toggleCamera(_cameraOff);
    _refreshMiniOverlay();
  }

  void _handleNotificationCallAction(String actionId) {
    if (!mounted || _state != CallState.connected) return;
    switch (actionId) {
      case 'call_toggle_mute':
        _toggleMute();
        break;
      case 'call_toggle_speaker':
        unawaited(_toggleSpeaker());
        break;
      case 'call_end':
        _endCall();
        break;
    }
  }

  void _publishActiveCallNotification() {
    if (!mounted || _state != CallState.connected) return;
    if (WebRTC.platformIsAndroid) {
      unawaited(CallPlatformService.updateForegroundCall(
        peerName: widget.peer.name,
        isVideo: _isVideo,
        connected: true,
        muted: _muted,
        speakerOn: _speakerOn,
        reconnecting: _isReconnecting,
        callStartedAtMillis: _callStartedAt?.millisecondsSinceEpoch,
      ));
      return;
    }
    unawaited(NotificationService.showActiveCallNotification(
      callId: _callId,
      caller: widget.peer.username,
      isVideo: _isVideo,
      muted: _muted,
      speakerOn: _speakerOn,
    ));
  }

  void _toggleMute() {
    HapticService.vibrate(NovynHapticType.selection, category: HapticCategory.calls);
    final newVal = !_muted;
    _webrtc.toggleMute(newVal);
    setState(() => _muted = newVal);
    _refreshMiniOverlay();
    _publishActiveCallNotification();
  }

  void _listenToCallEvents() {
    final socket = context.read<SocketService>();

    socket.onCallPeerReconnectingCallback = (data) {
      if (!mounted ||
          data['callId']?.toString() != _callId ||
          _state != CallState.connected) return;
      _beginCallReconnect();
    };
    socket.onCallPeerReconnectedCallback = (data) {
      if (!mounted || data['callId']?.toString() != _callId) return;
      // Only clear reconnecting when the media connection also reports healthy.
      _handleWebRTCConnectionChanged();
    };

    socket.onGroupCallPromotedCallback = (data) {
      if (!mounted || _state != CallState.connected ||
          data['callId']?.toString() != _callId) return;
      unawaited(_enterGroupCall(data));
    };

    // Peer accepted → start WebRTC as caller
    socket.onCallAccepted((data) async {
      if (data['callId']?.toString().isNotEmpty == true &&
          data['callId']?.toString() != _callId) return;
      if (!mounted || _state != CallState.calling) return;
      _callTimeoutTimer?.cancel();
      _stopRingtone();
      await _applyConnectedAudioDefault();
      if (!mounted || _state != CallState.calling) return;
      setState(() => _state = CallState.connected);
      _publishActiveCallNotification();
      _refreshMiniOverlay();
      _pulseCtrl.stop();
      _startTimer();
      _handleWebRTCConnectionChanged();
      if (_videoUpgradeQueued) {
        _videoUpgradeQueued = false;
        _requestVideoUpgrade();
      }

      // Caller creates the offer
      if (!widget.isIncoming) {
        try {
          await _ensureLocalMedia();
          if (!mounted || _state != CallState.connected) return;
          await _webrtc.createPeerConnection(socket, _peerId, true, callId: _callId);
        } catch (_) {
          socket.endCall(_peerId, callId: _callId, reason: 'Microphone or camera permission was denied.');
          _handleCallEnded(logStatus: 'missed');
        }
      }
    });

    // Incoming WebRTC offer → create peer connection as receiver
    socket.onWebRTCOffer = (data) async {
      if (!mounted) return;
      if (_isVideo) await _applyConnectedAudioDefault();
      if (!mounted) return;
      if (!_webrtc.hasPeerConnection) {
        await _webrtc.createPeerConnection(socket, _peerId, false, callId: _callId);
      }
      await _webrtc.handleOffer(Map<String, dynamic>.from(data), socket, _peerId, _callId);
      if (mounted) {
        final offerIncludesVideo = data['sdp']?.toString().contains('m=video') == true;
        setState(() {
          if (offerIncludesVideo) _isVideo = true;
        });
        if (offerIncludesVideo) {
          unawaited(CallPlatformService.setCallActive(true, isVideo: true));
          _publishActiveCallNotification();
        }
      }
    };

    // Incoming answer → set remote description
    socket.onWebRTCAnswer = (data) async {
      await _webrtc.handleAnswer(Map<String, dynamic>.from(data));
      if (mounted) setState(() {});
    };

    // ICE candidates
    socket.onWebRTCIceCandidate = (data) async {
      await _webrtc.handleIceCandidate(Map<String, dynamic>.from(data));
    };

    socket.onCallRejected(() {
      _stopRingtone();
      _handleCallEnded(logStatus: 'missed');
    });

    socket.onCallMediaUpgradeRequestCallback = (data) async {
      if (!mounted || data['callId']?.toString() != _callId || _isVideo) return;
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Switch to video?'),
          content: Text('${widget.peer.name} wants to upgrade this voice call to video.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Accept')),
          ],
        ),
      );
      if (!mounted) return;
      var consentGranted = accepted == true;
      if (consentGranted) {
        try {
          await _ensureVideoCallForegroundService();
          await _webrtc.addLocalVideoTrack();
        } catch (error) {
          consentGranted = false;
          if (mounted) {
            context.showNovynAlert(
              SnackBar(content: Text('Camera could not start: $error')),
            );
          }
        }
      }
      if (!mounted) return;
      socket.respondCallMediaUpgrade(_peerId, _callId, accepted: consentGranted);
    };

    socket.onCallScreenShareChangedCallback = (data) {
      if (!mounted || data['callId']?.toString() != _callId) return;
      final streamId = data['streamId']?.toString();
      final normalizedStreamId =
          streamId == null || streamId.isEmpty ? null : streamId;
      _webrtc.setRemoteScreenShare(
        normalizedStreamId,
        replacesVideoTrack: normalizedStreamId == null
            ? null
            : data['replacesVideoTrack'] == true,
      );
      setState(() => _remoteScreenStreamId = streamId);
    };

    // Web clients publish screen-share state through the normal WebRTC
    // signaling channel. Their camera sender may keep its original stream ID.
    socket.onWebRTCSignalCallback = (data) {
      if (!mounted || data['callId']?.toString() != _callId) return;
      final signal = data['signal'];
      if (signal is! Map || signal['type']?.toString() != 'screen_share_state') return;
      final isSharing = signal['isSharing'] == true;
      final rawId = signal['streamId']?.toString().trim() ?? '';
      final streamId = isSharing
          ? (rawId.isNotEmpty ? rawId : '__remote_screen_share__')
          : null;
      _webrtc.setRemoteScreenShare(
        streamId,
        replacesVideoTrack: streamId == null
            ? null
            : (signal['replacesVideoTrack'] == true ||
                streamId == '__remote_screen_share__'),
      );
      setState(() => _remoteScreenStreamId = streamId);
    };

    socket.onCallMediaUpgradeResponseCallback = (data) async {
      if (!mounted || data['callId']?.toString() != _callId || data['accepted'] != true || _isVideo) return;
      try {
        await _ensureVideoCallForegroundService();
        await _webrtc.addVideoTrackAndRenegotiate(socket, _peerId, _callId);
        if (mounted) {
          setState(() => _isVideo = true);
          _keepVideoControlsVisible();
          await CallPlatformService.setCallActive(true, isVideo: true);
          _publishActiveCallNotification();
        }
      } catch (error) {
        if (mounted) {
          context.showNovynAlert(
            SnackBar(content: Text('Could not start video: $error')),
          );
        }
      }
    };

    socket.onCallEnded((data) {
      final endedCallId = data['callId']?.toString() ?? '';
      if (endedCallId.isNotEmpty && endedCallId != _callId) return;
      _stopRingtone();
      final reason = data['reason']?.toString();
      final status = _state == CallState.connected
          ? (widget.isIncoming ? 'incoming' : 'outgoing')
          : (widget.isIncoming ? 'missed' : 'outgoing');
      _handleCallEnded(logStatus: status, reason: reason);
    });
  }

  Widget _buildReconnectBanner() {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xE817192B),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: .16)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .2),
              blurRadius: 16,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
            SizedBox(width: 9),
            Text(
              'Reconnecting…',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMiniCallWindow() => _CallMiniWindow(
        peer: widget.peer,
        isVideo: _isVideo,
        webrtc: _webrtc,
        seconds: _seconds,
        state: _state,
        reconnecting: _isReconnecting,
        muted: _muted,
        speakerOn: _speakerOn,
        cameraOff: _cameraOff,
        onExpand: _expandCall,
        onEnd: _endCall,
        onToggleMute: _toggleMute,
        onToggleSpeaker: _toggleSpeaker,
        onToggleCamera: () {
          setState(() => _cameraOff = !_cameraOff);
          _webrtc.toggleCamera(_cameraOff);
          _refreshMiniOverlay();
        },
      );

  void _refreshMiniOverlay() {
    // Voice calls stay in the background with the ongoing-call notification.
    // Only a video call gets a floating mini-window or system PiP surface.
    if (!_isMinimized || !_showVideo) {
      _removeMiniOverlay();
      return;
    }
    CallOverlayService.show(
      _isSystemPip ? _buildSystemPipContent() : _buildMiniCallWindow(),
    );
  }

  void _removeMiniOverlay() {
    CallOverlayService.hide();
  }

  void _minimizeCall() {
    if (_isMinimized || _state == CallState.ended || !mounted) return;
    _videoControlsHideTimer?.cancel();
    setState(() => _isMinimized = true);
    _refreshMiniOverlay();
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 170),
        pageBuilder: (_, animation, secondaryAnimation) => MainScreen(
          managePresence: false,
          onCallHostExit: _onMinimizedHostDisposed,
        ),
        transitionsBuilder: (_, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, .025),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  void _onMinimizedHostDisposed() {
    if (!mounted || !_isMinimized) return;
    _removeMiniOverlay();
    setState(() => _isMinimized = false);
  }

  void _expandCall() {
    if (!mounted) return;
    _removeMiniOverlay();
    setState(() => _isMinimized = false);
    _keepVideoControlsVisible();
    final navigator = Navigator.of(context);
    final route = _callRoute;
    if (route != null) {
      navigator.popUntil((candidate) => identical(candidate, route));
    }
  }

  void _startTimer() {
    _callStartedAt ??= DateTime.now().subtract(
      Duration(seconds: _seconds.value),
    );
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _seconds.value++;
    });
    _publishActiveCallNotification();
    _scheduleVideoControlsAutoHide();
  }

  bool get _isWebRTCConnectionHealthy {
    final connected = _webrtc.connectionState ==
        RTCPeerConnectionState.RTCPeerConnectionStateConnected;
    final iceState = _webrtc.iceConnectionState;
    final iceConnected =
        iceState == RTCIceConnectionState.RTCIceConnectionStateConnected ||
        iceState == RTCIceConnectionState.RTCIceConnectionStateCompleted;
    return connected && iceConnected;
  }

  void _handleWebRTCConnectionChanged() {
    if (!mounted ||
        _state != CallState.connected ||
        _groupTransitioning ||
        _webrtcDisposedForGroup) return;
    if (_isWebRTCConnectionHealthy) {
      _hasEstablishedWebRTCConnection = true;
      final socket = context.read<SocketService>();
      if (_isReconnecting && socket.isConnected && socket.isAuthenticated) {
        socket.resumeCall(_callId);
        _recoverCallConnection();
      }
      return;
    }
    if (!_hasEstablishedWebRTCConnection) return;

    final connectionState = _webrtc.connectionState;
    final iceState = _webrtc.iceConnectionState;
    final disconnected =
        connectionState ==
            RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
        connectionState ==
            RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
        connectionState ==
            RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
        iceState == RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
        iceState == RTCIceConnectionState.RTCIceConnectionStateFailed;
    if (disconnected) _beginCallReconnect();
  }

  void _beginCallReconnect() {
    if (!mounted ||
        _state != CallState.connected ||
        _isReconnecting ||
        _hasLoggedCall ||
        _groupTransitioning) return;
    _timer?.cancel();
    _reconnectGraceTimer?.cancel();
    setState(() => _isReconnecting = true);
    _refreshMiniOverlay();
    _publishActiveCallNotification();
    _reconnectGraceTimer = Timer(const Duration(seconds: 15), () {
      if (!mounted ||
          _state != CallState.connected ||
          !_isReconnecting ||
          _hasLoggedCall) return;
      _endCallAfterReconnectTimeout();
    });
  }

  void _recoverCallConnection() {
    final socket = context.read<SocketService>();
    if (!mounted ||
        !_isReconnecting ||
        !socket.isConnected ||
        !socket.isAuthenticated) return;
    _reconnectGraceTimer?.cancel();
    _reconnectGraceTimer = null;
    setState(() => _isReconnecting = false);
    _startTimer();
    _refreshMiniOverlay();
  }

  void _endCallAfterReconnectTimeout() {
    if (_state == CallState.ended || _hasLoggedCall) return;
    const reason = 'Connection lost. Call ended after 15 seconds.';
    _reconnectGraceTimer?.cancel();
    _reconnectGraceTimer = null;
    _timer?.cancel();
    context.read<SocketService>().endCall(
      _peerId,
      callId: _callId,
      reason: reason,
    );
    _handleCallEnded(
      logStatus: widget.isIncoming ? 'incoming' : 'outgoing',
      reason: reason,
    );
  }

  void _handleCallEnded({
    required String logStatus,
    String? reason,
    bool logCall = true,
  }) {
    _timer?.cancel();
    _reconnectGraceTimer?.cancel();
    _reconnectGraceTimer = null;
    _isReconnecting = false;
    _audioRouteSubscription?.cancel();
    _callTimeoutTimer?.cancel();
    // Release the microphone/camera as soon as hang-up is observed; the call
    // route remains visible briefly for its end animation and history update.
    if (!_groupTransitioning && !_webrtcDisposedForGroup) {
      unawaited(_webrtc.stopLocalMediaCapture());
    }
    unawaited(NotificationService.clearIncomingCallNotification(_callId));
    if (!mounted || _hasLoggedCall) return;
    _hasLoggedCall = true;
    unawaited(NotificationService.clearActiveCallNotification());
    setState(() {
      _state = CallState.ended;
      _endReason = reason;
    });
    _refreshMiniOverlay();
    if (reason != null && reason.isNotEmpty && mounted) {
      context.showNovynAlert(
        SnackBar(content: Text(reason), duration: const Duration(seconds: 2)),
      );
    }
    // Reset audio mode back to normal
    if (WebRTC.platformIsAndroid) unawaited(AudioManagerService.resetMode());
    unawaited(CallPlatformService.setCallActive(false));

    final auth = context.read<AuthService>();
    final myUsername = auth.user?.username ?? '';
    if (logCall) {
      ApiService.logCall(
        callerId: widget.isIncoming ? _peerId : myUsername,
        receiverId: widget.isIncoming ? myUsername : _peerId,
        type: widget.callType,
        status: logStatus,
        duration: _seconds.value,
        callId: _callId,
      );
    }

    Future.delayed(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      final navigator = Navigator.of(context);
      if (_isMinimized) {
        _removeMiniOverlay();
        final route = _callRoute;
        if (route != null) {
          navigator.popUntil((candidate) => identical(candidate, route));
        }
      }
      if (navigator.canPop()) navigator.pop();
    });
  }

  // Snap PiP to nearest edge (like WhatsApp)
  void _snapToEdge() {
    if (!mounted) return;
    
    final size = MediaQuery.of(context).size;
    final safeArea = MediaQuery.of(context).padding;
    
    // Define safe boundaries
    final minX = 8.0;
    final maxX = size.width - _pipWidth - 8;
    final minY = safeArea.top + 60; // Below top bar
    final maxY = size.height - _pipHeight - 120; // Above bottom controls
    
    // Current center position
    final centerX = _pipPosition.dx + _pipWidth / 2;
    final centerY = _pipPosition.dy + _pipHeight / 2;
    
    // Determine which edge is closest
    final distanceToLeft = centerX;
    final distanceToRight = size.width - centerX;
    final distanceToTop = centerY;
    final distanceToBottom = size.height - centerY;
    
    // Find minimum distance
    final minDistance = [
      distanceToLeft,
      distanceToRight,
      distanceToTop,
      distanceToBottom,
    ].reduce((a, b) => a < b ? a : b);
    
    double targetX = _pipPosition.dx;
    double targetY = _pipPosition.dy;
    
    // Snap to nearest edge
    if (minDistance == distanceToLeft) {
      // Snap to left edge
      targetX = minX;
      targetY = _pipPosition.dy.clamp(minY, maxY);
    } else if (minDistance == distanceToRight) {
      // Snap to right edge
      targetX = maxX;
      targetY = _pipPosition.dy.clamp(minY, maxY);
    } else if (minDistance == distanceToTop) {
      // Snap to top edge
      targetX = _pipPosition.dx.clamp(minX, maxX);
      targetY = minY;
    } else {
      // Snap to bottom edge
      targetX = _pipPosition.dx.clamp(minX, maxX);
      targetY = maxY;
    }
    
    // Animate to target position
    setState(() {
      _pipPosition = Offset(targetX, targetY);
    });
  }

  void _handleVideoAction() {
    if (_isVideo) return;
    HapticService.vibrate(NovynHapticType.selection, category: HapticCategory.calls);
    if (_state == CallState.connected) {
      _requestVideoUpgrade();
    } else if (_state == CallState.calling && !widget.isIncoming) {
      setState(() => _videoUpgradeQueued = !_videoUpgradeQueued);
      context.showNovynAlert(
        SnackBar(content: Text(_videoUpgradeQueued
          ? 'Video will be requested when the call connects.'
          : 'Video request removed.'), behavior: SnackBarBehavior.floating),
      );
    }
  }

  void _requestVideoUpgrade() {
    if (_isVideo || _state != CallState.connected) return;
    context.read<SocketService>().requestCallMediaUpgrade(_peerId, _callId);
    context.showNovynAlert(
      const SnackBar(content: Text('Video request sent')),
    );
  }

  Future<void> _toggleScreenShare() async {
    if (_state != CallState.connected || _screenShareTransitioning || _cameraSwitching) return;
    setState(() => _screenShareTransitioning = true);
    final socket = context.read<SocketService>();
    try {
      if (_isScreenSharingLocal) {
        await _webrtc.stopScreenShare(socket, _peerId, _callId);
        if (mounted) setState(() => _isScreenSharingLocal = false);
      } else {
        await _webrtc.startScreenShare(socket, _peerId, _callId);
        if (mounted) {
          setState(() {
            _isScreenSharingLocal = true;
            _showSharedScreenFirst = true;
          });
        }
      }
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(content: Text('Could not share screen: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _screenShareTransitioning = false);
    }
  }

  bool get _hasAnyScreenShare =>
      _isScreenSharingLocal || (_remoteScreenStreamId?.isNotEmpty == true);

  Widget _buildScreenShareCall() {
    final screenRenderer = _webrtc.remoteScreenRenderer;
    final cameraRenderer = _isScreenSharingLocal
        ? _webrtc.localRenderer
        : _webrtc.remoteRenderer;
    final screenView = _isScreenSharingLocal
        ? const Center(
            child: Icon(Icons.screen_share_rounded, color: Colors.white70, size: 42),
          )
        : RTCVideoView(
            screenRenderer,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
          );
    final remoteShareReplacedCamera = !_isScreenSharingLocal &&
        _remoteScreenStreamId?.isNotEmpty == true &&
        identical(
          _webrtc.remoteScreenRenderer.srcObject,
          _webrtc.remoteRenderer.srcObject,
        );
    final cameraView = _isScreenSharingLocal && (!_showVideo || _cameraOff)
        ? const Center(
            child: Icon(Icons.screen_share_rounded, color: Colors.white70, size: 42),
          )
        : remoteShareReplacedCamera
        ? Center(
            child: UserAvatar(
              name: widget.peer.name,
              photoUrl: widget.peer.photoUrl,
              radius: 38,
            ),
          )
        : RTCVideoView(
            cameraRenderer,
            mirror: _isScreenSharingLocal && _frontCamera,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          );
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(color: const Color(0xFF090B14)),
        Positioned.fill(
          child: !_isScreenSharingLocal && _showSharedScreenFirst
              ? screenView
              : cameraView,
        ),
        if (!_isScreenSharingLocal)
        Positioned(
          top: 54, right: 16,
          child: GestureDetector(
            onTap: () => setState(() => _showSharedScreenFirst = !_showSharedScreenFirst),
            child: Container(
              width: 116, height: 164,
              decoration: BoxDecoration(
                color: const Color(0xFF17192B),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white70, width: 1.4),
              ),
              clipBehavior: Clip.antiAlias,
              child: _showSharedScreenFirst ? cameraView : screenView,
            ),
          ),
        ),
        Positioned(
          top: 12, left: 16, right: 16,
          child: SafeArea(
            child: Row(
              children: [
                _CallGlassButton(icon: Icons.keyboard_arrow_down_rounded, onTap: _minimizeCall),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _isScreenSharingLocal ? 'You are sharing your screen' : '${widget.peer.name} is sharing a screen',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: _buildConnectedCallTray(overVideo: true),
          ),
        ),
      ],
    );
  }

  void _endCall() {
    if (_state == CallState.ended || _hasLoggedCall) return;
    _reconnectGraceTimer?.cancel();
    _isReconnecting = false;
    HapticService.vibrate(NovynHapticType.medium, category: HapticCategory.calls);
    _stopRingtone();
    context.read<SocketService>().endCall(_peerId, callId: _callId);
    _handleCallEnded(
      logStatus: _state == CallState.connected ? 'outgoing' : 'missed',
    );
  }

  Future<void> _acceptCall() async {
    if (_state != CallState.calling || _hasLoggedCall || _acceptingCall) return;
    if (widget.callExpiresAt != null &&
        !widget.callExpiresAt!.isAfter(DateTime.now())) {
      _rejectCall();
      return;
    }
    HapticService.vibrate(NovynHapticType.medium, category: HapticCategory.calls);
    setState(() => _acceptingCall = true);
    try {
      await _ensureLocalMedia();
      if (!mounted || _state != CallState.calling) return;
      if (widget.callExpiresAt != null &&
          !widget.callExpiresAt!.isAfter(DateTime.now())) {
        _rejectCall();
        return;
      }
      final acceptance = await context
          .read<SocketService>()
          .acceptCall(widget.callerId ?? _peerId, _callId);
      if (!mounted) return;
      if (acceptance['ok'] != true) {
        // If the server connected the pair but its acknowledgement was lost,
        // explicitly tear that state down instead of leaving a ghost call.
        context.read<SocketService>().endCall(
          widget.callerId ?? _peerId,
          callId: _callId,
          reason: 'Call acceptance could not be confirmed.',
        );
        _stopRingtone();
        _handleCallEnded(
          logStatus: 'missed',
          reason: acceptance['message']?.toString() ?? 'This call is no longer available.',
        );
        return;
      }
      if (widget.callExpiresAt != null &&
          !widget.callExpiresAt!.isAfter(DateTime.now())) {
        context.read<SocketService>().endCall(
          widget.callerId ?? _peerId,
          callId: _callId,
          reason: 'Call expired before acceptance was confirmed.',
        );
        _handleCallEnded(logStatus: 'missed', logCall: false);
        return;
      }
      _stopRingtone();
      await _applyConnectedAudioDefault();
      if (!mounted || _state != CallState.calling) return;
      setState(() => _state = CallState.connected);
      _publishActiveCallNotification();
      _refreshMiniOverlay();
      _pulseCtrl.stop();
      _startTimer();
      _handleWebRTCConnectionChanged();
    } catch (_) {
      if (!mounted) return;
      setState(() => _mediaError = 'Microphone/camera permission is required to answer this call.');
      context.showNovynAlert(SnackBar(content: Text(_mediaError!)));
    } finally {
      if (mounted) setState(() => _acceptingCall = false);
    }
  }

  void _rejectCall() {
    if (_state == CallState.ended || _hasLoggedCall) return;
    HapticService.vibrate(NovynHapticType.medium, category: HapticCategory.calls);
    _stopRingtone();
    context.read<SocketService>().rejectCall(widget.callerId ?? _peerId, _callId);
    _handleCallEnded(logStatus: 'missed');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _removeMiniOverlay();
    if (!_groupTransitioning) {
      NotificationService.setActiveCallActionHandler(null);
      CallPlatformService.setCallNotificationListeners();
      unawaited(NotificationService.clearActiveCallNotification());
      unawaited(CallPlatformService.setCallActive(false));
      unawaited(_webrtc.stopLocalMediaCapture());
      if (WebRTC.platformIsAndroid) unawaited(AudioManagerService.resetMode());
    }
    if (!_groupTransitioning) CallPlatformService.setPipListener(null);
    _timer?.cancel();
    _videoControlsHideTimer?.cancel();
    _callTimeoutTimer?.cancel();
    _reconnectGraceTimer?.cancel();
    _socketAuthenticatedSubscription?.cancel();
    _webrtc.removeListener(_handleWebRTCConnectionChanged);
    _pulseCtrl.dispose();
    _audioPlayer.dispose();
    if (!_webrtcDisposedForGroup) _webrtc.dispose();
    _seconds.dispose();
    // Clear WebRTC callbacks
    final socket = context.read<SocketService>();
    socket.onWebRTCOffer = null;
    socket.onWebRTCAnswer = null;
    socket.onWebRTCIceCandidate = null;
    socket.onCallMediaUpgradeRequestCallback = null;
    socket.onCallMediaUpgradeResponseCallback = null;
    socket.onCallScreenShareChangedCallback = null;
    socket.onWebRTCSignalCallback = null;
    _webrtc.onRemoteScreenShareChanged = null;
    _webrtc.onLocalScreenShareChanged = null;
    _webrtc.onNetworkRecovered = null;
    // Clear call event callbacks so stale handlers don't fire next call
    socket.onCallAcceptedCallback = null;
    socket.onCallRejectedCallback = null;
    socket.onCallEndedCallback = null;
    socket.onCallPeerReconnectingCallback = null;
    socket.onCallPeerReconnectedCallback = null;
    if (!_groupTransitioning) socket.onGroupCallPromotedCallback = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      // Back is a minimize action, never a hang-up. Keep the call route and
      // WebRTC session alive underneath the app's main screen.
      canPop: _state == CallState.ended,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _state != CallState.ended) _minimizeCall();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _isSystemPip
                ? _buildSystemPipContent()
                : (_hasAnyScreenShare && _state == CallState.connected
                    ? _buildScreenShareCall()
                    : (_showVideo && _state == CallState.connected
                        ? _buildVideoCall()
                        : _buildVoiceCall())),
            if (_isReconnecting && !_isSystemPip)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 66,
                left: 20,
                right: 20,
                child: _buildReconnectBanner(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSystemPipContent() {
    final hasScreen = _hasAnyScreenShare && !_isScreenSharingLocal;
    final hasRemoteVideo = _showVideo && _webrtc.remoteStream != null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF272B4B), Color(0xFF101225)],
              ),
            ),
          ),
          if (hasScreen)
            RTCVideoView(
              _webrtc.remoteScreenRenderer,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
            )
          else if (hasRemoteVideo)
            RTCVideoView(
              _webrtc.remoteRenderer,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            )
          else
            Positioned(
              left: 14,
              top: 0,
              bottom: 0,
              child: Center(
                child: UserAvatar(
                  name: widget.peer.name,
                  photoUrl: widget.peer.photoUrl,
                  radius: 38,
                ),
              ),
            ),
          Positioned(
            left: hasScreen || hasRemoteVideo ? 10 : 104,
            right: 8,
            top: 0,
            bottom: 0,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.58),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.peer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                      const SizedBox(height: 3),
                      ValueListenableBuilder<int>(
                        valueListenable: _seconds,
                        builder: (_, value, __) => Text(
                          _state == CallState.connected
                              ? (_isReconnecting ? 'Reconnecting…' : _formatDuration(value))
                              : _statusText(value),
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<UserModel?> _pickGroupCallInvitee() async {
    final socket = context.read<SocketService>();
    final account = context.read<AuthService>().user?.username ?? '';
    if (account.isEmpty) return null;

    final friendService = context.read<FriendService>();
    List<UserModel> friends;
    try {
      friends = friendService.cachedFriends ?? socket.contacts.friends;
      if (friends.isEmpty) {
        friends = await friendService
            .friendsStream(account)
            .first
            .timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      friends = socket.contacts.friends;
    }
    if (!mounted) return null;

    final excluded = <String>{account.toLowerCase(), _peerId.toLowerCase()};
    final available = friends
        .where((friend) =>
            friend.username.trim().isNotEmpty &&
            !excluded.contains(friend.username.toLowerCase()))
        .toList(growable: false);
    if (available.isEmpty) {
      context.showNovynAlert(
        const SnackBar(content: Text('No other available contacts to add.')),
      );
      return null;
    }

    return showModalBottomSheet<UserModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .62,
          child: Column(
            children: [
              const SizedBox(height: 14),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Theme.of(sheetContext).colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Add a person to this call',
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                      ),
                    ),
                    Text(
                      '2/4',
                      style: TextStyle(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  itemCount: available.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
                  itemBuilder: (context, index) {
                    final friend = available[index];
                    return ListTile(
                      leading: UserAvatar(
                        name: friend.name,
                        photoUrl: friend.photoUrl,
                        radius: 22,
                      ),
                      title: Text(friend.name),
                      subtitle: Text('@' + friend.username),
                      trailing: const Icon(Icons.add_circle_outline_rounded),
                      onTap: () => Navigator.pop(sheetContext, friend),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _promoteToGroupCall() async {
    if (_groupTransitioning || _state != CallState.connected) return;
    if (!_webrtc.hasPeerConnection || _webrtc.localStream == null) {
      context.showNovynAlert(
        const SnackBar(content: Text('Call audio is still connecting. Try adding people in a moment.')),
      );
      return;
    }

    // Pick the invitee before converting the live 1:1 session. Cancelling the
    // picker or failing server validation therefore leaves the current call
    // untouched and avoids the old second "Add people" step on the group UI.
    final invitee = await _pickGroupCallInvitee();
    if (invitee == null || !mounted) return;

    setState(() => _groupTransitioning = true);
    final result = await context.read<SocketService>().promoteCallToGroup(
      callId: _callId,
      isVideo: _isVideo,
      invitees: <String>[invitee.username],
    );
    if (!mounted) return;
    if (result['ok'] == true) {
      await _enterGroupCall(result);
    } else {
      setState(() => _groupTransitioning = false);
      context.showNovynAlert(
        SnackBar(content: Text(result['message']?.toString() ?? 'Could not invite this person. Your call is still active.')),
      );
    }
  }

  Future<void> _enterGroupCall(Map data) async {
    if (_groupRouteOpening || _state != CallState.connected || !mounted) return;
    final groupCallId = data['groupCallId']?.toString().trim() ?? '';
    if (groupCallId.isEmpty) return;
    _groupTransitioning = true;
    _groupRouteOpening = true;
    _callTimeoutTimer?.cancel();
    _stopRingtone();
    await _webrtc.dispose();
    _webrtcDisposedForGroup = true;
    if (!mounted || _state != CallState.connected) return;
    final rawParticipants = data['participants'];
    final participants = rawParticipants is List
        ? rawParticipants.whereType<Map>()
            .map((person) => Map<String, dynamic>.from(person))
            .toList()
        : <Map<String, dynamic>>[];
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => GroupCallScreen(
          groupCallId: groupCallId,
          callId: _callId,
          isVideo: data['isVideo'] == true || _isVideo,
          participants: participants,
          initialMediaStates: data['mediaStates'] is Map
              ? Map<String, dynamic>.from(data['mediaStates'] as Map)
              : const <String, dynamic>{},
          initialPendingInvitations: data['pendingInvitations'] is List
              ? (data['pendingInvitations'] as List)
                  .whereType<Map>()
                  .map((item) => Map<String, dynamic>.from(item))
                  .toList()
              : const <Map<String, dynamic>>[],
          initialScreenSharer: data['screenSharer']?.toString(),
          initialScreenStreamId: data['screenStreamId']?.toString(),
        ),
      ),
    );
  }

  void _scheduleVideoControlsAutoHide() {
    _videoControlsHideTimer?.cancel();
    if (!mounted ||
        !_showVideo ||
        _state != CallState.connected ||
        _isMinimized ||
        _isSystemPip ||
        !_videoControlsVisible) {
      return;
    }
    _videoControlsHideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted ||
          !_showVideo ||
          _state != CallState.connected ||
          _isMinimized ||
          _isSystemPip ||
          !_videoControlsVisible) {
        return;
      }
      setState(() => _videoControlsVisible = false);
    });
  }

  void _keepVideoControlsVisible() {
    if (!mounted ||
        !_showVideo ||
        _state != CallState.connected ||
        _isMinimized ||
        _isSystemPip) {
      return;
    }
    if (!_videoControlsVisible) {
      setState(() => _videoControlsVisible = true);
    }
    _scheduleVideoControlsAutoHide();
  }

  void _handleVideoSurfaceTap() {
    if (!mounted || !_showVideo || _state != CallState.connected) return;
    if (_videoControlsVisible) {
      _videoControlsHideTimer?.cancel();
      setState(() => _videoControlsVisible = false);
    } else {
      _keepVideoControlsVisible();
    }
  }


  Future<void> _showAudioRouteSheet() async {
    final theme = Theme.of(context);
    final routes = <Map<String, dynamic>>[
      {'id': 'earpiece', 'name': 'Phone', 'icon': Icons.phone_android_rounded},
      {'id': 'speaker', 'name': 'Speaker', 'icon': Icons.volume_up_rounded},
      ..._audioRoutes
          .where((route) => route['kind'] == 'bluetooth')
          .map((route) => <String, dynamic>{
                'id': route['id']?.toString() ?? '',
                'name': route['name']?.toString() ?? 'Bluetooth',
                'icon': Icons.bluetooth_audio_rounded,
              })
          .where((route) => (route['id'] as String).isNotEmpty),
    ];
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 38, height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(8),
                )),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Audio output',
                  style: TextStyle(color: theme.colorScheme.onSurface,
                    fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 8),
              for (final route in routes)
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: Icon(route['icon'] as IconData,
                    color: route['id'] == _activeAudioRoute
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant),
                  title: Text(route['name'] as String,
                    style: TextStyle(color: theme.colorScheme.onSurface,
                      fontWeight: route['id'] == _activeAudioRoute
                          ? FontWeight.w700 : FontWeight.w500)),
                  trailing: route['id'] == _activeAudioRoute
                      ? Icon(Icons.check_circle_rounded,
                          color: theme.colorScheme.primary)
                      : null,
                  onTap: () => Navigator.of(sheetContext)
                      .pop(route['id'] as String),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) {
      await _selectAudioRoute(selected);
      _refreshMiniOverlay();
      _publishActiveCallNotification();
    }
  }

  Future<void> _showMoreCallOptions() async {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        Widget option(IconData icon, String title, String value,
            {String? subtitle}) {
          return ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: Container(
              width: 42, height: 42,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .11),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: accent, size: 21),
            ),
            title: Text(title, style: TextStyle(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w600)),
            subtitle: subtitle == null ? null : Text(subtitle),
            onTap: () => Navigator.of(sheetContext).pop(value),
          );
        }
        return SafeArea(
          top: false,
          child: Container(
            margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 38, height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(8))),
                const SizedBox(height: 14),
                Align(alignment: Alignment.centerLeft,
                  child: Text('More options',
                    style: TextStyle(color: theme.colorScheme.onSurface,
                      fontSize: 18, fontWeight: FontWeight.w700))),
                const SizedBox(height: 8),
                if (_isVideo)
                  option(Icons.flip_camera_android_rounded, 'Flip camera',
                    'flip-camera',
                    subtitle: 'Switch between front and rear camera'),
                option(
                  _isScreenSharingLocal
                      ? Icons.stop_screen_share_rounded
                      : Icons.screen_share_rounded,
                  _isScreenSharingLocal ? 'Stop sharing' : 'Share screen',
                  'screen-share',
                ),
                if (_hasAnyScreenShare && !_isScreenSharingLocal)
                  option(Icons.swap_horiz_rounded, 'Switch shared view',
                    'switch-shared-view'),
                option(Icons.person_add_alt_1_rounded,
                  _groupTransitioning ? 'Preparing invite…' : 'Add people',
                  'add-people',
                  subtitle: 'Invite another person to this call'),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'flip-camera':
        await _switchCamera();
        break;
      case 'screen-share':
        await _toggleScreenShare();
        break;
      case 'switch-shared-view':
        setState(() => _showSharedScreenFirst = !_showSharedScreenFirst);
        break;
      case 'add-people':
        await _promoteToGroupCall();
        break;
    }
  }

  Widget _buildConnectedCallTray({bool overVideo = false}) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final dark = theme.brightness == Brightness.dark && !overVideo;
    final panel = overVideo
        ? Colors.white
        : (dark ? const Color(0xFF252233) : Colors.white);
    final ink = overVideo
        ? const Color(0xFF1E1A46)
        : theme.colorScheme.onSurface;
    final mutedInk = overVideo
        ? const Color(0xFF6B6793)
        : theme.colorScheme.onSurfaceVariant;
    final inactive = overVideo
        ? const Color(0xFFF0EDFF)
        : (dark ? const Color(0xFF39344F) : const Color(0xFFF0EDFF));
    final border = overVideo
        ? const Color(0xFFE4E0FB)
        : theme.colorScheme.outlineVariant.withValues(alpha: .75);

    Widget action({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      bool active = false,
      bool disabled = false,
    }) {
      return Expanded(
        child: Opacity(
          opacity: disabled ? .45 : 1,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: active ? accent : inactive,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: disabled ? null : onTap,
                  child: SizedBox(width: 53, height: 53,
                    child: Icon(icon,
                      color: active ? Colors.white : ink, size: 24)),
                ),
              ),
              const SizedBox(height: 6),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: mutedInk, fontSize: 11.5,
                  fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
      decoration: BoxDecoration(
        color: panel.withValues(alpha: overVideo ? .96 : 1),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: border),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: .10),
            blurRadius: 24, offset: const Offset(0, 8)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            action(
              icon: _speakerRouteChanging
                  ? Icons.hourglass_top_rounded
                  : (_speakerOn ? Icons.volume_up_rounded : Icons.volume_down_rounded),
              label: _speakerRouteChanging ? 'Switching…' : 'Speaker',
              active: _speakerOn,
              disabled: _speakerRouteChanging,
              onTap: _showAudioRouteSheet,
            ),
            action(
              icon: _isVideo
                  ? (_cameraOff ? Icons.videocam_off_rounded : Icons.videocam_rounded)
                  : Icons.videocam_rounded,
              label: 'Video',
              active: _isVideo ? _cameraOff : _videoUpgradeQueued,
              disabled: _isVideo && (!_mediaStarted || _screenShareTransitioning),
              onTap: _isVideo ? _toggleCamera : _handleVideoAction,
            ),
            action(
              icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
              label: 'Mute',
              active: _muted,
              disabled: !_mediaStarted,
              onTap: _toggleMute,
            ),
            action(
              icon: Icons.more_horiz_rounded,
              label: 'More',
              onTap: _showMoreCallOptions,
            ),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: Material(
              color: const Color(0xFFEF343A),
              borderRadius: BorderRadius.circular(19),
              child: InkWell(
                borderRadius: BorderRadius.circular(19),
                onTap: _endCall,
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.call_end_rounded, color: Colors.white, size: 23),
                    SizedBox(width: 9),
                    Text('End call', style: TextStyle(color: Colors.white,
                      fontSize: 14, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Video call UI  // ── Video call UI ──────────────────────────────────────────────────────
  Widget _buildVideoCall() {
    final connected = _state == CallState.connected;
    final localVideoIsMain =
        _localVideoExpanded && _webrtc.localStream != null;
    final remoteVideoIsMain =
        !localVideoIsMain && _webrtc.remoteStream != null;

    final Widget mainVideo = localVideoIsMain && !_cameraOff
        ? RTCVideoView(
            _webrtc.localRenderer,
            mirror: _frontCamera,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          )
        : remoteVideoIsMain
            ? RTCVideoView(
                _webrtc.remoteRenderer,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            : Container(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(-0.35, -0.55),
                    radius: 1.25,
                    colors: [
                      Color(0xFF5967B8),
                      Color(0xFF25294D),
                      Color(0xFF0B0D1B),
                    ],
                    stops: [0, .52, 1],
                  ),
                ),
                child: localVideoIsMain && _cameraOff
                    ? const Center(
                        child: Icon(
                          Icons.videocam_off_rounded,
                          color: Colors.white70,
                          size: 48,
                        ),
                      )
                    : Stack(
                        children: [
                          Positioned(
                            right: -100,
                            bottom: 60,
                            child: Container(
                              width: 360,
                              height: 360,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: [
                                    Color(0x886D4C91),
                                    Color(0x006D4C91),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Center(
                            child: AnimatedBuilder(
                              animation: _pulse,
                              builder: (_, child) => Transform.scale(
                                scale: _state == CallState.calling
                                    ? _pulse.value
                                    : 1,
                                child: child,
                              ),
                              child: UserAvatar(
                                name: widget.peer.name,
                                photoUrl: widget.peer.photoUrl,
                                radius: 112,
                              ),
                            ),
                          ),
                        ],
                      ),
              );

    final Widget pictureInPicture = GestureDetector(
      onTap: () {
        if (_webrtc.localStream == null || _webrtc.remoteStream == null) {
          return;
        }
        HapticService.vibrate(
          NovynHapticType.selection,
          category: HapticCategory.calls,
        );
        setState(() => _localVideoExpanded = !_localVideoExpanded);
      },
      onPanUpdate: (details) {
        setState(() {
          _pipPosition = Offset(
            (_pipPosition.dx + details.delta.dx)
                .clamp(8.0, MediaQuery.sizeOf(context).width - _pipWidth - 8)
                .toDouble(),
            (_pipPosition.dy + details.delta.dy)
                .clamp(
                  MediaQuery.paddingOf(context).top + 70,
                  MediaQuery.sizeOf(context).height - _pipHeight - 180,
                )
                .toDouble(),
          );
        });
      },
      child: Container(
        width: _pipWidth,
        height: _pipHeight,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF17192B),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .28),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: localVideoIsMain
            ? (_webrtc.remoteStream != null
                ? RTCVideoView(
                    _webrtc.remoteRenderer,
                    objectFit:
                        RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  )
                : Center(
                    child: UserAvatar(
                      name: widget.peer.name,
                      photoUrl: widget.peer.photoUrl,
                      radius: 42,
                    ),
                  ))
            : _cameraOff
                ? const Center(
                    child: Icon(
                      Icons.videocam_off_rounded,
                      color: Colors.white70,
                      size: 30,
                    ),
                  )
                : _webrtc.localStream != null
                    ? RTCVideoView(
                        _webrtc.localRenderer,
                        mirror: _frontCamera,
                        objectFit:
                            RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                      )
                    : const Center(
                        child: Icon(
                          Icons.videocam_rounded,
                          color: Colors.white70,
                          size: 30,
                        ),
                      ),
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _handleVideoSurfaceTap,
            child: mainVideo,
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: .34),
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black.withValues(alpha: .72),
                  ],
                  stops: const [0, .25, .58, 1],
                ),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        SafeArea(
          child: Column(
            children: [
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) => _keepVideoControlsVisible(),
                child: AnimatedOpacity(
                  opacity: _videoControlsVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 190),
                  curve: Curves.easeOut,
                  child: IgnorePointer(
                    ignoring: !_videoControlsVisible,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 18, 0),
                      child: Row(
                        children: [
                          _CallGlassButton(
                            icon: Icons.keyboard_arrow_down_rounded,
                            onTap: _minimizeCall,
                          ),
                          const Spacer(),
                          Column(
                            children: [
                              Text(
                                widget.peer.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              ValueListenableBuilder<int>(
                                valueListenable: _seconds,
                                builder: (_, secs, __) => Text(
                                  connected
                                      ? (_isReconnecting
                                          ? 'Reconnecting…'
                                          : _formatDuration(secs))
                                      : _statusText(secs),
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          _CallNetworkIndicator(webrtc: _webrtc),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const Spacer(),
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) => _keepVideoControlsVisible(),
                child: AnimatedOpacity(
                  opacity: _videoControlsVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 190),
                  curve: Curves.easeOut,
                  child: IgnorePointer(
                    ignoring: !_videoControlsVisible,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_audioRoutes.any((route) => route['kind'] == 'bluetooth'))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _buildAudioRouteSelector(),
                          ),
                        if (_state == CallState.calling && widget.isIncoming)
                          _buildIncomingControls()
                        else if (_state == CallState.calling)
                          _buildCallingControls()
                        else
                          _buildConnectedCallTray(overVideo: true),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          left: _pipPosition.dx,
          top: _pipPosition.dy,
          child: pictureInPicture,
        ),
      ],
    );
  }


  Widget _buildConnectedVoiceCall() {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF1E1A46);
    final mutedInk = dark ? const Color(0xFFAAA8C6) : const Color(0xFF6B6793);
    final surface = dark ? const Color(0xFF252233) : Colors.white;
    final border = dark ? const Color(0xFF403A50) : const Color(0xFFE4E0FB);

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [
                  const Color(0xFF17172F),
                  Color.lerp(const Color(0xFF17172F), accent, .13)!,
                ]
              : [
                  Color.lerp(Colors.white, accent, .055)!,
                  Color.lerp(const Color(0xFFF7F5FF), accent, .09)!,
                ],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -105, top: 150,
            child: Container(
              width: 300, height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  accent.withValues(alpha: dark ? .16 : .10),
                  accent.withValues(alpha: 0),
                ]),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                  child: Row(
                    children: [
                      _CallLightHeaderButton(
                        icon: Icons.keyboard_arrow_down_rounded,
                        foreground: ink, background: surface, border: border,
                        onTap: _minimizeCall,
                      ),
                      Expanded(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13, vertical: 9),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: dark ? .18 : .09),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: accent.withValues(alpha: dark ? .30 : .20)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.call_rounded, size: 16, color: accent),
                                const SizedBox(width: 7),
                                Text('Voice call', style: TextStyle(
                                  color: ink, fontSize: 12.5,
                                  fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                        ),
                      ),
                      _buildConnectedNetworkBadge(compact: true),
                    ],
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final avatarSize =
                          constraints.maxHeight < 380 ? 148.0 : 184.0;
                      return Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22, vertical: 10),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: avatarSize, height: avatarSize,
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: surface,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(
                                      alpha: dark ? .22 : .95),
                                    width: 5),
                                  boxShadow: [
                                    BoxShadow(
                                      color: accent.withValues(alpha: .14),
                                      blurRadius: 30, spreadRadius: 8,
                                      offset: const Offset(0, 12)),
                                  ],
                                ),
                                child: ClipOval(
                                  child: UserAvatar(
                                    name: widget.peer.name,
                                    photoUrl: widget.peer.photoUrl,
                                    radius: avatarSize / 2 - 6,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 25),
                              Text(widget.peer.name,
                                textAlign: TextAlign.center,
                                maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: ink, fontSize: 29, height: 1.12,
                                  letterSpacing: -.55,
                                  fontWeight: FontWeight.w800)),
                              const SizedBox(height: 8),
                              ValueListenableBuilder<int>(
                                valueListenable: _seconds,
                                builder: (_, seconds, __) => Text(
                                  _isReconnecting
                                      ? 'Reconnecting…'
                                      : _formatDuration(seconds),
                                  style: TextStyle(
                                    color: mutedInk, fontSize: 16,
                                    fontWeight: FontWeight.w600)),
                              ),
                              const SizedBox(height: 15),
                              _buildConnectedNetworkBadge(),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                _buildConnectedCallTray(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVoiceCall() {
    if (_state == CallState.connected) return _buildConnectedVoiceCall();

    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF1E1B49);
    final mutedInk = dark ? const Color(0xFFAAA8C6) : const Color(0xFF5D5A85);
    final surface = dark ? const Color(0xFF17172B) : Colors.white;
    final border = dark ? const Color(0xFF39345F) : const Color(0xFFDDD8FF);
    final accent = Theme.of(context).colorScheme.primary;
    final incoming = _state == CallState.calling && widget.isIncoming;
    final connected = _state == CallState.connected;
    final calling = _state == CallState.calling;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [
                  const Color(0xFF17172F),
                  Color.lerp(const Color(0xFF11182D), accent, .10)!,
                ]
              : [
                  Color.lerp(Colors.white, accent, .055)!,
                  Color.lerp(const Color(0xFFF5F1FF), accent, .10)!,
                ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -110,
            top: 170,
            child: Container(
              width: 330,
              height: 330,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  accent.withValues(alpha: dark ? .14 : .12),
                  accent.withValues(alpha: 0),
                ]),
              ),
            ),
          ),
          Positioned(
            left: -145,
            bottom: 20,
            child: Container(
              width: 350,
              height: 350,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  accent.withValues(alpha: dark ? .10 : .08),
                  accent.withValues(alpha: 0),
                ]),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 9, 16, 0),
                  child: Row(
                    children: [
                      _CallLightHeaderButton(
                        icon: Icons.keyboard_arrow_down_rounded,
                        foreground: ink,
                        background: surface,
                        border: border,
                        onTap: _state == CallState.ended
                            ? () => Navigator.of(context).maybePop()
                            : _minimizeCall,
                      ),
                      Expanded(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: dark ? .18 : .09),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: accent.withValues(alpha: dark ? .30 : .20),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                                  size: 16,
                                  color: accent,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _isVideo ? 'Video call' : 'Voice call',
                                  style: TextStyle(
                                    color: ink,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 44),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedBuilder(
                            animation: _pulse,
                            builder: (_, child) => Transform.scale(
                              scale: calling ? _pulse.value : 1,
                              child: child,
                            ),
                            child: _buildCallAvatarRings(
                              dark,
                              border,
                              compact: incoming,
                              showVideoBadge: incoming && _isVideo,
                            ),
                          ),
                          SizedBox(height: incoming ? 15 : 22),
                          Text(widget.peer.name,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: ink, fontSize: incoming ? 27 : 31,
                              height: 1.12, letterSpacing: -.7,
                              fontWeight: FontWeight.w800)),
                          const SizedBox(height: 7),
                          ValueListenableBuilder<int>(
                            valueListenable: _seconds,
                            builder: (_, seconds, __) => Text(
                              connected
                                  ? (_isReconnecting
                                      ? 'Reconnecting…'
                                      : _formatDuration(seconds))
                                  : incoming
                                      ? 'Incoming ${widget.callType} call'
                                      : calling ? 'Ringing' : (_endReason ?? 'Call ended'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: mutedInk, fontSize: 15.5,
                                fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (!incoming && _state != CallState.ended) ...[
                            const SizedBox(height: 20),
                            _buildCallConnectionBadge(surface, border, mutedInk),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (_audioRoutes.any((route) => route['kind'] == 'bluetooth'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildAudioRouteSelector(),
                  ),
                if (incoming)
                  _buildIncomingControls()
                else if (connected)
                  _buildConnectedCallTray(overVideo: true)
                else if (calling)
                  _buildCallingControls()
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 28),
                    child: Text('Call ended', style: TextStyle(color: mutedInk)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCallAvatarRings(
    bool dark,
    Color border, {
    bool compact = false,
    bool showVideoBadge = false,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    final outerSize = compact ? 176.0 : 204.0;
    final middleSize = compact ? 132.0 : 150.0;
    final innerSize = compact ? 100.0 : 112.0;
    final avatarSize = compact ? 116.0 : 132.0;
    final avatarRadius = compact ? 54.0 : 62.0;
    final hasPhoto = widget.peer.photoUrl.trim().isNotEmpty;
    final initial = widget.peer.name.trim().isNotEmpty
        ? widget.peer.name.trim().substring(0, 1).toUpperCase()
        : '?';
    final avatar = hasPhoto
        ? UserAvatar(
            name: widget.peer.name,
            photoUrl: widget.peer.photoUrl,
            radius: avatarRadius,
          )
        : Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(accent, Colors.white, .20)!,
                  accent,
                ],
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              initial,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 42 : 50,
                fontWeight: FontWeight.w700,
              ),
            ),
          );

    return SizedBox(
      width: outerSize,
      height: outerSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: outerSize,
            height: outerSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: border.withValues(alpha: dark ? .25 : .58),
                width: 1.3,
              ),
            ),
          ),
          Container(
            width: middleSize,
            height: middleSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: accent.withValues(alpha: .20),
                width: 1.4,
              ),
            ),
          ),
          Container(
            width: innerSize,
            height: innerSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: accent.withValues(alpha: .28),
                width: 1.4,
              ),
            ),
          ),
          Container(
            width: avatarSize,
            height: avatarSize,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: dark ? .18 : .16),
                  blurRadius: compact ? 22 : 32,
                  spreadRadius: compact ? 2 : 6,
                ),
              ],
            ),
            child: ClipOval(child: avatar),
          ),
          if (showVideoBadge)
            Positioned(
              right: compact ? 8 : 22,
              bottom: compact ? 8 : 20,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: dark ? const Color(0xFF17172F) : Colors.white,
                    width: 3,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: .20),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.videocam_rounded,
                  size: 17,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCallConnectionBadge(Color surface, Color border, Color mutedInk) {
    return ListenableBuilder(
      listenable: _webrtc,
      builder: (context, _) {
        final quality = _webrtc.networkQuality;
        final good = quality == 'good' || quality == 'excellent';
        final signal = good
            ? const Color(0xFF6B55F2)
            : quality == 'poor' ? const Color(0xFFEF4444) : const Color(0xFFE0A12B);
        final label = quality == 'excellent'
            ? 'Excellent connection'
            : quality == 'good'
                ? 'Good connection'
                : quality == 'poor' ? 'Poor connection' : 'Checking connection';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: border),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.network_cell_rounded, size: 16, color: signal),
            const SizedBox(width: 8),
            Text(label, style: TextStyle(color: mutedInk, fontSize: 12.5,
              fontWeight: FontWeight.w700)),
          ]),
        );
      },
    );
  }


  Widget _buildConnectedNetworkBadge({
    bool onDark = false,
    bool compact = false,
  }) {
    return ListenableBuilder(
      listenable: _webrtc,
      builder: (context, _) {
        final quality = _webrtc.networkQuality.toLowerCase();
        final reconnecting = _isReconnecting ||
            quality.contains('reconnect') || quality == 'disconnected';
        final poor = quality == 'poor';
        final good = quality == 'good' || quality == 'excellent';
        final color = reconnecting
            ? const Color(0xFFEF4444)
            : poor
                ? const Color(0xFFF97316)
                : good
                    ? const Color(0xFF16A34A)
                    : (onDark ? Colors.white70 : const Color(0xFF8B87A8));
        final label = reconnecting
            ? 'Reconnecting'
            : poor
                ? 'Poor connection'
                : quality == 'excellent'
                    ? 'Excellent connection'
                    : good
                        ? 'Good connection'
                        : 'Checking connection';
        final shortLabel = reconnecting
            ? 'Retrying'
            : poor
                ? 'Poor'
                : good
                    ? 'Good'
                    : 'Checking';
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 9 : 13,
            vertical: compact ? 8 : 9),
          decoration: BoxDecoration(
            color: onDark
                ? Colors.black.withValues(alpha: .30)
                : (Theme.of(context).brightness == Brightness.dark
                    ? Colors.white.withValues(alpha: .07)
                    : Colors.white.withValues(alpha: .86)),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: onDark
                  ? Colors.white.withValues(alpha: .16)
                  : Theme.of(context).colorScheme.outlineVariant
                      .withValues(alpha: .7)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.signal_cellular_alt_rounded,
                size: compact ? 17 : 16, color: color),
              const SizedBox(width: 5),
              Text(compact ? shortLabel : label,
                style: TextStyle(
                  color: onDark
                      ? Colors.white
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: compact ? 10.5 : 12,
                  fontWeight: FontWeight.w700)),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openPeerChat() async {
    HapticService.vibrate(NovynHapticType.selection, category: HapticCategory.calls);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => ChatDetailScreen(peer: widget.peer)),
    );
  }

  Future<void> _showReminderOptions() async {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reminder = await showModalBottomSheet<Duration>(
      context: context,
      backgroundColor: dark ? const Color(0xFF17172B) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 38, height: 4,
                decoration: BoxDecoration(
                  color: dark ? Colors.white24 : const Color(0xFFDDD8FF),
                  borderRadius: BorderRadius.circular(8)))),
              const SizedBox(height: 18),
              Text('Remind me to call back', style: TextStyle(
                color: dark ? Colors.white : const Color(0xFF1E1B49),
                fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 7),
              Text('Choose when Novyn should remind you.',
                style: TextStyle(color: dark ? const Color(0xFFAAA8C6) :
                  const Color(0xFF5D5A85), fontSize: 13)),
              const SizedBox(height: 10),
              ListTile(contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('In 5 minutes'),
                onTap: () => Navigator.pop(sheetContext, const Duration(minutes: 5))),
              ListTile(contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('In 15 minutes'),
                onTap: () => Navigator.pop(sheetContext, const Duration(minutes: 15))),
              ListTile(contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('In 1 hour'),
                onTap: () => Navigator.pop(sheetContext, const Duration(hours: 1))),
            ],
          ),
        ),
      ),
    );
    if (reminder == null || !mounted) return;
    await NotificationService.scheduleCallReminder(caller: widget.peer.name, delay: reminder);
    if (!mounted) return;
    _rejectCall();
  }

  Widget _buildIncomingControls() {
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _CallLightAction(
                icon: Icons.chat_bubble_outline_rounded,
                label: 'Message',
                active: false,
                onTap: _openPeerChat,
              ),
              _CallLightAction(
                icon: _speakerRouteChanging
                    ? Icons.hourglass_top_rounded
                    : (_speakerOn
                        ? Icons.volume_up_rounded
                        : Icons.volume_up_outlined),
                label: _speakerRouteChanging ? 'Switching…' : 'Speaker',
                active: _speakerOn,
                disabled: _speakerRouteChanging,
                onTap: _toggleSpeaker,
              ),
              _CallLightAction(
                icon: Icons.schedule_rounded,
                label: 'Remind me',
                active: false,
                onTap: _showReminderOptions,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _IncomingCallSwipeControl(
            accent: primary,
            isVideo: _isVideo,
            busy: _acceptingCall,
            onAnswer: _acceptCall,
            onDecline: _rejectCall,
          ),
        ],
      ),
    );
  }

  Widget _buildCallingControls() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mutedInk = dark ? const Color(0xFFAAA8C6) : const Color(0xFF5D5A85);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _CallLightAction(
            icon: _speakerRouteChanging
                ? Icons.hourglass_top_rounded
                : (_speakerOn ? Icons.volume_up_rounded : Icons.volume_up_outlined),
            label: _speakerRouteChanging ? 'Switching…' : 'Speaker',
            active: _speakerOn,
            disabled: _speakerRouteChanging,
            onTap: _toggleSpeaker),
          _CallLightAction(
            icon: Icons.videocam_outlined, label: 'Video',
            active: _videoUpgradeQueued || _isVideo, onTap: _handleVideoAction),
          _CallLightAction(
            icon: _muted ? Icons.mic_off_rounded : Icons.mic_off_outlined,
            label: 'Mute', active: _muted, onTap: _toggleMute),
        ]),
        if (_state == CallState.connected) ...[
          const SizedBox(height: 17),
          OutlinedButton.icon(
            onPressed: _groupTransitioning ? null : _promoteToGroupCall,
            icon: _groupTransitioning
                ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.person_add_alt_1_rounded, size: 18),
            label: Text(_groupTransitioning ? 'Preparing invite…' : 'Add people'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.primary,
              side: BorderSide(color: Theme.of(context).colorScheme.primary.withValues(alpha: .35)),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
              shape: const StadiumBorder(),
            ),
          ),
        ],
        const SizedBox(height: 23),
        Column(mainAxisSize: MainAxisSize.min, children: [
          _CallButton(icon: Icons.call_end_rounded, label: 'End',
            color: const Color(0xFFEF343A), onTap: _endCall),
          const SizedBox(height: 8),
          Text('End', style: TextStyle(color: mutedInk,
            fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
      ]),
    );
  }

  Widget _buildConnectedControls() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        children: [
          if (_audioRoutes.any((route) => route['kind'] == 'bluetooth')) ...[
            _buildAudioRouteSelector(),
            const SizedBox(height: 20),
          ],
          // ── Toggle buttons row ──────────────────────────────────
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _ToggleButton(
                icon: _muted
                    ? Icons.mic_off_rounded
                    : Icons.mic_rounded,
                label: _muted ? 'Unmute' : 'Mute',
                active: _muted,
                onTap: _toggleMute,
              ),
              _ToggleButton(
                icon: _speakerOn
                    ? Icons.volume_up_rounded
                    : Icons.volume_off_rounded,
                label: 'Speaker',
                active: _speakerOn,
                onTap: _toggleSpeaker,
              ),
              _ToggleButton(
                icon: _isScreenSharingLocal ? Icons.stop_screen_share_rounded : Icons.screen_share_rounded,
                label: _isScreenSharingLocal ? 'Stop share' : 'Share screen',
                active: _isScreenSharingLocal,
                onTap: _toggleScreenShare,
              ),
              if (_isVideo)
                _ToggleButton(
                  icon: _cameraOff
                      ? Icons.videocam_off_rounded
                      : Icons.videocam_rounded,
                  label: _cameraOff ? 'Cam off' : 'Camera',
                  active: _cameraOff,
                  onTap: () {
                    HapticService.vibrate(NovynHapticType.selection, category: HapticCategory.calls);
                    setState(() => _cameraOff = !_cameraOff);
                    _webrtc.toggleCamera(_cameraOff);
                  },
                )
              else
                _ToggleButton(
                  icon: Icons.videocam_rounded,
                  label: 'Video',
                  active: false,
                  onTap: _requestVideoUpgrade,
                ),
            ],
          ),

          const SizedBox(height: 36),

          // ── End call button ─────────────────────────────────────
          _CallButton(
            icon: Icons.call_end_rounded,
            label: 'End Call',
            color: const Color(0xFFEF4444),
            onTap: _endCall,
          ),
        ],
      ),
    );
  }

  Widget _buildAudioRouteSelector() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xFF1E1B49);
    final routes = _audioRoutes.where((route) => route['kind'] == 'bluetooth').toList();
    if (routes.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: dark ? Colors.white.withValues(alpha: .08) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: dark ? Colors.white.withValues(alpha: .12) :
          const Color(0xFFDDD8FF)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: routes.map((route) {
        final id = route['id']?.toString() ?? '';
        final name = route['name']?.toString() ?? 'Audio';
        final selected = route['selected'] == true || id == _activeAudioRoute;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: selected ? null : () => _selectAudioRoute(id),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: selected
                    ? (dark ? Colors.white.withValues(alpha: .18) : const Color(0xFFEFEAFF))
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.bluetooth_audio_rounded,
                  color: selected ? Theme.of(context).colorScheme.primary : ink, size: 17),
                const SizedBox(width: 6),
                Text(name, style: TextStyle(color: ink, fontSize: 11,
                  fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        );
      }).toList()),
    );
  }

  String _statusText(int secs) {
    switch (_state) {
      case CallState.calling:
        return widget.isIncoming ? 'Incoming call...' : 'Calling...';
      case CallState.connected:
        return _formatDuration(secs);
      case CallState.ended:
        return 'Call ended';
    }
  }

  String _formatDuration(int s) {
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }
}

// ── Big call button ────────────────────────────────────────────────────────
class _CallButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _CallButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: .30),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Icon(icon, color: Colors.white, size: 32),
          ),
        ),
      ),
    );
  }
}

// ── Video control button (small, for video call overlay) ──────────────────
class _VideoControlBtn extends StatelessWidget {
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  const _VideoControlBtn({
    required this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: active
              ? Colors.white.withValues(alpha: 0.9)
              : Colors.white.withValues(alpha: 0.15),
          shape: BoxShape.circle,
        ),
        child: Icon(icon,
            color: active ? const Color(0xFF1A1D2E) : Colors.white, size: 24),
      ),
    );
  }
}

// ── Big call button ────────────────────────────────────────────────────────
class _CallLightHeaderButton extends StatelessWidget {
  final IconData icon;
  final Color foreground;
  final Color background;
  final Color border;
  final VoidCallback onTap;

  const _CallLightHeaderButton({
    required this.icon,
    required this.foreground,
    required this.background,
    required this.border,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: background,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: border.withValues(alpha: .75)),
          boxShadow: [BoxShadow(
            color: const Color(0xFF4B3D9A).withValues(alpha: .07),
            blurRadius: 16, offset: const Offset(0, 5))],
        ),
        child: Icon(icon, color: foreground, size: 26),
      ),
    ),
  );
}

class _CallLightAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final bool disabled;

  const _CallLightAction({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.disabled = false,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final surface = dark ? const Color(0xFF22213A) : Colors.white;
    final foreground = active ? primary : (dark ? Colors.white : const Color(0xFF1E1B49));
    final labelColor = dark ? const Color(0xFFAAA8C6) : const Color(0xFF5D5A85);
    return SizedBox(
      width: 86,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Material(
          color: active ? primary.withValues(alpha: dark ? .23 : .12) : surface,
          shape: const CircleBorder(),
          elevation: dark ? 0 : 2,
          shadowColor: const Color(0xFF4B3D9A).withValues(alpha: .10),
          child: Opacity(
            opacity: disabled ? .5 : 1,
            child: InkWell(
              onTap: disabled ? null : onTap,
              customBorder: const CircleBorder(),
              child: SizedBox(width: 64, height: 64,
                child: Icon(icon, color: foreground, size: 28)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: labelColor, fontSize: 12.5,
            fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _CallLightPillAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _CallLightPillAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final surface = dark ? const Color(0xFF22213A) : Colors.white;
    final foreground = dark ? Colors.white : const Color(0xFF1E1B49);
    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(28),
      elevation: dark ? 0 : 2,
      shadowColor: const Color(0xFF4B3D9A).withValues(alpha: .10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(28),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: dark ? const Color(0xFF39345F) :
              const Color(0xFFDDD8FF)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: primary, size: 18),
            const SizedBox(width: 8),
            Text(label, style: TextStyle(color: foreground,
              fontSize: 13, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

class _IncomingCallSwipeControl extends StatefulWidget {
  const _IncomingCallSwipeControl({
    required this.accent,
    required this.isVideo,
    required this.busy,
    required this.onAnswer,
    required this.onDecline,
  });

  final Color accent;
  final bool isVideo;
  final bool busy;
  final VoidCallback onAnswer;
  final VoidCallback onDecline;

  @override
  State<_IncomingCallSwipeControl> createState() =>
      _IncomingCallSwipeControlState();
}

class _IncomingCallSwipeControlState
    extends State<_IncomingCallSwipeControl> {
  double _dragOffset = 0;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const decline = Color(0xFFEF343A);
    const answer = Color(0xFF16A34A);
    final muted = dark ? const Color(0xFFAAA8C6) : const Color(0xFF6B6793);

    Widget endpoint({
      required IconData icon,
      required String label,
      required Color color,
      required VoidCallback onTap,
    }) {
      return SizedBox(
        width: 62,
        child: Opacity(
          opacity: widget.busy ? .45 : 1,
          child: Semantics(
            button: true,
            enabled: !widget.busy,
            label: label,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: widget.busy ? null : onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: dark ? .20 : .12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: color, size: 21),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        color: muted,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 9),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF22213A) : Colors.white,
        borderRadius: BorderRadius.circular(25),
        border: Border.all(
          color: dark ? const Color(0xFF39345F) : const Color(0xFFE4E0FB),
        ),
        boxShadow: [
          if (!dark)
            BoxShadow(
              color: const Color(0xFF3B2A8A).withValues(alpha: .07),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.busy
                ? 'Connecting…'
                : 'Swipe left to decline · right to answer',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: muted,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 7),
          SizedBox(
            height: 62,
            child: Row(
              children: [
                endpoint(
                  icon: Icons.call_end_rounded,
                  label: 'Decline',
                  color: decline,
                  onTap: widget.onDecline,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final maxOffset = ((constraints.maxWidth - 56) / 2)
                          .clamp(0.0, 112.0)
                          .toDouble();
                      final progress = maxOffset == 0
                          ? 0.0
                          : (_dragOffset / maxOffset).clamp(-1.0, 1.0);
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragStart: widget.busy
                            ? null
                            : (_) => setState(() => _dragging = true),
                        onHorizontalDragUpdate: widget.busy
                            ? null
                            : (details) {
                                setState(() {
                                  _dragOffset = (_dragOffset + details.delta.dx)
                                      .clamp(-maxOffset, maxOffset)
                                      .toDouble();
                                });
                              },
                        onHorizontalDragEnd: widget.busy
                            ? null
                            : (_) {
                                final threshold = maxOffset * .64;
                                final answerCall = _dragOffset >= threshold &&
                                    maxOffset > 0;
                                final declineCall = _dragOffset <= -threshold &&
                                    maxOffset > 0;
                                setState(() {
                                  _dragOffset = 0;
                                  _dragging = false;
                                });
                                if (answerCall) {
                                  widget.onAnswer();
                                } else if (declineCall) {
                                  widget.onDecline();
                                }
                              },
                        onHorizontalDragCancel: () {
                          if (!mounted) return;
                          setState(() {
                            _dragOffset = 0;
                            _dragging = false;
                          });
                        },
                        child: Container(
                          height: 54,
                          decoration: BoxDecoration(
                            color: widget.accent.withValues(
                              alpha: dark ? .16 : .08,
                            ),
                            borderRadius: BorderRadius.circular(30),
                            border: Border.all(
                              color: widget.accent.withValues(alpha: .20),
                            ),
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned.fill(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Icon(
                                        Icons.chevron_left_rounded,
                                        color: decline.withValues(alpha: .75),
                                        size: 22,
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: answer.withValues(alpha: .75),
                                        size: 22,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              AnimatedAlign(
                                alignment: Alignment(progress, 0),
                                duration: Duration(
                                  milliseconds: _dragging ? 0 : 190,
                                ),
                                curve: Curves.easeOutBack,
                                child: Container(
                                  width: 50,
                                  height: 50,
                                  decoration: BoxDecoration(
                                    color: Color.lerp(
                                      widget.accent,
                                      _dragOffset < 0 ? decline : answer,
                                      progress.abs() * .58,
                                    ),
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: widget.accent.withValues(
                                          alpha: .22,
                                        ),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    widget.isVideo
                                        ? Icons.videocam_rounded
                                        : Icons.call_rounded,
                                    color: Colors.white,
                                    size: 23,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 5),
                endpoint(
                  icon: widget.isVideo
                      ? Icons.videocam_rounded
                      : Icons.call_rounded,
                  label: 'Answer',
                  color: answer,
                  onTap: widget.onAnswer,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Toggle button ──────────────────────────────────────────────────────────
class _ToggleButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final bool disabled;

  const _ToggleButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.disabled = false,
  });

  @override
  Widget build(BuildContext context) {
    final background = active
        ? Colors.white.withValues(alpha: 0.92)
        : Colors.white.withValues(alpha: 0.1);
    final foreground = active ? const Color(0xFF1A1D2E) : Colors.white;
    return Opacity(
      opacity: disabled ? 0.35 : 1.0,
      child: Tooltip(
        message: label,
        child: Semantics(
          button: true,
          enabled: !disabled,
          label: label,
          child: GestureDetector(
            onTap: disabled ? null : onTap,
            child: Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: background,
                shape: BoxShape.circle,
                border: Border.all(
                  color: active
                      ? Colors.transparent
                      : Colors.white.withValues(alpha: 0.15),
                  width: 1,
                ),
              ),
              child: Icon(icon, color: foreground, size: 26),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Live call network indicator ─────────────────────────────────────────────
class _CallNetworkIndicator extends StatelessWidget {
  final WebRTCService webrtc;

  const _CallNetworkIndicator({required this.webrtc});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: webrtc,
      builder: (context, _) {
        final quality = webrtc.networkQuality;
        final level = quality == 'excellent' ? 3 : quality == 'good' ? 2 : 1;
        final color = quality == 'excellent'
            ? const Color(0xFF22C55E)
            : quality == 'good'
                ? const Color(0xFFFBBF24)
                : const Color(0xFFEF4444);
        final label = quality == 'excellent'
            ? 'Excellent connection'
            : quality == 'good'
                ? 'Good connection'
                : 'Poor connection';

        return Tooltip(
          message: label,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List<Widget>.generate(3, (index) {
                final active = index < level;
                return Container(
                  width: 4,
                  height: 8 + (index * 4),
                  margin: EdgeInsets.only(left: index == 0 ? 0 : 3),
                  decoration: BoxDecoration(
                    color: active ? color : Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(4),
                  ),
                );
              }),
            ),
          ),
        );
      },
    );
  }
}


class _PipAction extends StatelessWidget {
  const _PipAction({
    required this.icon,
    required this.onTap,
    this.color = Colors.white,
    this.size = 34,
  });
  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: 0.58),
        shape: const CircleBorder(),
        child: IconButton(
          visualDensity: VisualDensity.compact,
          constraints: BoxConstraints.tightFor(width: size, height: size),
          icon: Icon(icon, color: color, size: size * 0.56),
          onPressed: onTap,
        ),
      );
}

class _CallMiniWindow extends StatefulWidget {
  const _CallMiniWindow({
    required this.peer,
    required this.isVideo,
    required this.webrtc,
    required this.seconds,
    required this.state,
    required this.reconnecting,
    required this.muted,
    required this.speakerOn,
    required this.cameraOff,
    required this.onExpand,
    required this.onEnd,
    required this.onToggleMute,
    required this.onToggleSpeaker,
    required this.onToggleCamera,
  });

  final UserModel peer;
  final bool isVideo;
  final WebRTCService webrtc;
  final ValueListenable<int> seconds;
  final CallState state;
  final bool reconnecting;
  final bool muted;
  final bool speakerOn;
  final bool cameraOff;
  final VoidCallback onExpand;
  final VoidCallback onEnd;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleSpeaker;
  final VoidCallback onToggleCamera;

  @override
  State<_CallMiniWindow> createState() => _CallMiniWindowState();
}

class _CallMiniWindowState extends State<_CallMiniWindow> {
  final ValueNotifier<Offset?> _position = ValueNotifier<Offset?>(null);
  String _style = 'top_banner';
  String? _positionedForStyle;

  static const _green = Color(0xFF168A61);
  static const _softGreen = Color(0xFFE8F6EF);
  static const _coral = Color(0xFFE94F5D);
  static const _text = Color(0xFF29263A);
  static const _muted = Color(0xFF756F82);
  static const _paper = Color(0xFFF8F7FC);
  static const _border = Color(0xFFE6E2EF);
  static const _controlSurface = Color(0xFFEDEAF4);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _style = context.watch<SettingsService>().callMiniStyle;
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final screenWidth = constraints.maxWidth;
        final width = switch (_style) {
          'top_banner' => screenWidth,
          'floating_avatar' => 104.0,
          'compact_pill' => 306.0.clamp(1.0, screenWidth - 20).toDouble(),
          'bottom_bar' => 380.0.clamp(1.0, screenWidth - 24).toDouble(),
          'video_card' => 158.0.clamp(1.0, screenWidth - 20).toDouble(),
          _ => 264.0.clamp(1.0, screenWidth - 12).toDouble(),
        };
        final height = switch (_style) {
          'top_banner' => 58.0,
          'floating_avatar' => 132.0,
          'compact_pill' => 76.0,
          'bottom_bar' => 92.0,
          'video_card' => 224.0,
          _ => 78.0,
        };
        final radius = switch (_style) {
          'top_banner' => 0.0,
          'floating_avatar' => 52.0,
          'compact_pill' => 40.0,
          'bottom_bar' => 36.0,
          'video_card' => 25.0,
          _ => 39.0,
        };
        final maxX = (constraints.maxWidth - width - 10)
            .clamp(0.0, double.infinity)
            .toDouble();
        final maxY = (constraints.maxHeight - height - 20)
            .clamp(0.0, double.infinity)
            .toDouble();
        final minX = _style == 'top_banner' ? 0.0 : 6.0.clamp(0.0, maxX);
        final minY = 6.0.clamp(0.0, maxY);

        if (_positionedForStyle != _style) {
          _position.value = switch (_style) {
            'top_banner' => Offset(0, MediaQuery.paddingOf(context).top + 4),
            'floating_avatar' => Offset(
                maxX,
                (constraints.maxHeight * .38).clamp(minY, maxY).toDouble(),
              ),
            'edge_chip' => Offset(0, maxY),
            _ => Offset(maxX, maxY),
          };
          _positionedForStyle = _style;
        }
        _position.value ??= Offset(maxX, maxY);

        final miniContent = SizedBox(
          width: width,
          height: height,
          child: ListenableBuilder(
            listenable: widget.webrtc,
            builder: (context, _) => switch (_style) {
              'top_banner' => _buildTopBanner(),
              'floating_avatar' => _buildFloatingAvatar(),
              'compact_pill' => _buildCompactPill(),
              'bottom_bar' => _buildBottomBar(),
              'video_card' => _buildVideoCard(),
              _ => _buildEdgeChip(),
            },
          ),
        );

        // Keep the expensive call/video subtree stable while dragging. Only
        // the Positioned wrapper listens to pointer movement.
        final miniCard = Material(
          color: Colors.transparent,
          elevation: _style == 'top_banner' ? 8 : 18,
          borderRadius: BorderRadius.circular(radius),
          child: InkWell(
            onTap: widget.onExpand,
            borderRadius: BorderRadius.circular(radius),
            child: miniContent,
          ),
        );

        return Stack(
          children: [
            ValueListenableBuilder<Offset?>(
              valueListenable: _position,
              child: miniCard,
              builder: (context, currentPosition, child) {
                final raw = currentPosition ?? Offset(maxX, maxY);
                final position = Offset(
                  raw.dx.clamp(minX, maxX).toDouble(),
                  raw.dy.clamp(minY, maxY).toDouble(),
                );
                return Positioned(
                  left: position.dx,
                  top: position.dy,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (details) {
                      final current = _position.value ?? position;
                      _position.value = Offset(
                        (current.dx + details.delta.dx)
                            .clamp(minX, maxX)
                            .toDouble(),
                        (current.dy + details.delta.dy)
                            .clamp(minY, maxY)
                            .toDouble(),
                      );
                    },
                    child: child!,
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildTopBanner() => Material(
        color: _softGreen,
        child: InkWell(
          onTap: widget.onExpand,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                const Icon(Icons.call_rounded, color: _green, size: 25),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Tap to return to call',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _text,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _timerText(color: _text, size: 15, bold: true),
                const SizedBox(width: 8),
                Icon(
                  widget.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                  color: _muted,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      );

  Widget _buildFloatingAvatar() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: _paper,
              shape: const CircleBorder(),
              elevation: 8,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: widget.onExpand,
                child: Container(
                  width: 82,
                  height: 82,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: _green, width: 3),
                  ),
                  child: _avatar(64),
                ),
              ),
            ),
            const SizedBox(height: 5),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: _paper,
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.circle, color: _green, size: 7),
                const SizedBox(width: 5),
                _timerText(color: _text, size: 12),
              ]),
            ),
          ],
        ),
      );

  Widget _buildCompactPill() => Material(
        color: _paper,
        borderRadius: BorderRadius.circular(40),
        child: InkWell(
          onTap: widget.onExpand,
          borderRadius: BorderRadius.circular(40),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(40),
              border: Border.all(color: _border),
            ),
            padding: const EdgeInsets.fromLTRB(11, 9, 10, 9),
            child: Row(
              children: [
                _avatar(42),
                const SizedBox(width: 11),
                Expanded(child: _waveform()),
                const SizedBox(width: 9),
                _timerText(color: _text, size: 14),
                const SizedBox(width: 12),
                _callAction(
                  Icons.call_end_rounded,
                  widget.onEnd,
                  size: 47,
                  background: _coral,
                ),
              ],
            ),
          ),
        ),
      );

  Widget _buildBottomBar() => Material(
        color: _paper,
        borderRadius: BorderRadius.circular(35),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(35),
            border: Border.all(color: _border),
          ),
          padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
          child: Row(
            children: [
              _avatar(66),
              const SizedBox(width: 13),
              Expanded(
                child: InkWell(
                  onTap: widget.onExpand,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.peer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _text,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(children: [
                        Text(
                          widget.state == CallState.connected
                              ? 'On call · '
                              : 'Calling · ',
                          style: const TextStyle(
                            color: _green,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        _timerText(
                          color: _green,
                          size: 13,
                          isStateful: false,
                        ),
                      ]),
                    ],
                  ),
                ),
              ),
              _callAction(
                widget.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                widget.onToggleMute,
                size: 52,
                background: _controlSurface,
                foreground: _text,
              ),
              const SizedBox(width: 11),
              _callAction(
                Icons.call_end_rounded,
                widget.onEnd,
                size: 58,
                background: _coral,
              ),
            ],
          ),
        ),
      );

  Widget _buildVideoCard() => Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(25),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(25),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.isVideo && widget.webrtc.remoteStream != null)
                RTCVideoView(
                  widget.webrtc.remoteRenderer,
                  objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                )
              else
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF62564B), Color(0xFFD48664)],
                    ),
                  ),
                ),
              Positioned(
                top: 11,
                left: 11,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: _paper,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: _timerText(color: _text, size: 13, bold: true),
                ),
              ),
              Center(child: _avatar(72)),
              Positioned(
                bottom: 12,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _callAction(
                      widget.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                      widget.onToggleMute,
                      size: 43,
                      background: _paper.withValues(alpha: .94),
                      foreground: _text,
                    ),
                    const SizedBox(width: 12),
                    _callAction(
                      Icons.call_end_rounded,
                      widget.onEnd,
                      size: 48,
                      background: _coral,
                    ),
                    if (widget.isVideo) ...[
                      const SizedBox(width: 12),
                      _callAction(
                        widget.cameraOff
                            ? Icons.videocam_off_rounded
                            : Icons.videocam_rounded,
                        widget.onToggleCamera,
                        size: 43,
                        background: _paper.withValues(alpha: .94),
                        foreground: _text,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  Widget _buildEdgeChip() => Material(
        color: _paper,
        borderRadius: BorderRadius.circular(39),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(39),
            border: Border.all(color: _border),
          ),
          padding: const EdgeInsets.fromLTRB(8, 8, 9, 8),
          child: Row(
            children: [
              _avatar(58),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: widget.onExpand,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.peer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _text,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      _timerText(color: _green, size: 13),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 7),
              _callAction(
                Icons.call_end_rounded,
                widget.onEnd,
                size: 49,
                background: _coral,
              ),
            ],
          ),
        ),
      );

  Widget _avatar(double size) => UserAvatar(
        name: widget.peer.name,
        photoUrl: widget.peer.photoUrl,
        radius: size / 2,
      );

  Widget _waveform() => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final height in const [13.0, 22.0, 31.0, 20.0, 12.0])
            Container(
              width: 4,
              height: height,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: _green,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
        ],
      );

  Widget _timerText({
    required Color color,
    required double size,
    bool bold = false,
    bool isStateful = true,
  }) {
    final textStyle = TextStyle(
      color: color,
      fontSize: size,
      fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
    );
    if (!isStateful) {
      return ValueListenableBuilder<int>(
        valueListenable: widget.seconds,
        builder: (_, seconds, __) => Text(
          widget.state == CallState.connected
              ? (widget.reconnecting ? 'Reconnecting…' : _format(seconds))
              : '00:00',
          style: textStyle,
        ),
      );
    }
    return ValueListenableBuilder<int>(
      valueListenable: widget.seconds,
      builder: (_, seconds, __) => Text(
        widget.state == CallState.connected
            ? (widget.reconnecting ? 'Reconnecting…' : _format(seconds))
            : 'Calling…',
        maxLines: 1,
        style: textStyle,
      ),
    );
  }

  Widget _callAction(
    IconData icon,
    VoidCallback onTap, {
    required double size,
    required Color background,
    Color foreground = Colors.white,
  }) =>
      Material(
        color: background,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, color: foreground, size: size * .48),
          ),
        ),
      );

  String _format(int seconds) {
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    final h = seconds ~/ 3600;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    final hh = h.toString().padLeft(2, '0');
    return h > 0 ? hh + ':' + mm + ':' + ss : mm + ':' + ss;
  }
}


class _CallGlassButton extends StatelessWidget {
  const _CallGlassButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withValues(alpha: .12),
    shape: const CircleBorder(),
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: SizedBox(width: 42, height: 42, child: Icon(icon, color: Colors.white, size: 24)),
    ),
  );
}

class _CallTrayActionTile extends StatelessWidget {
  const _CallTrayActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.disabled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? .42 : 1,
      child: Material(
        color: active ? const Color(0xFF514A78) : const Color(0x3DFFFFFF),
        borderRadius: BorderRadius.circular(23),
        child: InkWell(
          borderRadius: BorderRadius.circular(23),
          onTap: disabled ? null : onTap,
          child: SizedBox(
            height: 80,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: Colors.white, size: 24),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CallDockButton extends StatelessWidget {
  const _CallDockButton({
    required this.icon,
    required this.onTap,
    this.active = false,
    this.danger = false,
    this.disabled = false,
  });
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final bool danger;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final background = danger
        ? const Color(0xFFE72F3D)
        : active
            ? Colors.white
            : Colors.white.withValues(alpha: .13);
    final foreground = danger
        ? Colors.white
        : active
            ? const Color(0xFF24243A)
            : Colors.white;
    return Opacity(
      opacity: disabled ? .45 : 1,
      child: Material(
        color: background,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: disabled ? null : onTap,
          child: SizedBox(
            width: 50,
            height: 50,
            child: Icon(icon, color: foreground, size: 24),
          ),
        ),
      ),
    );
  }
}
