import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges active-call state, Android's video PiP mode, and native ongoing-call
/// notification events. WebRTC remains owned by the Flutter call screens.
class CallPlatformService {
  CallPlatformService._();

  static const MethodChannel _channel =
      MethodChannel('com.example.novyn/call_pip');
  static const MethodChannel _foregroundChannel =
      MethodChannel('com.example.novyn/call_foreground');

  static ValueChanged<bool>? _pipListener;
  static VoidCallback? _callNotificationTapListener;
  static ValueChanged<String>? _callNotificationActionListener;
  static bool _handlerInstalled = false;
  static bool _notificationEventsActivated = false;
  static bool _foregroundServiceStarted = false;
  static bool _callActive = false;

  static bool get isCallActive => _callActive;

  static void _ensureMethodHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onPipModeChanged':
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          _pipListener?.call(arguments['isInPip'] == true);
          break;
        case 'onCallNotificationTap':
          _callNotificationTapListener?.call();
          break;
        case 'onCallNotificationAction':
          final actionId = call.arguments?.toString() ?? '';
          if (actionId.isNotEmpty) {
            _callNotificationActionListener?.call(actionId);
          }
          break;
      }
    });
  }

  static void setPipListener(ValueChanged<bool>? listener) {
    _pipListener = listener;
    _ensureMethodHandler();
  }

  /// Connects the native notification's tap and action events to the active
  /// Flutter call screen. Pending events are drained after the handler exists,
  /// which also covers notification taps that launch a new Activity instance.
  static void setCallNotificationListeners({
    VoidCallback? onTap,
    ValueChanged<String>? onAction,
  }) {
    _callNotificationTapListener = onTap;
    _callNotificationActionListener = onAction;
    _ensureMethodHandler();
    if (!_notificationEventsActivated &&
        (onTap != null || onAction != null)) {
      _notificationEventsActivated = true;
      unawaited(_activateCallNotificationEvents());
    }
  }

  static Future<void> _activateCallNotificationEvents() async {
    try {
      final pending = await _channel.invokeMapMethod<String, dynamic>(
        'listenForCallNotificationEvents',
      );
      if (pending?['openDetails'] == true) {
        _callNotificationTapListener?.call();
      }
      final actions = pending?['actions'];
      if (actions is List) {
        for (final value in actions) {
          final actionId = value?.toString() ?? '';
          if (actionId.isNotEmpty) {
            _callNotificationActionListener?.call(actionId);
          }
        }
      }
    } on PlatformException catch (error) {
      debugPrint('[CallPlatformService] Could not activate call notification events: $error');
    } on MissingPluginException {
      // Non-Android platforms do not register this channel.
    }
  }

  /// Starts the Android foreground service before local call media is captured.
  static Future<void> startForegroundCall({
    required String peerName,
    required bool isVideo,
  }) async {
    try {
      await _foregroundChannel.invokeMethod<void>('startCall', <String, Object>{
        'peerName': peerName,
        'isVideo': isVideo,
      });
      _foregroundServiceStarted = true;
    } on PlatformException catch (error) {
      debugPrint('[CallPlatformService] Foreground call service start failed: $error');
      rethrow;
    } on MissingPluginException {
      // The native foreground service is Android-only.
    }
  }

  /// Updates the single native notification after call connection, mute,
  /// speaker, media-type, or reconnecting state changes.
  static Future<void> updateForegroundCall({
    required String peerName,
    required bool isVideo,
    required bool connected,
    required bool muted,
    required bool speakerOn,
    required bool reconnecting,
    int? callStartedAtMillis,
  }) async {
    if (!_foregroundServiceStarted) return;
    final arguments = <String, Object>{
      'peerName': peerName,
      'isVideo': isVideo,
      'connected': connected,
      'muted': muted,
      'speakerOn': speakerOn,
      'reconnecting': reconnecting,
    };
    if (callStartedAtMillis != null && callStartedAtMillis > 0) {
      arguments['callStartedAtMillis'] = callStartedAtMillis;
    }
    try {
      await _foregroundChannel.invokeMethod<void>('updateCall', arguments);
    } on PlatformException catch (error) {
      debugPrint('[CallPlatformService] Foreground call notification update failed: $error');
    } on MissingPluginException {
      // The native foreground service is Android-only.
    }
  }

  static Future<void> stopForegroundCall() async {
    try {
      await _foregroundChannel.invokeMethod<void>('stopCall');
      _foregroundServiceStarted = false;
    } on PlatformException catch (error) {
      debugPrint('[CallPlatformService] Foreground call service stop failed: $error');
    } on MissingPluginException {
      // Non-Android platforms do not register the native foreground service.
    }
  }

  /// Only video calls enter Android PiP. Voice calls remain in the background
  /// with the system call chip and ongoing-call notification.
  static Future<void> setCallActive(
    bool active, {
    bool isVideo = false,
  }) async {
    _callActive = active;
    try {
      await _channel.invokeMethod<void>(
        'setCallActive',
        <String, Object>{
          'active': active,
          'isVideo': isVideo,
        },
      );
    } on PlatformException catch (error) {
      debugPrint('[CallPlatformService] PiP state update failed: $error');
    } on MissingPluginException {
      // Non-Android platforms do not register the native PiP channel.
    }
    if (!active) await stopForegroundCall();
  }
}
