import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One item received through Android's system Sharesheet.
class IncomingShareItem {
  const IncomingShareItem({
    required this.type,
    this.text = '',
    this.path,
    this.name = '',
    this.mimeType = 'application/octet-stream',
  });

  final String type;
  final String text;
  final String? path;
  final String name;
  final String mimeType;

  bool get isFile => path != null && path!.isNotEmpty;

  factory IncomingShareItem.fromPlatform(Map<dynamic, dynamic> value) {
    return IncomingShareItem(
      type: value['type']?.toString() ?? 'file',
      text: value['text']?.toString() ?? '',
      path: value['path']?.toString(),
      name: value['name']?.toString() ?? '',
      mimeType: value['mimeType']?.toString() ?? 'application/octet-stream',
    );
  }
}

/// A single share action, potentially containing text and multiple files.
class IncomingSharePayload {
  IncomingSharePayload({
    required this.id,
    required this.items,
  });

  final String id;
  final List<IncomingShareItem> items;

  String get text => items
      .where((item) => item.type == 'text' || item.type == 'url')
      .map((item) => item.text)
      .where((value) => value.trim().isNotEmpty)
      .join('\n');

  List<IncomingShareItem> get files =>
      items.where((item) => item.isFile).toList(growable: false);

  List<IncomingShareItem> get errors =>
      items.where((item) => item.type == 'error').toList(growable: false);

  String get summary {
    final count = files.length;
    if (count == 0) return 'Text or link';
    if (count == 1) return files.first.name.isNotEmpty
        ? files.first.name
        : '1 attachment';
    return '$count attachments';
  }

  static IncomingSharePayload? fromPlatformItems(List<dynamic> rawItems) {
    final items = rawItems
        .whereType<Map>()
        .map(IncomingShareItem.fromPlatform)
        .where((item) => item.isFile ||
            ((item.type == 'text' || item.type == 'url' || item.type == 'error') &&
                item.text.trim().isNotEmpty))
        .toList(growable: false);
    if (items.isEmpty) return null;
    return IncomingSharePayload(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      items: items,
    );
  }

  Future<void> disposeFiles() async {
    for (final item in files) {
      final path = item.path;
      if (path == null || path.isEmpty) continue;
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint('[NovynShare] Could not remove shared cache file: $error');
      }
    }
  }
}

/// Receives shares from Android even when Novyn is cold-started or already open.
class IncomingShareService extends ChangeNotifier {
  static const MethodChannel _methodChannel =
      MethodChannel('com.example.novyn/incoming_share');
  static const EventChannel _eventChannel =
      EventChannel('com.example.novyn/incoming_share_events');

  StreamSubscription<dynamic>? _subscription;
  final List<IncomingSharePayload> _pending = <IncomingSharePayload>[];
  bool _initialized = false;
  bool _disposed = false;

  IncomingSharePayload? get pendingShare =>
      _pending.isEmpty ? null : _pending.first;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      _subscription = _eventChannel.receiveBroadcastStream().listen(
        _receivePlatformItems,
        onError: (Object error) {
          debugPrint('[NovynShare] Incoming-share stream failed: $error');
        },
      );
      final initial = await _methodChannel
          .invokeMethod<List<dynamic>>('takeInitialSharedItems');
      if (initial != null) _receivePlatformItems(initial);
    } catch (error) {
      debugPrint('[NovynShare] Could not initialize incoming shares: $error');
    }
  }

  void _receivePlatformItems(dynamic value) {
    if (_disposed || value is! List) return;
    final payload = IncomingSharePayload.fromPlatformItems(value);
    if (payload == null) return;
    _pending.add(payload);
    notifyListeners();
  }

  Future<void> clearPendingShare(String id) async {
    final index = _pending.indexWhere((payload) => payload.id == id);
    if (index < 0) return;
    final payload = _pending.removeAt(index);
    await payload.disposeFiles();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    for (final payload in _pending) {
      unawaited(payload.disposeFiles());
    }
    _pending.clear();
    super.dispose();
  }
}
