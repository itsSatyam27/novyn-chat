import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'firebase_configuration.dart';
import 'backup_progress.dart';


class GoogleDriveBackupException implements Exception {
  const GoogleDriveBackupException({
    required this.statusCode,
    required this.reason,
    required this.message,
  });

  final int statusCode;
  final String reason;
  final String message;

  @override
  String toString() => message;
}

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

  static GoogleDriveBackupException _driveException(
    int statusCode,
    String body, {
    required String action,
  }) {
    String reason = '';
    String message = '';
    String status = '';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map) {
          message = error['message']?.toString() ?? '';
          status = error['status']?.toString() ?? '';
          final errors = error['errors'];
          if (errors is List) {
            for (final entry in errors) {
              if (entry is Map) {
                reason = entry['reason']?.toString() ?? reason;
                message = entry['message']?.toString() ?? message;
                if (reason.isNotEmpty) break;
              }
            }
          }
          // Newer Google APIs can report the actionable reason in the
          // google.rpc ErrorInfo details array instead of error.errors.
          final details = error['details'];
          if (reason.isEmpty && details is List) {
            for (final entry in details) {
              if (entry is! Map) continue;
              final candidate = entry['reason']?.toString() ??
                  entry['status']?.toString() ??
                  '';
              if (candidate.isNotEmpty) {
                reason = candidate;
                break;
              }
            }
          }
        }
      }
    } catch (_) {
      // Preserve the HTTP status even when Google returns a non-JSON body.
    }

    final normalizedReason = reason.toLowerCase();
    final normalizedMessage = message.toLowerCase();
    String userMessage;
    if (statusCode == 400) {
      userMessage =
          'Google Drive rejected the backup request. Check the app-data folder request. $message';
    } else if (statusCode == 401) {
      userMessage =
          'Google Drive authorization expired. Reconnect the Google account in Backup & Restore, then retry.';
    } else if (statusCode == 403) {
      if (normalizedReason == 'accessnotconfigured' ||
          normalizedReason == 'service_disabled' ||
          normalizedMessage.contains('has not been used') ||
          normalizedMessage.contains('api has not been enabled')) {
        userMessage =
            'Google Drive API is disabled for Novyn. Enable Google Drive API for the chat-novyn Google Cloud project, then retry.';
      } else if (normalizedReason == 'insufficientpermissions' ||
          normalizedReason == 'insufficient_scope' ||
          normalizedMessage.contains('insufficient authentication scopes') ||
          normalizedMessage.contains('insufficient permissions')) {
        userMessage =
            'Google Drive access was not granted to Novyn. Open Backup & Restore, reconnect the Google backup account, and allow access to Novyn’s app-data folder.';
      } else if (normalizedReason == 'storagequotaexceeded' ||
          normalizedReason == 'quotaexceeded') {
        userMessage =
            'This Google account has no available Drive storage for the backup.';
      } else if (normalizedReason == 'userratelimitexceeded' ||
          normalizedReason == 'ratelimitexceeded' ||
          normalizedReason == 'dailylimitexceeded') {
        userMessage =
            'Google Drive is temporarily limiting backup requests. Wait a little and retry.';
      } else if (normalizedReason == 'appnotauthorizedtofile') {
        userMessage =
            'Novyn cannot access this backup with the currently connected Google app account. Reconnect the original Google backup account and retry.';
      } else {
        final diagnostic = [
          if (reason.isNotEmpty) 'Reason: $reason.',
          if (message.isNotEmpty) message,
          if (status.isNotEmpty) 'Google status: $status.',
        ].join(' ');
        userMessage =
            'Google Drive denied the request. Reconnect the backup account and verify that Drive API and app-data access are enabled. $diagnostic';
      }
    } else if (statusCode == 404) {
      userMessage =
          'The existing Novyn backup could not be found in Google Drive. Reconnect the Google account and try again.';
    } else if (statusCode == 429) {
      userMessage =
          'Google Drive is temporarily rate-limiting backups. Wait a little and retry.';
    } else if (statusCode >= 500) {
      userMessage =
          'Google Drive is temporarily unavailable ($statusCode). Check your connection and retry.';
    } else {
      userMessage =
          'Google Drive could not $action ($statusCode). ${message.isEmpty ? 'Please retry.' : message}';
    }

    return GoogleDriveBackupException(
      statusCode: statusCode,
      reason: reason,
      message: userMessage,
    );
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
      throw _driveException(response.statusCode, response.body, action: 'list Novyn backups');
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
  static Future<GoogleDriveBackupInfo?> findAvailableBackup({
    bool surfacePermissionErrors = false,
  }) async {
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
    } on GoogleDriveBackupException catch (error) {
      // Ordinary background checks stay silent. Login can surface a 403 so
      // users can distinguish a missing scope from a disabled Drive API.
      debugPrint('[NovynBackup] Silent Drive restore check skipped: $error');
      if (surfacePermissionErrors && error.statusCode == 403) rethrow;
      return null;
    } catch (error) {
      // A missing Google account or offline device should not interrupt login.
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
    if (encryptedBackup.isEmpty) {
      throw const FormatException('The encrypted backup is empty.');
    }
    final metadata = jsonEncode({
      'name': _fileName,
      if (existing == null) 'parents': ['appDataFolder'],
      'mimeType': 'application/octet-stream',
    });
    final uploadPath = existing == null
        ? '/upload/drive/v3/files'
        : '/upload/drive/v3/files/${Uri.encodeComponent(existing['id'].toString())}';
    final initiationUri = Uri.https(
      'www.googleapis.com',
      uploadPath,
      {'uploadType': 'resumable', 'fields': 'id,name,modifiedTime'},
    );
    final initiation = existing == null
        ? await http.post(
            initiationUri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json; charset=UTF-8',
              'X-Upload-Content-Type': 'application/octet-stream',
              'X-Upload-Content-Length': encryptedBackup.length.toString(),
            },
            body: metadata,
          ).timeout(const Duration(seconds: 30))
        : await http.patch(
            initiationUri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json; charset=UTF-8',
              'X-Upload-Content-Type': 'application/octet-stream',
              'X-Upload-Content-Length': encryptedBackup.length.toString(),
            },
            body: metadata,
          ).timeout(const Duration(seconds: 30));
    if (initiation.statusCode < 200 || initiation.statusCode >= 300) {
      throw _driveException(
        initiation.statusCode,
        initiation.body,
        action: 'start the encrypted backup upload',
      );
    }

    final location = initiation.headers['location'];
    final sessionUri = location == null ? null : Uri.tryParse(location);
    if (sessionUri == null ||
        sessionUri.scheme != 'https' ||
        !(sessionUri.host == 'googleapis.com' ||
            sessionUri.host.endsWith('.googleapis.com'))) {
      throw StateError('Google Drive did not return a valid resumable upload session.');
    }

    // Drive's multipart endpoint is intended for small files (up to 5 MB).
    // Backups can be much larger, so upload in resumable 1 MB chunks. A 1 MB
    // chunk is a multiple of Drive's required 256 KB granularity.
    const chunkSize = 1024 * 1024;
    final totalBytes = encryptedBackup.length;
    var sentBytes = 0;
    onProgress?.call(0, totalBytes);
    while (sentBytes < totalBytes) {
      checkCancelled?.call();
      final end = (sentBytes + chunkSize).clamp(0, totalBytes).toInt();
      final response = await http.put(
        sessionUri,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/octet-stream',
          'Content-Length': (end - sentBytes).toString(),
          'Content-Range': 'bytes $sentBytes-${end - 1}/$totalBytes',
        },
        body: encryptedBackup.sublist(sentBytes, end),
      ).timeout(const Duration(minutes: 3));

      if (response.statusCode == 308) {
        final range = response.headers['range'];
        final match = range == null
            ? null
            : RegExp(r'bytes=0-(\\d+)').firstMatch(range);
        if (match == null) {
          throw StateError('Google Drive did not confirm the uploaded backup chunk.');
        }
        final acknowledged = int.parse(match.group(1)!) + 1;
        if (acknowledged <= sentBytes || acknowledged > end) {
          throw StateError('Google Drive returned an invalid upload progress range.');
        }
        sentBytes = acknowledged;
        onProgress?.call(sentBytes, totalBytes);
        await Future<void>.delayed(Duration.zero);
        continue;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint('[NovynBackup] Drive upload failed: ${response.statusCode} ${response.body}');
        throw _driveException(
          response.statusCode,
          response.body,
          action: 'save the encrypted backup',
        );
      }
      sentBytes = end;
      onProgress?.call(sentBytes, totalBytes);
      if (sentBytes < totalBytes) {
        throw StateError('Google Drive ended the backup upload before all data was sent.');
      }
      checkCancelled?.call();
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
      throw _driveException(response.statusCode, response.body, action: 'download the backup');
    }
    if (response.bodyBytes.length > 100 * 1024 * 1024) {
      throw const FormatException('The Drive backup is larger than 100 MB.');
    }
    return response.bodyBytes;
  }
}
