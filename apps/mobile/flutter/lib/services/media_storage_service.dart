import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:gal/gal.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

import 'api_service.dart';

/// Merges a completed download batch with attachments queued while it ran.
/// Failed or policy-deferred batch items stay queued; newly arrived items are
/// never lost when the batch writes its result.
List<Map<String, dynamic>> mergePendingMediaQueue({
  required List<Map<String, dynamic>> batch,
  required List<Map<String, dynamic>> remaining,
  required List<Map<String, dynamic>> latest,
}) {
  final batchIds = batch.map((item) => item['id']?.toString() ?? '').toSet();
  final merged = <String, Map<String, dynamic>>{};
  for (final item in remaining) {
    final id = item['id']?.toString() ?? '';
    if (id.isNotEmpty) merged[id] = item;
  }
  for (final item in latest) {
    final id = item['id']?.toString() ?? '';
    if (id.isNotEmpty && !batchIds.contains(id)) merged.putIfAbsent(id, () => item);
  }
  return merged.values.toList();
}

/// Applies the user's media-download policy to newly received attachments.
/// Downloads are performed while Novyn is running; the OS may suspend this
/// work when the app is terminated or heavily background-restricted.
class MediaStorageService {
  MediaStorageService._();

  static const _wifiKey = 'auto_download_wifi';
  static const _mobileKey = 'auto_download_mobile';
  static const _queueKey = 'novyn_pending_media_downloads_v1';
  static const _downloadedAttachmentsKey = 'novyn_downloaded_attachments_v1';
  static const _expiryPreferencePrefix = 'novyn_media_expiry_days_v1_';
  static const _activeAccountKey = 'novyn_media_active_account_v1';
  static const MethodChannel _storageChannel =
      MethodChannel('com.example.novyn/storage');
  static final Map<String, Future<bool>> _downloadStateCache = {};
  static final ValueNotifier<int> downloadStateRevision = ValueNotifier<int>(0);
  static final Set<String> _inFlight = <String>{};
  static bool _isDraining = false;
  static int _logoutGeneration = 0;
  static StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  static Timer? _mediaExpiryTimer;

  /// Resume queued downloads on connectivity changes and socket reconnects.
  /// This is a durable app-level queue, not an OS-scheduled background worker.
  static void watchConnectivity() {
    _connectivitySubscription ??= Connectivity().onConnectivityChanged.listen((_) {
      unawaited(drainPendingDownloads());
      unawaited(cleanupExpiredMedia());
    });
    unawaited(drainPendingDownloads());
    unawaited(cleanupExpiredMedia());
    _mediaExpiryTimer ??= Timer.periodic(
      const Duration(minutes: 30),
      (_) => unawaited(cleanupExpiredMedia()),
    );
  }

  /// Encrypted attachments must be fetched and decrypted only when the
  /// recipient opens them. Auto-downloading their ciphertext here both wastes
  /// bandwidth and can export an unplayable encrypted video to the gallery.
  @visibleForTesting
  static bool shouldAutoDownloadIncomingAttachment(
    Map<String, dynamic>? attachment,
    String messageId,
  ) {
    if (attachment == null || messageId.isEmpty || attachment['encrypted'] == true) {
      return false;
    }
    final url = attachment['url']?.toString() ?? '';
    final kind = attachment['kind']?.toString().toLowerCase() ?? '';
    return url.isNotEmpty && ['image', 'video', 'audio', 'file'].contains(kind);
  }

  static Future<void> handleIncomingAttachment(
    Map<String, dynamic>? attachment,
    String messageId,
  ) async {
    if (!shouldAutoDownloadIncomingAttachment(attachment, messageId)) return;
    final generation = _logoutGeneration;
    final url = attachment!['url']?.toString() ?? '';
    final name = attachment['name']?.toString() ?? 'Novyn media';
    final kind = attachment['kind']?.toString().toLowerCase() ?? '';

    final prefs = await SharedPreferences.getInstance();
    if (generation != _logoutGeneration) return;
    final queue = _readQueue(prefs);
    if (queue.any((item) => item['id'] == messageId) ||
        _inFlight.contains(messageId)) return;
    queue.add({
      'id': messageId,
      'url': url,
      'name': name,
      'kind': kind,
      'mime': attachment['mime']?.toString() ?? '',
      'encrypted': attachment['encrypted'] == true,
    });
    if (generation != _logoutGeneration) return;
    await prefs.setString(_queueKey, jsonEncode(queue));
    if (generation != _logoutGeneration) {
      await prefs.remove(_queueKey);
      return;
    }
    await drainPendingDownloads();
  }

  static String _attachmentCacheKey(String messageId, String url) =>
      '${messageId.trim()}|${url.trim()}';

  static Map<String, dynamic> _readDownloadedAttachments(
    SharedPreferences prefs,
  ) {
    final raw = prefs.getString(_downloadedAttachmentsKey);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  /// True once this message's attachment has been downloaded to Novyn or
  /// exported successfully. The URL is part of the key so a replaced
  /// attachment with the same message ID is not treated as already saved.
  static Future<bool> isAttachmentDownloaded(
    String messageId,
    String url,
  ) {
    final key = _attachmentCacheKey(messageId, url);
    if (messageId.trim().isEmpty || url.trim().isEmpty) {
      return Future<bool>.value(false);
    }
    return _downloadStateCache.putIfAbsent(key, () async {
      final prefs = await SharedPreferences.getInstance();
      final record = _readDownloadedAttachments(prefs)[key];
      if (record is! Map || record['url']?.toString() != url) return false;
      return record['completed'] == true;
    });
  }

  /// Resolves the app-private copy of an already downloaded attachment.
  /// Encrypted attachments must be decrypted by the chat attachment loader
  /// and are therefore not returned from the auto-download cache.
  static Future<String?> getDownloadedAttachmentPath(
    String messageId,
    String url,
  ) async {
    if (messageId.trim().isEmpty || url.trim().isEmpty) return null;
    final key = _attachmentCacheKey(messageId, url);
    final prefs = await SharedPreferences.getInstance();
    final record = _readDownloadedAttachments(prefs)[key];
    if (record is! Map || record['url']?.toString() != url) return null;
    final path = record['path']?.toString() ?? '';
    if (path.isEmpty) return null;
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) return null;
    return path;
  }

  static Future<void> markAttachmentDownloaded({
    required String messageId,
    required String url,
    String? localPath,
  }) async {
    if (messageId.trim().isEmpty || url.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final records = _readDownloadedAttachments(prefs);
    final key = _attachmentCacheKey(messageId, url);
    records[key] = <String, dynamic>{
      'url': url,
      'path': localPath ?? '',
      'completed': true,
      'downloadedAt': DateTime.now().toIso8601String(),
    };

    // Keep this small and bounded on devices with long-lived chat histories.
    if (records.length > 600) {
      final sorted = records.entries.toList()
        ..sort((a, b) {
          final aTime = DateTime.tryParse(
                (a.value as Map)['downloadedAt']?.toString() ?? '',
              ) ??
              DateTime.fromMillisecondsSinceEpoch(0);
          final bTime = DateTime.tryParse(
                (b.value as Map)['downloadedAt']?.toString() ?? '',
              ) ??
              DateTime.fromMillisecondsSinceEpoch(0);
          return bTime.compareTo(aTime);
        });
      records
        ..clear()
        ..addEntries(sorted.take(500));
    }

    await prefs.setString(_downloadedAttachmentsKey, jsonEncode(records));
    _downloadStateCache[key] = Future<bool>.value(true);
    downloadStateRevision.value++;
  }

  static List<Map<String, dynamic>> _readQueue(SharedPreferences prefs) {
    final raw = prefs.getString(_queueKey);
    if (raw == null || raw.isEmpty) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, dynamic>>[];
      return decoded.whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item)).toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static Future<void> drainPendingDownloads() async {
    if (_isDraining) return;
    _isDraining = true;
    try {
      final generation = _logoutGeneration;
      final prefs = await SharedPreferences.getInstance();
      if (generation != _logoutGeneration) return;
      final connections = await Connectivity().checkConnectivity();
      final onWifi = connections.contains(ConnectivityResult.wifi) ||
          connections.contains(ConnectivityResult.ethernet);
      final onMobile = connections.contains(ConnectivityResult.mobile);
      if (!onWifi && !onMobile) return;
      final policy = prefs.getString(onWifi ? _wifiKey : _mobileKey) ??
          (onWifi ? 'all' : 'photos');
      if (policy == 'none') return;

      final queue = _readQueue(prefs);
      final remaining = <Map<String, dynamic>>[];
      for (final item in queue) {
        final id = item['id']?.toString() ?? '';
        final kind = item['kind']?.toString() ?? '';
        // Remove legacy queued ciphertext from older app versions too. It
        // must never be exported as a playable gallery item; encrypted media
        // is fetched and decrypted by the chat loader only when opened.
        if (item['encrypted'] == true) continue;
        if (id.isEmpty || _inFlight.contains(id)) continue;
        if (policy == 'photos' && kind != 'image') {
          remaining.add(item);
          continue;
        }
        _inFlight.add(id);
        try {
          final file = await ApiService.downloadMedia(
            item['url']?.toString() ?? '',
            item['name']?.toString() ?? 'Novyn media',
          );
          if (generation != _logoutGeneration) {
            try { await file.delete(); } catch (_) {}
            break;
          }
          if (Platform.isAndroid) {
            final saved = await _saveToAndroidNovynDownloads(
              file,
              kind,
              filename: item['name']?.toString(),
              mimeType: item['mime']?.toString(),
            );
            if (!saved && kind == 'image') {
              if (!await Gal.hasAccess()) await Gal.requestAccess(toAlbum: true);
              await Gal.putImage(file.path, album: 'Novyn');
            } else if (!saved && kind == 'video') {
              if (!await Gal.hasAccess()) await Gal.requestAccess(toAlbum: true);
              await Gal.putVideo(file.path, album: 'Novyn');
            }
          } else if (kind == 'image') {
            if (!await Gal.hasAccess()) await Gal.requestAccess(toAlbum: true);
            await Gal.putImage(file.path, album: 'Novyn');
          } else if (kind == 'video') {
            if (!await Gal.hasAccess()) await Gal.requestAccess(toAlbum: true);
            await Gal.putVideo(file.path, album: 'Novyn');
          }
          // Auto-download the attachment once. Keep encrypted source bytes out
          // of the completed cache; the chat loader stores its decrypted copy.
          if (item['encrypted'] == false) {
            await markAttachmentDownloaded(
              messageId: id,
              url: item['url']?.toString() ?? '',
              localPath: file.path,
            );
          }
          if (generation != _logoutGeneration) {
            await prefs.remove(_downloadedAttachmentsKey);
            try { await file.delete(); } catch (_) {}
            break;
          }
          // Keep the private copy for the in-app cache; Android exports a
          // user-visible copy under Download/Novyn/<category>.
        } catch (_) {
          // Retain failed work for the next network/app reconnect.
          remaining.add(item);
        } finally {
          _inFlight.remove(id);
        }
      }
      // Attachments can arrive while this batch is downloading. Merge against
      // the latest persisted queue so those new items are not overwritten.
      if (generation != _logoutGeneration) return;
      final latest = _readQueue(prefs);
      final merged = mergePendingMediaQueue(
        batch: queue,
        remaining: remaining,
        latest: latest,
      );
      await prefs.setString(_queueKey, jsonEncode(merged));
    } finally {
      _isDraining = false;
    }
  }




  /// Clears only the regenerable in-app attachment cache, never saved downloads
  /// or files the user exported to Gallery/Files.
  static Future<int> clearAttachmentCache() async {
    final documents = await getApplicationDocumentsDirectory();
    final cache = Directory(
      '${documents.path}/Novyn Downloads/.attachment_cache',
    );
    var deletedBytes = 0;
    if (await cache.exists()) {
      await for (final entity in cache.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        try {
          deletedBytes += await entity.length();
        } on FileSystemException {
          // Continue clearing files that are accessible.
        }
      }
      await cache.delete(recursive: true);
    }

    final prefs = await SharedPreferences.getInstance();
    final records = _readDownloadedAttachments(prefs);
    final cachePrefix = cache.path.endsWith('/')
        ? cache.path
        : '${cache.path}/';
    records.removeWhere((_, value) {
      if (value is! Map) return true;
      final path = value['path']?.toString() ?? '';
      return path.startsWith(cachePrefix);
    });
    await prefs.setString(_downloadedAttachmentsKey, jsonEncode(records));
    _downloadStateCache.clear();
    downloadStateRevision.value++;
    return deletedBytes;
  }

  static Future<void> setActiveAccount(String username) async {
    final owner = username.trim().toLowerCase();
    if (owner.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_activeAccountKey, owner);
  }

  static String _expiryKey(String username) =>
      '$_expiryPreferencePrefix${username.trim().toLowerCase()}';

  /// Zero means keep local media until the user deletes it or signs out.
  static Future<int> getMediaExpiryDays(String username) async {
    final owner = username.trim().toLowerCase();
    if (owner.isEmpty) return 0;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_expiryKey(owner)) ?? 0;
  }

  /// Save this device's media retention policy and immediately apply it.
  /// Gallery/Files exports and cloud backups are outside these private folders.
  static Future<int> setMediaExpiryDays(String username, int days) async {
    if (![0, 1, 7, 30, 90].contains(days)) {
      throw ArgumentError.value(days, 'days', 'Unsupported media expiry period.');
    }
    final owner = username.trim().toLowerCase();
    if (owner.isEmpty) throw ArgumentError('A Novyn account is required.');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_expiryKey(owner), days);
    return cleanupExpiredMedia(username: owner);
  }

  /// Enforce expiry independently on each device using each local file's
  /// modification/download time. It never removes public Gallery/Files copies.
  static Future<int> cleanupExpiredMedia({String? username}) async {
    final prefs = await SharedPreferences.getInstance();
    final owner = (username ?? prefs.getString(_activeAccountKey) ?? '')
        .trim().toLowerCase();
    if (owner.isEmpty) return 0;
    final days = await getMediaExpiryDays(owner);
    if (days <= 0) return 0;

    final documents = await getApplicationDocumentsDirectory();
    final safeOwner = owner
        .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
        .replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    final roots = <Directory>[
      Directory('${documents.path}/Novyn Downloads'),
      Directory('${documents.path}/Novyn Backups/$safeOwner'),
    ];
    final cutoff = DateTime.now().subtract(Duration(days: days));
    final deletedPaths = <String>{};
    var deletedBytes = 0;

    for (final root in roots) {
      if (!await root.exists()) continue;
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        try {
          final modified = await entity.lastModified();
          if (modified.isBefore(cutoff)) {
            deletedBytes += await entity.length();
            deletedPaths.add(entity.path);
            await entity.delete();
          }
        } on FileSystemException {
          // A media item may be in use or removed by the user already.
        }
      }
    }

    if (deletedPaths.isNotEmpty) {
      final records = _readDownloadedAttachments(prefs);
      records.removeWhere((_, value) {
        if (value is! Map) return true;
        final path = value['path']?.toString() ?? '';
        return path.isNotEmpty && deletedPaths.contains(path);
      });
      await prefs.setString(_downloadedAttachmentsKey, jsonEncode(records));
      _downloadStateCache.clear();
      downloadStateRevision.value++;
    }
    return deletedBytes;
  }

  /// Remove only Novyn-owned private media and download bookkeeping on logout.
  /// Files explicitly exported to Gallery/Files and Drive backups are untouched.
  static Future<void> clearOnLogout({required String username}) async {
    _logoutGeneration++;
    _downloadStateCache.clear();
    _inFlight.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_queueKey);
    await prefs.remove(_downloadedAttachmentsKey);
    await prefs.remove(_activeAccountKey);
    downloadStateRevision.value++;

    final owner = username.trim().toLowerCase();
    if (owner.isEmpty) return;
    final documents = await getApplicationDocumentsDirectory();

    final downloads = Directory('${documents.path}/Novyn Downloads');
    if (await downloads.exists()) {
      await downloads.delete(recursive: true);
    }

    final safeOwner = owner.replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_')
        .trim().replaceAll(RegExp(r'\s+'), '_');
    final accountBackup = Directory(
      '${documents.path}/Novyn Backups/$safeOwner',
    );
    if (await accountBackup.exists()) {
      await accountBackup.delete(recursive: true);
    }
  }

  static Future<bool> _saveToAndroidNovynDownloads(
    File file,
    String kind, {
    String? filename,
    String? mimeType,
  }) async {
    final savedUri = await _storageChannel.invokeMethod<String>(
      'saveToNovynDownloads',
      <String, dynamic>{
        'sourcePath': file.path,
        'fileName': filename?.trim().isNotEmpty == true
            ? filename!.trim()
            : file.uri.pathSegments.last,
        'mimeType': mimeType?.trim().isNotEmpty == true
            ? mimeType!.trim()
            : 'application/octet-stream',
        'kind': kind,
      },
    );
    return savedUri != null && savedUri.isNotEmpty;
  }

  static Future<bool> exportToDevice(
    File file,
    String kind, {
    String? filename,
    String? mimeType,
  }) async {
    if (Platform.isAndroid) {
      final saved = await _saveToAndroidNovynDownloads(
        file,
        kind,
        filename: filename,
        mimeType: mimeType,
      );
      if (saved) return true;
    }
    if (kind == 'image') {
      if (!await Gal.hasAccess()) await Gal.requestAccess(toAlbum: true);
      await Gal.putImage(file.path, album: 'Novyn');
      return true;
    }
    if (kind == 'video') {
      if (!await Gal.hasAccess()) await Gal.requestAccess(toAlbum: true);
      await Gal.putVideo(file.path, album: 'Novyn');
      return true;
    }
    // Android versions without MediaStore.Downloads and iOS use the system
    // document picker; keep the original attachment name where available.
    final fallbackName = filename?.trim().isNotEmpty == true
        ? filename!.trim()
        : (file.uri.pathSegments.isEmpty
            ? 'Novyn download'
            : file.uri.pathSegments.last);
    final savedPath = await FilePicker.platform.saveFile(
      fileName: fallbackName,
      bytes: await file.readAsBytes(),
    );
    return savedPath != null;
  }
}
