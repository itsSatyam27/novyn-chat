import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'firebase_configuration.dart';
import 'backup_progress.dart';


class GoogleDriveBackupInfo {
  const GoogleDriveBackupInfo({
    required this.id,
    required this.modifiedAt,
    required this.sizeBytes,
  });

  final String id;
  final DateTime? modifiedAt;
  final int? sizeBytes;

  /// Changes when a newer Drive backup replaces the previous backup.
  String get fingerprint =>
      '$id:${modifiedAt?.toUtc().microsecondsSinceEpoch ?? 0}:${sizeBytes ?? 0}';
}

/// Stores only password-encrypted Novyn backup envelopes in Drive's hidden
/// appDataFolder. The Drive OAuth scope cannot access the user's other files.
class GoogleDriveBackupService {
  GoogleDriveBackupService._();

  static const _scope = 'https://www.googleapis.com/auth/drive.appdata';
  static const _fileName = 'novyn-chat-backup.json';
  static final _googleSignIn = GoogleSignIn(
    scopes: const [_scope],
    serverClientId: FirebaseConfiguration.googleWebClientId,
  );

  static Future<String?> accountEmail() async {
    final account = await _googleSignIn.signInSilently();
    return account?.email;
  }

  static Future<String?> switchAccount() async {
    await _googleSignIn.signOut();
    final account = await _googleSignIn.signIn();
    return account?.email;
  }

  static Future<String> _accessToken({bool interactive = true}) async {
    final account = interactive
        ? await _googleSignIn.signIn()
        : await _googleSignIn.signInSilently();
    if (account == null) throw StateError('Google Drive sign-in was cancelled.');
    final auth = await account.authentication;
    final token = auth.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Google did not grant Novyn access to its app backup folder.');
    }
    return token;
  }

  static String _driveError(int statusCode, String body, {required String action}) {
    String? reason;
    String? message;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map) {
          message = error['message']?.toString();
          final errors = error['errors'];
          if (errors is List && errors.isNotEmpty && errors.first is Map) {
            reason = errors.first['reason']?.toString();
          }
        }
      }
    } catch (_) {
      // Keep the user-facing error useful even if Google returns non-JSON.
    }

    switch (statusCode) {
      case 400:
        return 'Google Drive rejected the backup request. Check that Drive app-data access is enabled for the Novyn Google Cloud project. ${message ?? ''}';
      case 401:
        return 'Google Drive sign-in expired. Reconnect your Google account in Backup account, then try again.';
      case 403:
        if (reason == 'accessNotConfigured' || (message ?? '').toLowerCase().contains('has not been used')) {
          return 'Google Drive API is not enabled for Novyn. Enable Google Drive API in the Novyn Firebase/Google Cloud project, then try again.';
        }
        if (reason == 'insufficientPermissions' || (message ?? '').toLowerCase().contains('insufficient')) {
          return 'Novyn does not have Google Drive app-data permission. Reconnect Google Drive and approve the requested access.';
        }
        if (reason == 'storageQuotaExceeded') {
          return 'This Google account has no available Drive storage for the backup.';
        }
        return 'Google Drive denied the request ($statusCode). Reconnect the Google account and check Drive app-data permission. ${message ?? ''}';
      case 404:
        return 'The existing Novyn backup could not be found in Google Drive. Try reconnecting the Google account.';
      case 429:
        return 'Google Drive is temporarily rate-limiting backups. Wait a little and retry.';
      default:
        if (statusCode >= 500) {
          return 'Google Drive is temporarily unavailable ($statusCode). Check your connection and retry.';
        }
        return 'Google Drive could not $action ($statusCode). ${message ?? 'Please retry.'}';
    }
  }

  static Future<Map<String, dynamic>?> _findBackup(String token) async {
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'spaces': 'appDataFolder',
      'q': "name = '$_fileName' and trashed = false",
      'pageSize': '10',
      'orderBy': 'modifiedTime desc',
      'fields': 'files(id,name,modifiedTime,size)',
    });
    final response = await http
        .get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(_driveError(response.statusCode, response.body, action: 'list Novyn backups'));
    }
    final data = jsonDecode(response.body);
    if (data is! Map || data['files'] is! List || (data['files'] as List).isEmpty) return null;
    final files = (data['files'] as List).whereType<Map>().toList()
      ..sort((a, b) => (b['modifiedTime']?.toString() ?? '')
          .compareTo(a['modifiedTime']?.toString() ?? ''));
    return files.isEmpty ? null : Map<String, dynamic>.from(files.first);
  }

  /// Looks for an existing backup using the already-authorized Google account.
  /// This is intentionally silent: login must never open the Google account picker.
  static Future<GoogleDriveBackupInfo?> findAvailableBackup() async {
    try {
      final token = await _accessToken(interactive: false);
      final file = await _findBackup(token);
      if (file == null) return null;
      final id = file['id']?.toString().trim() ?? '';
      if (id.isEmpty) return null;
      return GoogleDriveBackupInfo(
        id: id,
        modifiedAt: DateTime.tryParse(file['modifiedTime']?.toString() ?? ''),
        sizeBytes: int.tryParse(file['size']?.toString() ?? ''),
      );
    } catch (error) {
      // A missing Google account, expired grant or offline device should not
      // interrupt login. The check is retried on the next resume/reconnect.
      debugPrint('[NovynBackup] Silent Drive restore check skipped: $error');
      return null;
    }
  }

  static Future<void> save(
    Uint8List encryptedBackup, {
    bool interactive = true,
    void Function(int sentBytes, int totalBytes)? onProgress,
    BackupCancellationCheck? checkCancelled,
  }) async {
    checkCancelled?.call();
    final token = await _accessToken(interactive: interactive);
    checkCancelled?.call();
    final existing = await _findBackup(token);
    checkCancelled?.call();
    final boundary = 'novyn_${Random.secure().nextInt(1 << 32)}';
    final metadata = jsonEncode({
      'name': _fileName,
      if (existing == null) 'parents': ['appDataFolder'],
      'mimeType': 'application/octet-stream',
    });
    final prefix = utf8.encode(
      '--$boundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n'
      '$metadata\r\n'
      '--$boundary\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    );
    final suffix = utf8.encode('\r\n--$boundary--');
    final totalBytes = prefix.length + encryptedBackup.length + suffix.length;
    final uploadPath = existing == null
        ? '/upload/drive/v3/files'
        : '/upload/drive/v3/files/${Uri.encodeComponent(existing['id'].toString())}';
    final request = http.StreamedRequest(existing == null ? 'POST' : 'PATCH', Uri.https(
      'www.googleapis.com',
      uploadPath,
      {'uploadType': 'multipart', 'fields': 'id,name,modifiedTime'},
    ))
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Content-Type'] = 'multipart/related; boundary=$boundary'
      ..contentLength = totalBytes;

    // Stream the multipart envelope and ciphertext separately. Building one
    // second 100 MB buffer here can otherwise double peak memory on mobile.
    final client = http.Client();
    final responseFuture = client.send(request);
    var sentBytes = 0;
    try {
      const chunkSize = 64 * 1024;
      checkCancelled?.call();
      request.sink.add(prefix);
      sentBytes = prefix.length;
      onProgress?.call(sentBytes, totalBytes);

      for (var offset = 0; offset < encryptedBackup.length; offset += chunkSize) {
        checkCancelled?.call();
        final end = (offset + chunkSize).clamp(0, encryptedBackup.length).toInt();
        request.sink.add(encryptedBackup.sublist(offset, end));
        sentBytes += end - offset;
        onProgress?.call(sentBytes, totalBytes);
        await Future<void>.delayed(Duration.zero);
      }

      checkCancelled?.call();
      request.sink.add(suffix);
      sentBytes += suffix.length;
      onProgress?.call(sentBytes, totalBytes);
      await request.sink.close();
      final streamed = await responseFuture.timeout(const Duration(minutes: 3));
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        final details = await streamed.stream.bytesToString();
        debugPrint('[NovynBackup] Drive upload failed: ${streamed.statusCode} $details');
        throw StateError(_driveError(streamed.statusCode, details, action: 'save the encrypted backup'));
      }
      checkCancelled?.call();
    } catch (_) {
      // Abort the in-flight upload and consume its response future so a
      // cancelled request cannot leak an asynchronous ClientException.
      client.close();
      try {
        await responseFuture;
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
  }

  static Future<Uint8List?> restore({bool interactive = true}) async {
    final token = await _accessToken(interactive: interactive);
    final file = await _findBackup(token);
    if (file == null) return null;
    final id = Uri.encodeComponent(file['id']?.toString() ?? '');
    if (id.isEmpty) throw const FormatException('The Drive backup entry is invalid.');
    final response = await http
        .get(
          Uri.https('www.googleapis.com', '/drive/v3/files/$id', {'alt': 'media'}),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(minutes: 3));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(_driveError(response.statusCode, response.body, action: 'download the backup'));
    }
    if (response.bodyBytes.length > 100 * 1024 * 1024) {
      throw const FormatException('The Drive backup is larger than 100 MB.');
    }
    return response.bodyBytes;
  }
}
