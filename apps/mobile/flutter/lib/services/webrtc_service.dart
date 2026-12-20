import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'socket_service.dart';
import 'api_service.dart';
import 'rtc_ice_configuration.dart';

class WebRTCService extends ChangeNotifier {
  static bool _screenShareBackgroundInitialized = false;
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  final Map<String, MediaStream> _remoteStreamsById = <String, MediaStream>{};

  final RTCVideoRenderer localRenderer  = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteScreenRenderer = RTCVideoRenderer();
  final RTCVideoRenderer localScreenRenderer = RTCVideoRenderer();
  MediaStream? _screenStream;
  RTCRtpSender? _screenSender;
  bool _screenReplacedVideoTrack = false;
  String? _remoteScreenStreamId;
  bool _remoteScreenShareReplacesVideoTrack = false;
  bool get isScreenSharing => _screenStream != null;
  void Function(String? streamId)? onRemoteScreenShareChanged;
  ValueChanged<bool>? onLocalScreenShareChanged;

  bool _isInitialized = false;
  bool _disposing = false;
  bool _remoteDescriptionSet = false;
  bool _isGroupCall = false;
  bool _ownsLocalStream = true;
  bool _ownsScreenStream = true;
  bool _isOfferer = false;
  Timer? _iceRestartTimer;
  Timer? _qualityTimer;
  bool _qualitySampleInFlight = false;
  int _poorQualitySamples = 0;
  int _healthyQualitySamples = 0;
  bool _autoAudioOnly = false;
  RTCRtpSender? _videoSender;
  MediaStreamTrack? _videoTrack;
  bool _usingFrontCamera = true;
  int _iceRestartAttempts = 0;
  SocketService? _activeSocket;
  String? _activePeerId;
  String? _activeCallId;
  VoidCallback? onNetworkRecovered;
  ValueChanged<bool>? onAutomaticVideoFallback;
  bool get isAutoAudioOnly => _autoAudioOnly;
  bool get hasPeerConnection => _peerConnection != null;
  final List<RTCIceCandidate> _pendingIceCandidates = <RTCIceCandidate>[];
  bool get isInitialized => _isInitialized;

  MediaStream? get localStream  => _localStream;
  MediaStream? get remoteStream => _remoteStream;
  bool get hasRemoteVideo =>
      _remoteStream?.getVideoTracks().isNotEmpty ?? false;
  MediaStream? get localScreenStream => _screenStream;

  // Connection state tracking
  RTCPeerConnectionState _connectionState = RTCPeerConnectionState.RTCPeerConnectionStateNew;
  RTCPeerConnectionState get connectionState => _connectionState;
  RTCIceConnectionState _iceConnectionState =
      RTCIceConnectionState.RTCIceConnectionStateNew;
  RTCIceConnectionState get iceConnectionState => _iceConnectionState;

  // Network quality indicator
  String _networkQuality = 'good'; // excellent, good, poor
  String get networkQuality => _networkQuality;

  // Local fallback remains available when the backend or network is unavailable.
  // Production TURN credentials are fetched from the authenticated backend endpoint.
  static const List<Map<String, dynamic>> _fallbackIceServers = [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {
      'urls': 'turn:openrelay.metered.ca:80',
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
    {
      'urls': 'turn:openrelay.metered.ca:443',
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
    {
      'urls': 'turn:openrelay.metered.ca:443?transport=tcp',
      'username': 'openrelayproject',
      'credential': 'openrelayproject',
    },
  ];

  // ── Initialize renderers ─────────────────────────────────────────────────
  Future<void> init() async {
    if (_disposing || _isInitialized) return;
    await localRenderer.initialize();
    if (_disposing) return;
    await remoteRenderer.initialize();
    if (_disposing) return;
    await remoteScreenRenderer.initialize();
    if (_disposing) return;
    await localScreenRenderer.initialize();
    if (_disposing) return;
    _isInitialized = true;
    notifyListeners();
  }

  // ── Start local media stream ─────────────────────────────────────────────
  Future<void> startLocalStream({
    bool video = true,
    bool groupCall = false,
  }) async {
    if (_disposing) throw StateError('Call media has already been released.');
    final width = groupCall ? 640 : 1280;
    final height = groupCall ? 360 : 720;
    final frameRate = groupCall ? 20 : 30;
    final constraints = {
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': video
          ? {
              'facingMode': 'user',
              'width': {'ideal': width, 'max': groupCall ? 960 : 1920},
              'height': {'ideal': height, 'max': groupCall ? 540 : 1080},
              'frameRate': {'ideal': frameRate, 'max': frameRate},
            }
          : false,
    };

    final stream = await navigator.mediaDevices.getUserMedia(constraints);
    if (_disposing) {
      for (final track in stream.getTracks()) {
        try {
          track.enabled = false;
          await track.stop();
        } catch (_) {}
      }
      try {
        await stream.dispose();
      } catch (_) {}
      throw StateError('Call ended while microphone access was starting.');
    }
    _localStream = stream;
    localRenderer.srcObject = _localStream;
    _ownsLocalStream = true;
    notifyListeners();
  }

  /// Reuse one captured microphone/camera stream across the peer connections
  /// that form a small group-call mesh. Only the owning service may stop it.
  void attachSharedLocalStream(MediaStream stream) {
    _localStream = stream;
    _ownsLocalStream = false;
    localRenderer.srcObject = stream;
    notifyListeners();
  }

  // ── Create peer connection ───────────────────────────────────────────────
  Future<void> createPeerConnection(
    SocketService socket,
    String peerId,
    bool isOffer, {
    required String callId,
    bool groupCall = false,
  }) async {
    // Peer connection configuration with optimized settings
    final config = {
      'sdpSemantics': 'unified-plan',
      'iceTransportPolicy': 'all', // Use both STUN and TURN
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    };

    _remoteDescriptionSet = false;
    _isOfferer = isOffer;
    _isGroupCall = groupCall;
    _activeSocket = socket;
    _activePeerId = peerId;
    _activeCallId = callId;
    // Fetch current TURN/STUN servers for every new call. The API returns
    // relay credentials only when the mobile session is authenticated.
    final dynamicIcePayload = await ApiService.getRtcIceConfiguration();
    final iceConfiguration = RtcIceConfiguration.resolve(
      dynamicIcePayload,
      fallbackServers: _fallbackIceServers,
    );
    final icePayload = dynamicIcePayload ?? const <String, dynamic>{};
    final usingDynamicIce = icePayload['authenticated'] == true &&
        RtcIceConfiguration.normalizeServers(
          icePayload['iceServers'],
          allowCredentials: true,
        ).isNotEmpty;
    debugPrint(usingDynamicIce
        ? '[NovynWebRTC] Using authenticated backend ICE configuration.'
        : '[NovynWebRTC] Using local ICE fallback configuration.');

    _peerConnection = await createPeerConnectionWithConfig(
      iceConfiguration,
      config,
    );

    // Add local tracks to connection and retain the video sender for adaptive fallback.
    for (final track in _localStream?.getTracks() ?? <MediaStreamTrack>[]) {
      final sender = await _peerConnection!.addTrack(track, _localStream!);
      if (track.kind == 'video') {
        _videoSender = sender;
        _videoTrack = track;
      }
    }

    // Keep camera and screen streams separately. During negotiation the
    // onTrack event can arrive before the screen-share state packet, so retain
    // streams by id and re-route them once that packet identifies the sharer.
    _peerConnection!.onTrack = (event) async {
      // Unified Plan peers may deliver a track without an associated MSID.
      // In that case event.streams is empty; ignoring it leaves the remote
      // renderer unattached and the full-screen view falls back to the avatar.
      MediaStream? stream;
      if (event.streams.isNotEmpty) {
        stream = event.streams.first;
      } else {
        stream = _remoteStream;
        if (stream == null) {
          try {
            stream = await createLocalMediaStream(
              'novyn-remote-${_activeCallId ?? 'call'}',
            );
          } catch (error) {
            debugPrint('[NovynWebRTC] Could not create a stream for a streamless remote track: $error');
            return;
          }
        }
        try {
          final existingTrackIds =
              stream.getTracks().map((track) => track.id).toSet();
          if (!existingTrackIds.contains(event.track.id)) {
            await stream.addTrack(event.track);
          }
        } catch (error) {
          debugPrint('[NovynWebRTC] Could not attach a streamless remote track: $error');
          return;
        }
      }

      if (_disposing || _peerConnection == null) return;
      _remoteStreamsById[stream.id] = stream;
      final isScreenStream = stream.id == _remoteScreenStreamId ||
          _remoteScreenStreamId == '__remote_screen_share__';
      if (isScreenStream) {
        remoteScreenRenderer.srcObject = stream;
        if (_remoteScreenShareReplacesVideoTrack) {
          _remoteStream = stream;
          remoteRenderer.srcObject = stream;
        }
      } else {
        _remoteStream = stream;
        remoteRenderer.srcObject = stream;
      }
      notifyListeners();
    };

    // Send ICE candidates to peer via socket
    _peerConnection!.onIceCandidate = (candidate) {
      _sendCallSignal(socket, peerId, callId, {
        'type': 'candidate',
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      });
    };

    _peerConnection!.onConnectionState = (state) {
      _connectionState = state;
      notifyListeners();
    };

    _peerConnection!.onIceConnectionState = (state) {
      _iceConnectionState = state;
      // Monitor connection quality
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        final wasRecovering = _networkQuality == 'poor' || _iceRestartAttempts > 0;
        _networkQuality = 'good';
        _startNetworkQualitySampling();
        _iceRestartAttempts = 0;
        _iceRestartTimer?.cancel();
        if (wasRecovering) onNetworkRecovered?.call();
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateChecking) {
        _networkQuality = 'good';
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
                 state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _qualityTimer?.cancel();
        _networkQuality = 'poor';
        _scheduleIceRestart();
      }
      notifyListeners();
    };

    if (isOffer) {
      await _createAndSendOffer(socket, peerId, callId);
    }
  }

  void _startNetworkQualitySampling() {
    _qualityTimer?.cancel();
    _sampleNetworkQuality();
    _qualityTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _sampleNetworkQuality(),
    );
  }

  double? _statsNumber(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  Future<void> _sampleNetworkQuality() async {
    final connection = _peerConnection;
    if (connection == null || _qualitySampleInFlight) return;
    _qualitySampleInFlight = true;
    try {
      final reports = await connection.getStats();
      Map<dynamic, dynamic>? selectedPair;
      double? remotePacketLoss;
      for (final report in reports) {
        final values = report.values;
        if (report.type == 'candidate-pair' && values['state'] == 'succeeded') {
          final selected = values['selected'] == true || values['nominated'] == true;
          if (selected || selectedPair == null) selectedPair = values;
        }
        if (report.type == 'remote-inbound-rtp' && values['kind'] == 'video') {
          final lost = _statsNumber(values['packetsLost']);
          final received = _statsNumber(values['packetsReceived']);
          if (lost != null && received != null && lost + received > 0) {
            remotePacketLoss = (lost / (lost + received)).clamp(0.0, 1.0);
          }
        }
      }

      final rtt = _statsNumber(selectedPair?['currentRoundTripTime']);
      final bitrate = _statsNumber(selectedPair?['availableOutgoingBitrate']);
      final hasMeasurements = rtt != null || remotePacketLoss != null || bitrate != null;
      final severe = (rtt != null && rtt >= 0.65) ||
          (remotePacketLoss != null && remotePacketLoss >= 0.12) ||
          (bitrate != null && bitrate < 120000);
      final poor = (rtt != null && rtt >= 0.40) ||
          (remotePacketLoss != null && remotePacketLoss >= 0.06) ||
          (bitrate != null && bitrate < 300000);
      final healthy = hasMeasurements &&
          (rtt == null || rtt < 0.22) &&
          (remotePacketLoss == null || remotePacketLoss < 0.025) &&
          (bitrate == null || bitrate >= 700000);

      if (severe) {
        _poorQualitySamples++;
        _healthyQualitySamples = 0;
        _networkQuality = 'poor';
        await _applyAdaptiveVideoConstraints('poor');
        if (_poorQualitySamples >= 2) await _setAutomaticAudioOnly(true);
      } else if (poor) {
        _poorQualitySamples++;
        _healthyQualitySamples = 0;
        _networkQuality = 'poor';
        await _applyAdaptiveVideoConstraints('poor');
      } else if (healthy) {
        _healthyQualitySamples++;
        _poorQualitySamples = 0;
        _networkQuality = 'excellent';
        await _applyAdaptiveVideoConstraints('excellent');
        if (_autoAudioOnly && _healthyQualitySamples >= 3) {
          await _setAutomaticAudioOnly(false);
        }
      } else {
        _poorQualitySamples = 0;
        _healthyQualitySamples = 0;
        _networkQuality = 'good';
        await _applyAdaptiveVideoConstraints('good');
      }
      notifyListeners();
    } catch (error) {
      debugPrint('[NovynWebRTC] Adaptive quality sample failed: $error');
    } finally {
      _qualitySampleInFlight = false;
    }
  }

  Future<void> _applyAdaptiveVideoConstraints(String quality) async {
    final track = _videoTrack;
    if (track == null || _autoAudioOnly) return;
    final constraints = quality == 'excellent'
        ? <String, dynamic>{
            'width': {'ideal': 960, 'max': 960},
            'height': {'ideal': 540, 'max': 540},
            'frameRate': {'ideal': 24, 'max': 24},
          }
        : quality == 'poor'
            ? <String, dynamic>{
                'width': {'ideal': 320, 'max': 320},
                'height': {'ideal': 240, 'max': 240},
                'frameRate': {'ideal': 12, 'max': 12},
              }
            : <String, dynamic>{
                'width': {'ideal': 640, 'max': 640},
                'height': {'ideal': 360, 'max': 360},
                'frameRate': {'ideal': 20, 'max': 20},
              };
    try {
      await track.applyConstraints(constraints);
    } catch (error) {
      debugPrint('[NovynWebRTC] Could not apply $quality video constraints: $error');
    }
  }

  Future<void> _setAutomaticAudioOnly(bool enabled) async {
    if (_autoAudioOnly == enabled) return;
    final sender = _videoSender;
    final track = _videoTrack;
    if (sender == null || track == null) return;
    if (_screenReplacedVideoTrack && _screenStream != null) {
      _autoAudioOnly = enabled;
      onAutomaticVideoFallback?.call(enabled);
      notifyListeners();
      return;
    }
    try {
      await sender.replaceTrack(enabled ? null : track);
      _autoAudioOnly = enabled;
      if (enabled) {
        _healthyQualitySamples = 0;
        await track.applyConstraints({
          'width': {'ideal': 160, 'max': 160},
          'height': {'ideal': 120, 'max': 120},
          'frameRate': {'ideal': 5, 'max': 5},
        });
      } else {
        await _applyAdaptiveVideoConstraints('good');
      }
      onAutomaticVideoFallback?.call(enabled);
      notifyListeners();
    } catch (error) {
      debugPrint('[NovynWebRTC] Automatic audio-only transition failed: $error');
    }
  }

  void _scheduleIceRestart() {
    if (!_isOfferer || _iceRestartAttempts >= 3 || _iceRestartTimer?.isActive == true) return;
    final delaySeconds = 2 << _iceRestartAttempts;
    _iceRestartTimer = Timer(Duration(seconds: delaySeconds), () async {
      final connection = _peerConnection;
      final socket = _activeSocket;
      final peerId = _activePeerId;
      final callId = _activeCallId;
      if (connection == null || socket == null || peerId == null || callId == null) return;
      _iceRestartAttempts++;
      try {
        final offer = await connection.createOffer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': true,
          'iceRestart': true,
        });
        await connection.setLocalDescription(offer);
        _sendCallSignal(socket, peerId, callId, {
          'type': 'offer',
          'sdp': offer.sdp,
        });
        if (_networkQuality == 'poor') _scheduleIceRestart();
      } catch (error) {
        debugPrint('[NovynWebRTC] ICE restart attempt $_iceRestartAttempts failed: $error');
        _scheduleIceRestart();
      }
    });
  }

  Future<void> addLocalVideoTrack() async {
    final connection = _peerConnection;
    final stream = _localStream;
    if (connection == null || stream == null) {
      throw StateError('The voice call is not ready for video upgrade.');
    }
    if (stream.getVideoTracks().isNotEmpty) return;
    final cameraStream = await navigator.mediaDevices.getUserMedia({
      'audio': false,
      'video': {
        'facingMode': 'user',
        'width': {'ideal': 640, 'max': 960},
        'height': {'ideal': 480, 'max': 540},
        'frameRate': {'ideal': 20, 'max': 24},
      },
    });
    final tracks = cameraStream.getVideoTracks();
    if (tracks.isEmpty) throw StateError('Camera did not provide a video track.');
    await stream.addTrack(tracks.first);
    _videoTrack = tracks.first;
    _videoSender = await connection.addTrack(tracks.first, stream);
    localRenderer.srcObject = stream;
    notifyListeners();
  }

  Future<void> addVideoTrackAndRenegotiate(
    SocketService socket, String peerId, String callId,
  ) async {
    final connection = _peerConnection;
    final stream = _localStream;
    if (connection == null || stream == null) {
      throw StateError('The voice call is not ready for video upgrade.');
    }
    if (stream.getVideoTracks().isEmpty) {
      final cameraStream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': 'user',
          'width': {'ideal': 640, 'max': 960},
          'height': {'ideal': 480, 'max': 540},
          'frameRate': {'ideal': 20, 'max': 24},
        },
      });
      final tracks = cameraStream.getVideoTracks();
      if (tracks.isEmpty) throw StateError('Camera did not provide a video track.');
      await stream.addTrack(tracks.first);
      _videoTrack = tracks.first;
      _videoSender = await connection.addTrack(tracks.first, stream);
      localRenderer.srcObject = stream;
    }
    final offer = await connection.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': true,
    });
    await connection.setLocalDescription(offer);
    _sendCallSignal(socket, peerId, callId, {
          'type': 'offer',
          'sdp': offer.sdp,
        });
    notifyListeners();
  }

  Future<void> _startScreenShareForegroundExecution() async {
    if (!WebRTC.platformIsAndroid) return;

    // Obtain the one-time MediaProjection consent before starting the
    // mediaProjection foreground service (required by Android 14+).
    final permissionGranted = await Helper.requestCapturePermission();
    if (!permissionGranted) {
      throw StateError('Screen sharing permission was not granted.');
    }

    if (!_screenShareBackgroundInitialized) {
      final initialized = await FlutterBackground.initialize(
        androidConfig: const FlutterBackgroundAndroidConfig(
          notificationTitle: 'Novyn screen sharing',
          notificationText: 'Your screen is being shared during a call.',
          notificationImportance: AndroidNotificationImportance.normal,
          notificationIcon: AndroidResource(
            name: 'novyn_heart_icon',
            defType: 'drawable',
          ),
          shouldRequestBatteryOptimizationsOff: false,
        ),
      );
      if (!initialized) {
        throw StateError('Android could not prepare screen sharing.');
      }
      _screenShareBackgroundInitialized = true;
    }

    if (!FlutterBackground.isBackgroundExecutionEnabled) {
      final enabled = await FlutterBackground.enableBackgroundExecution();
      if (!enabled) {
        throw StateError('Android could not start the screen-sharing service.');
      }
    }
  }

  Future<void> _stopScreenShareForegroundExecution() async {
    if (!WebRTC.platformIsAndroid ||
        !FlutterBackground.isBackgroundExecutionEnabled) {
      return;
    }
    try {
      await FlutterBackground.disableBackgroundExecution();
    } catch (error) {
      debugPrint('[NovynWebRTC] Could not stop screen-share service: $error');
    }
  }

  /// Captures the display once for a group call. Each peer connection then
  /// attaches this same stream with [addSharedScreenStream].
  Future<MediaStream> captureScreenForGroup() async {
    if (_screenStream != null) return _screenStream!;
    await _startScreenShareForegroundExecution();
    try {
      final screen = await navigator.mediaDevices.getDisplayMedia({
        'audio': false,
        'video': {
          'frameRate': {'ideal': 12, 'max': 15},
          'width': {'ideal': 1280, 'max': 1600},
          'height': {'ideal': 720, 'max': 900},
        },
      });
      if (screen.getVideoTracks().isEmpty) {
        await screen.dispose();
        throw StateError('Screen capture did not return a video track.');
      }
      _screenStream = screen;
      _ownsScreenStream = true;
      localScreenRenderer.srcObject = screen;
      notifyListeners();
      return screen;
    } catch (_) {
      await _stopScreenShareForegroundExecution();
      rethrow;
    }
  }

  Future<void> releaseGroupScreenCapture() async {
    final screen = _screenStream;
    _screenStream = null;
    _screenSender = null;
    localScreenRenderer.srcObject = null;
    for (final track in screen?.getTracks() ?? <MediaStreamTrack>[]) {
      track.onEnded = null;
      try { await track.stop(); } catch (_) {}
    }
    try { await screen?.dispose(); } catch (_) {}
    await _stopScreenShareForegroundExecution();
    notifyListeners();
  }

  Future<void> _restoreCameraSender(RTCRtpSender sender) async {
    if (_autoAudioOnly) {
      await sender.replaceTrack(null);
      return;
    }

    final originalTrack = _videoTrack;
    try {
      await sender.replaceTrack(originalTrack);
      return;
    } catch (_) {
      final localStream = _localStream;
      if (localStream == null) rethrow;

      MediaStream? replacementStream;
      MediaStreamTrack? replacementTrack;
      try {
        // Some Android camera capturers invalidate the old camera track when
        // MediaProjection stops. Re-open the camera and replace the sender
        // instead of leaving the screen track attached or silently losing video.
        replacementStream = await navigator.mediaDevices.getUserMedia({
          'audio': false,
          'video': {
            'facingMode': _usingFrontCamera ? 'user' : 'environment',
            'width': {'ideal': 1280, 'max': 1920},
            'height': {'ideal': 720, 'max': 1080},
            'frameRate': {'ideal': 24, 'max': 30},
          },
        });
        replacementTrack = replacementStream.getVideoTracks().firstOrNull;
        if (replacementTrack == null) {
          throw StateError('Camera did not return a video track.');
        }
        replacementTrack.enabled = originalTrack?.enabled ?? true;
        await localStream.addTrack(replacementTrack);
        try {
          await sender.replaceTrack(replacementTrack);
        } catch (_) {
          await localStream.removeTrack(replacementTrack);
          rethrow;
        }
        _videoTrack = replacementTrack;
        localRenderer.srcObject = localStream;
        try { await replacementStream.removeTrack(replacementTrack); } catch (_) {}
        try { await replacementStream.dispose(); } catch (_) {}
        notifyListeners();
      } catch (fallbackError) {
        if (replacementTrack != null) {
          try { await replacementTrack.stop(); } catch (_) {}
          try { await localStream.removeTrack(replacementTrack); } catch (_) {}
        }
        try { await replacementStream?.dispose(); } catch (_) {}
        throw StateError(
          'Could not restore the camera after screen sharing: $fallbackError',
        );
      }
    }
  }

  Future<void> startScreenShare(SocketService socket, String peerId, String callId) async {
    final connection = _peerConnection;
    if (connection == null) throw StateError('Call connection is not ready.');
    if (_screenStream != null) return;

    MediaStream? screen;
    RTCRtpSender? sender;
    await _startScreenShareForegroundExecution();
    try {
      screen = await navigator.mediaDevices.getDisplayMedia({
        'audio': false,
        'video': {
          'frameRate': {'ideal': 12, 'max': 15},
          'width': {'ideal': 1280, 'max': 1600},
          'height': {'ideal': 720, 'max': 900},
        },
      });
      if (_peerConnection != connection) {
        throw StateError('The call ended before screen sharing could start.');
      }

      final track = screen.getVideoTracks().firstOrNull;
      if (track == null) {
        throw StateError('Screen capture did not return a video track.');
      }

      final canReplaceCamera = _videoSender != null && _videoTrack != null;
      if (canReplaceCamera) {
        sender = _videoSender!;
        _screenReplacedVideoTrack = true;
        await sender.replaceTrack(track);
      } else {
        sender = await connection.addTrack(track, screen);
        _screenReplacedVideoTrack = false;
      }
      _screenStream = screen;
      _screenSender = sender;
      localScreenRenderer.srcObject = screen;
      final announcedStreamId = _screenReplacedVideoTrack
          ? (_localStream?.id ?? screen.id)
          : screen.id;
      _remoteScreenStreamId = announcedStreamId;
      if (_isGroupCall) {
        socket.updateGroupCallScreenShare(
          callId,
          announcedStreamId,
          replacesVideoTrack: _screenReplacedVideoTrack,
        );
      } else {
        socket.updateCallScreenShare(
          peerId,
          callId,
          announcedStreamId,
          replacesVideoTrack: _screenReplacedVideoTrack,
        );
      }
      track.onEnded = () {
        unawaited(stopScreenShare(
          socket, peerId, callId, renegotiate: true,
        ).catchError((Object error) {
          debugPrint('[NovynWebRTC] Screen-share stop after system dismissal failed: $error');
        }));
      };

      if (!_screenReplacedVideoTrack) {
        final offer = await connection.createOffer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': true,
        });
        await connection.setLocalDescription(offer);
        _sendCallSignal(socket, peerId, callId, {
          'type': 'offer',
          'sdp': offer.sdp,
        });
      }
      onLocalScreenShareChanged?.call(true);
      notifyListeners();
    } catch (error) {
      if (sender != null) {
        if (_screenReplacedVideoTrack) {
          try {
            await sender.replaceTrack(_autoAudioOnly ? null : _videoTrack);
          } catch (_) {}
        } else {
          try { await connection.removeTrack(sender); } catch (_) {}
        }
      }
      _screenStream = null;
      _screenSender = null;
      _screenReplacedVideoTrack = false;
      _remoteScreenStreamId = null;
      localScreenRenderer.srcObject = null;
      if (_isGroupCall) {
        socket.updateGroupCallScreenShare(callId, null);
      } else {
        socket.updateCallScreenShare(peerId, callId, null);
      }
      for (final track in screen?.getTracks() ?? <MediaStreamTrack>[]) {
        track.onEnded = null;
        try { await track.stop(); } catch (_) {}
      }
      try { await screen?.dispose(); } catch (_) {}
      await _stopScreenShareForegroundExecution();
      onLocalScreenShareChanged?.call(false);
      notifyListeners();
      rethrow;
    }
  }

  Future<void> stopScreenShare(
    SocketService socket, String peerId, String callId, {bool renegotiate = true}
  ) async {
    final screen = _screenStream;
    final sender = _screenSender;
    final replacedCameraTrack = _screenReplacedVideoTrack;
    if (screen == null && sender == null) return;

    // Detach/restore the sender before clearing our handles. If replaceTrack
    // fails, keep the screen stream and sender so the user can retry instead
    // of leaving a live screen track with no way to recover the camera.
    if (sender != null && _peerConnection != null) {
      if (replacedCameraTrack) {
        await _restoreCameraSender(sender);
      } else {
        await _peerConnection!.removeTrack(sender);
      }
    }

    var stopped = false;
    try {
      if (renegotiate && !replacedCameraTrack && _peerConnection != null) {
        final offer = await _peerConnection!.createOffer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': true,
        });
        await _peerConnection!.setLocalDescription(offer);
        _sendCallSignal(socket, peerId, callId, {
          'type': 'offer',
          'sdp': offer.sdp,
        });
      }

      _screenStream = null;
      localScreenRenderer.srcObject = null;
      _screenSender = null;
      _screenReplacedVideoTrack = false;
      _remoteScreenStreamId = null;
      if (_isGroupCall) {
        socket.updateGroupCallScreenShare(callId, null);
      } else {
        socket.updateCallScreenShare(peerId, callId, null);
      }
      stopped = true;
      for (final track in screen?.getTracks() ?? <MediaStreamTrack>[]) {
        track.onEnded = null;
        try { await track.stop(); } catch (_) {}
      }
      try { await screen?.dispose(); } catch (_) {}
    } finally {
      if (stopped) {
        await _stopScreenShareForegroundExecution();
        onLocalScreenShareChanged?.call(false);
      }
      notifyListeners();
    }
  }

  /// Attach an already-captured display stream to this peer connection.
  /// Group calls capture the screen once and reuse its track for every peer.
  Future<void> addSharedScreenStream(MediaStream screen) async {
    final connection = _peerConnection;
    final socket = _activeSocket;
    final peerId = _activePeerId;
    final callId = _activeCallId;
    if (connection == null || socket == null || peerId == null || callId == null) {
      throw StateError('Call connection is not ready.');
    }
    if (_screenStream != null) return;
    final track = screen.getVideoTracks().firstOrNull;
    if (track == null) throw StateError('Screen capture did not return a video track.');
    _screenStream = screen;
    _ownsScreenStream = false;
    final canReplaceCamera = _videoSender != null && _videoTrack != null;
    if (canReplaceCamera) {
      _screenSender = _videoSender;
      _screenReplacedVideoTrack = true;
      await _screenSender!.replaceTrack(track);
    } else {
      _screenSender = await connection.addTrack(track, screen);
      _screenReplacedVideoTrack = false;
    }
    localScreenRenderer.srcObject = screen;
    if (!_screenReplacedVideoTrack) {
      final offer = await connection.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      await connection.setLocalDescription(offer);
      _sendCallSignal(socket, peerId, callId, {'type': 'offer', 'sdp': offer.sdp});
    }
    notifyListeners();
  }

  /// Remove the shared display track without stopping the stream owned by the
  /// group-call coordinator, then renegotiate this peer connection.
  Future<void> removeSharedScreenStream() async {
    final connection = _peerConnection;
    final socket = _activeSocket;
    final peerId = _activePeerId;
    final callId = _activeCallId;
    final sender = _screenSender;
    final replacedCameraTrack = _screenReplacedVideoTrack;
    if (sender == null && _screenStream == null) return;

    // Preserve the sender/stream references until the camera has been
    // restored (or the dedicated screen sender has been removed).
    if (sender != null && connection != null) {
      if (replacedCameraTrack) {
        await _restoreCameraSender(sender);
      } else {
        await connection.removeTrack(sender);
      }
    }

    if (!replacedCameraTrack &&
        connection != null && socket != null && peerId != null && callId != null) {
      final offer = await connection.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      await connection.setLocalDescription(offer);
      _sendCallSignal(socket, peerId, callId, {'type': 'offer', 'sdp': offer.sdp});
    }
    _screenSender = null;
    _screenStream = null;
    _screenReplacedVideoTrack = false;
    _remoteScreenStreamId = null;
    localScreenRenderer.srcObject = null;
    notifyListeners();
  }

  void setRemoteScreenShare(
    String? streamId, {
    bool? replacesVideoTrack,
  }) {
    final previousScreenId = _remoteScreenStreamId;
    final wasReplacingCamera =
        replacesVideoTrack ?? _remoteScreenShareReplacesVideoTrack;
    _remoteScreenStreamId = streamId;
    _remoteScreenShareReplacesVideoTrack = streamId != null &&
        (replacesVideoTrack ?? streamId == '__remote_screen_share__');
    onRemoteScreenShareChanged?.call(streamId);
    if (streamId == null) {
      remoteScreenRenderer.srcObject = null;
      if (wasReplacingCamera && previousScreenId != null) {
        final restoredCamera = _remoteStreamsById[previousScreenId] ??
            (_remoteStreamsById.isNotEmpty
                ? _remoteStreamsById.values.first
                : null);
        _remoteStream = restoredCamera;
        remoteRenderer.srcObject = restoredCamera;
      } else {
        final cameraEntry = _remoteStreamsById.entries
            .where((entry) => entry.key != previousScreenId)
            .toList(growable: false);
        if (cameraEntry.isNotEmpty) {
          _remoteStream = cameraEntry.first.value;
          remoteRenderer.srcObject = _remoteStream;
        } else {
          _remoteStream = null;
          remoteRenderer.srcObject = null;
        }
        if (previousScreenId != null) {
          _remoteStreamsById.remove(previousScreenId);
        }
      }
      _remoteScreenShareReplacesVideoTrack = false;
      return;
    }

    final screen = _remoteStreamsById[streamId];
    if (screen != null) {
      remoteScreenRenderer.srcObject = screen;
    } else if (_remoteScreenStreamId == '__remote_screen_share__' &&
        _remoteStream != null) {
      remoteScreenRenderer.srcObject = _remoteStream;
    }
    final cameraEntry = _remoteStreamsById.entries
        .where((entry) => entry.key != streamId)
        .toList(growable: false);
    if (cameraEntry.isNotEmpty) {
      _remoteStream = cameraEntry.first.value;
      remoteRenderer.srcObject = _remoteStream;
    } else if (_remoteScreenShareReplacesVideoTrack && screen != null) {
      _remoteStream = screen;
      remoteRenderer.srcObject = screen;
    } else if (_remoteStream?.id == streamId) {
      _remoteStream = null;
      remoteRenderer.srcObject = null;
    }
  }

  void _sendCallSignal(
    SocketService socket,
    String peerId,
    String callId,
    Map<String, dynamic> signal,
  ) {
    if (_isGroupCall) {
      socket.sendGroupWebRTCSignal(peerId, callId, signal);
      return;
    }
    switch (signal['type']) {
      case 'offer':
        socket.sendOffer(peerId, callId, {
          'sdp': signal['sdp'],
          'type': 'offer',
        });
        return;
      case 'answer':
        socket.sendAnswer(peerId, callId, {
          'sdp': signal['sdp'],
          'type': 'answer',
        });
        return;
      case 'candidate':
        socket.sendIceCandidate(peerId, callId, {
          'candidate': signal['candidate'],
          'sdpMid': signal['sdpMid'],
          'sdpMLineIndex': signal['sdpMLineIndex'],
        });
        return;
    }
  }

  // ── Create and send offer (caller) ───────────────────────────────────────
  Future<void> _createAndSendOffer(SocketService socket, String peerId, String callId) async {
    // Offer options for better video quality
    final offerOptions = {
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': true,
    };
    
    final offer = await _peerConnection!.createOffer(offerOptions);
    await _peerConnection!.setLocalDescription(offer);
    _sendCallSignal(socket, peerId, callId, {
      'type': 'offer',
      'sdp': offer.sdp,
    });
  }

  // ── Handle incoming offer (receiver) ────────────────────────────────────
  Future<void> handleOffer(
    Map<String, dynamic> offerData,
    SocketService socket,
    String peerId,
    String callId,
  ) async {
    final offer = RTCSessionDescription(
      offerData['sdp'],
      offerData['type'],
    );
    await _peerConnection!.setRemoteDescription(offer);
    _remoteDescriptionSet = true;
    await _flushPendingIceCandidates();

    final answer = await _peerConnection!.createAnswer();
    await _peerConnection!.setLocalDescription(answer);

    _sendCallSignal(socket, peerId, callId, {
      'type': 'answer',
      'sdp': answer.sdp,
    });
  }

  // ── Handle incoming answer (caller) ─────────────────────────────────────
  Future<void> handleAnswer(Map<String, dynamic> answerData) async {
    final answer = RTCSessionDescription(
      answerData['sdp'],
      answerData['type'],
    );
    await _peerConnection!.setRemoteDescription(answer);
    _remoteDescriptionSet = true;
    await _flushPendingIceCandidates();
  }

  // ── Handle ICE candidate ─────────────────────────────────────────────────
  Future<void> handleIceCandidate(Map<String, dynamic> data) async {
    final candidate = RTCIceCandidate(
      data['candidate']?.toString(),
      data['sdpMid']?.toString(),
      (data['sdpMLineIndex'] as num?)?.toInt(),
    );
    if (_peerConnection == null || !_remoteDescriptionSet) {
      _pendingIceCandidates.add(candidate);
      return;
    }
    await _peerConnection!.addCandidate(candidate);
  }

  Future<void> _flushPendingIceCandidates() async {
    final connection = _peerConnection;
    if (connection == null || !_remoteDescriptionSet || _pendingIceCandidates.isEmpty) return;
    final pending = List<RTCIceCandidate>.from(_pendingIceCandidates);
    _pendingIceCandidates.clear();
    for (final candidate in pending) {
      await connection.addCandidate(candidate);
    }
  }

  // ── Toggle mute ──────────────────────────────────────────────────────────
  void toggleMute(bool muted) {
    // Disable the mic track — works during ringing and connected
    _localStream?.getAudioTracks().forEach((track) {
      track.enabled = !muted;
    });
  }

  // ── Toggle camera ────────────────────────────────────────────────────────
  void toggleCamera(bool off) {
    _localStream?.getVideoTracks().forEach((track) {
      track.enabled = !off;
    });
  }

  // ── Switch camera (front/back) ───────────────────────────────────────────
  bool get isUsingFrontCamera => _usingFrontCamera;

  void syncCameraFacing(bool isFrontCamera) {
    _usingFrontCamera = isFrontCamera;
  }

  void refreshLocalVideoTrackReference() {
    final tracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (tracks.isNotEmpty) _videoTrack = tracks.last;
  }

  Future<void> switchCamera() async {
    final videoTrack = _videoTrack ?? _localStream?.getVideoTracks().firstOrNull;
    if (videoTrack != null) {
      await Helper.switchCamera(videoTrack);
      _usingFrontCamera = !_usingFrontCamera;
    }
  }

  // ── Toggle speaker (earpiece ↔ loudspeaker) ─────────────────────────────
  Future<void> toggleSpeaker(bool on) async {
    // flutter_webrtc routes WebRTC audio output
    await Helper.setSpeakerphoneOn(on);
  }

  // ── Force earpiece mode on call start (default to earpiece) ─────────────
  Future<void> setEarpieceMode() async {
    await Helper.setSpeakerphoneOn(false);
  }

  /// Immediately stop local capture while the call route is still animating
  /// away. Disabling first silences the tracks before the native stop finishes.
  Future<void> stopLocalMediaCapture() async {
    final stream = _localStream;
    if (stream == null) return;
    List<MediaStreamTrack> tracks;
    try {
      tracks = stream.getTracks();
    } catch (_) {
      return;
    }
    for (final track in tracks) {
      try {
        track.enabled = false;
      } catch (_) {}
    }
    for (final track in tracks) {
      try {
        await track.stop();
      } catch (_) {}
    }
  }

  // ── Cleanup ──────────────────────────────────────────────────────────────
  @override
  Future<void> dispose() async {
    _disposing = true;
    if (_ownsLocalStream) await stopLocalMediaCapture();
    final screen = _screenStream;
    _screenStream = null;
    _screenSender = null;
    _screenReplacedVideoTrack = false;
    localScreenRenderer.srcObject = null;
    if (_ownsScreenStream) {
      for (final track in screen?.getTracks() ?? <MediaStreamTrack>[]) {
        track.onEnded = null;
        try { await track.stop(); } catch (_) {}
      }
      try { await screen?.dispose(); } catch (_) {}
    }
    if (_ownsScreenStream) await _stopScreenShareForegroundExecution();
    if (_ownsLocalStream) await _localStream?.dispose();
    await _remoteStream?.dispose();
    await _peerConnection?.close();
    await localRenderer.dispose();
    await remoteRenderer.dispose();
    await remoteScreenRenderer.dispose();
    await localScreenRenderer.dispose();
    _localStream = null;
    _ownsLocalStream = true;
    _ownsScreenStream = true;
    _isGroupCall = false;
    _remoteStream = null;
    _remoteStreamsById.clear();
    _peerConnection = null;
    _videoSender = null;
    _videoTrack = null;
    _autoAudioOnly = false;
    _iceRestartTimer?.cancel();
    _qualityTimer?.cancel();
    _pendingIceCandidates.clear();
    _remoteDescriptionSet = false;
    _activeSocket = null;
    _activePeerId = null;
    _activeCallId = null;
    _remoteDescriptionSet = false;
    _isInitialized = false;
    super.dispose();
  }
}

// Helper to create peer connection with config
Future<RTCPeerConnection> createPeerConnectionWithConfig(
  Map<String, dynamic> iceServers,
  Map<String, dynamic> constraints,
) async {
  return await createPeerConnection(iceServers, constraints);
}
