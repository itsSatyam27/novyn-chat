import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Posts Android incoming-call notifications using the native CallStyle UI.
class NovynCallNotifications {
  NovynCallNotifications._();

  static const MethodChannel _channel =
      MethodChannel('com.example.novyn/incoming_call_notification');

  static Future<void> showIncomingCall({
    required int id,
    required String callId,
    required String callerName,
    required bool isVideo,
    required String payload,
    required String channelId,
    required String channelName,
    required bool playSound,
    required bool vibrate,
    required int timeoutAfterMs,
    Uint8List? avatarBytes,
  }) {
    return _channel.invokeMethod<void>('showIncomingCall', <String, Object?>{
      'id': id,
      'callId': callId,
      'callerName': callerName,
      'isVideo': isVideo,
      'payload': payload,
      'channelId': channelId,
      'channelName': channelName,
      'playSound': playSound,
      'vibrate': vibrate,
      'timeoutAfterMs': timeoutAfterMs,
      if (avatarBytes != null) 'avatarBytes': avatarBytes,
    });
  }

  static Future<void> cancelIncomingCall(int id) {
    return _channel.invokeMethod<void>(
      'cancelIncomingCall',
      <String, Object>{'id': id},
    );
  }
}
