import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'backup_progress.dart';
import 'local_db_service.dart';
import 'message_encryption_service.dart';
import 'media_storage_service.dart';


class ChatBackupSelection {
  const ChatBackupSelection({
    this.contacts = true,
    this.callHistory = true,
    this.photos = true,
    this.videos = true,
    this.audio = true,
    this.documents = true,
  });

  final bool contacts;
  final bool callHistory;
  final bool photos;
  final bool videos;
  final bool audio;
  final bool documents;

  ChatBackupSelection copyWith({
    bool? contacts,
    bool? callHistory,
    bool? photos,
    bool? videos,
    bool? audio,
    bool? documents,
  }) {
    return ChatBackupSelection(
      contacts: contacts ?? this.contacts,
      callHistory: callHistory ?? this.callHistory,
      photos: photos ?? this.photos,
      videos: videos ?? this.videos,
      audio: audio ?? this.audio,
      documents: documents ?? this.documents,
    );
  }

  Map<String, dynamic> toJson() => {
        'contacts': contacts,
        'callHistory': callHistory,
        'photos': photos,
        'videos': videos,
        'audio': audio,
        'documents': documents,
      };

  factory ChatBackupSelection.fromJson(dynamic value) {
    if (value is! Map) return const ChatBackupSelection();
    return ChatBackupSelection(
      contacts: value['contacts'] != false,
      callHistory: value['callHistory'] != false,
      photos: value['photos'] != false,
      videos: value['videos'] != false,
      audio: value['audio'] != false,
      documents: value['documents'] != false,
    );
  }

  bool includesAttachment(Map<String, dynamic> attachment) {
    final kind = (attachment['kind'] ?? attachment['type'] ?? '')
        .toString()
        .toLowerCase();
    final mime = (attachment['mime'] ?? attachment['mimeType'] ?? '')
        .toString()
        .toLowerCase();
    final name = (attachment['name'] ?? '').toString().toLowerCase();
    final hint = '$kind $mime $name';
    final extension = name.contains('.')
        ? name.substring(name.lastIndexOf('.') + 1)
        : '';

    if (hint.contains('image/') || kind.contains('image') ||
        const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic', 'bmp'}
            .contains(extension)) {
      return photos;
    }
    if (hint.contains('video/') || kind.contains('video') ||
        const {'mp4', 'mov', 'm4v', 'mkv', 'webm', 'avi'}
            .contains(extension)) {
      return videos;
    }
    if (hint.contains('audio/') || kind.contains('audio') ||
        kind.contains('voice') ||
        const {'mp3', 'm4a', 'wav', 'aac', 'ogg', 'opus', 'flac'}
            .contains(extension)) {
      return audio;
    }
    return documents;
  }
}

class _MediaBackupReport {
  const _MediaBackupReport({
    required this.included,
    required this.unavailable,
    required this.overLimit,
  });

  final int included;
  final int unavailable;
  final int overLimit;

  Map<String, int> toJson() => {
        'included': included,
        'unavailable': unavailable,
        'overLimit': overLimit,
      };

  String get userMessage {
    final skipped = unavailable + overLimit;
    if (skipped == 0) return '';
    return ' Included $included attachment(s); skipped $unavailable unavailable '
        'and $overLimit over the 45 MB media limit.';
  }
}

class ChatBackupService {
  static const _iterations = 210000;
  static const _maxBackupBytes = 100 * 1024 * 1024;
  // The JSON envelope base64-encodes media, then the AES ciphertext is
  // base64-encoded too. Keep raw media below 45 MB to stay under the 100 MB
  // Drive/file envelope limit after both expansions and metadata.
  static const _maxMediaBytes = 45 * 1024 * 1024;
  static const _selectionPrefix = 'novyn_chat_backup_selection_v1_';
  static String _lastMediaBackupSummary = '';
  static String get lastMediaBackupSummary => _lastMediaBackupSummary;
  static final _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _iterations,
    bits: 256,
  );

  static Future<bool> exportBackup({
    required String username,
    required String password,
    required MessageEncryptionService encryption,
    ChatBackupSelection? selection,
    BackupProgressCallback? onProgress,
    BackupCancellationCheck? checkCancelled,
  }) async {
    if (password.length < 8) {
      throw const FormatException('Use a backup password with at least 8 characters.');
    }
    final envelope = await createEncryptedBackup(
      username: username,
      password: password,
      encryption: encryption,
      selection: selection,
      onProgress: onProgress,
      checkCancelled: checkCancelled,
    );
    checkCancelled?.call();
    onProgress?.call('Saving encrypted backup to Downloads', 95);
    final temporaryDirectory = await getTemporaryDirectory();
    final temporaryFile = File(
      '${temporaryDirectory.path}/novyn-chat-backup-${DateTime.now().microsecondsSinceEpoch}.json',
    );
    try {
      await temporaryFile.writeAsBytes(envelope, flush: true);
      checkCancelled?.call();
      return await MediaStorageService.exportToDevice(
        temporaryFile,
        'file',
        filename: 'novyn-chat-backup.json',
        mimeType: 'application/json',
      );
    } finally {
      if (await temporaryFile.exists()) {
        await temporaryFile.delete();
      }
    }
  }

  static Future<Uint8List> createEncryptedBackup({
    required String username,
    required String password,
    required MessageEncryptionService encryption,
    ChatBackupSelection? selection,
    BackupProgressCallback? onProgress,
    BackupCancellationCheck? checkCancelled,
  }) async {
    if (password.length < 8) {
      throw const FormatException('Use a backup password with at least 8 characters.');
    }
    _lastMediaBackupSummary = '';
    checkCancelled?.call();
    onProgress?.call('Reading your chats', 5);
    final data = await LocalDbService.exportChatBackupData();
    checkCancelled?.call();
    final activeAccountId = await LocalDbService.getAccountScope();
    if (data['username']?.toString().toLowerCase() != username.trim().toLowerCase() ||
        activeAccountId == null ||
        activeAccountId.isEmpty ||
        data['accountId']?.toString().trim().toLowerCase() !=
            activeAccountId.trim().toLowerCase()) {
      throw const FormatException('The active local chat account does not match the signed-in account.');
    }
    final selected = selection ?? await loadSelection(username);
    data['backupOptions'] = selected.toJson();
    if (!selected.contacts) data['users'] = <dynamic>[];
    if (!selected.callHistory) data['callLogs'] = <dynamic>[];
    final mediaReport = await _includeMedia(
      data,
      selection: selected,
      onProgress: onProgress,
      checkCancelled: checkCancelled,
    );
    _lastMediaBackupSummary = mediaReport.userMessage;
    if (mediaReport.unavailable > 0 || mediaReport.overLimit > 0) {
      data['mediaBackupSummary'] = mediaReport.toJson();
    }
    checkCancelled?.call();
    onProgress?.call('Securing conversation keys', 62);
    data['messageKeys'] = await encryption.exportBackupKeys(username);
    checkCancelled?.call();
    onProgress?.call('Encrypting your backup', 70);
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final nonce = List<int>.generate(12, (_) => random.nextInt(256));
    final key = await _pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(jsonEncode(data)),
      secretKey: key,
      nonce: nonce,
    );
    final envelope = jsonEncode({
      'format': 'novyn-chat-backup',
      'version': 1,
      'iterations': _iterations,
      'username': username.trim().toLowerCase(),
      'accountId': activeAccountId.trim().toLowerCase(),
      'salt': base64Encode(salt),
      'iv': base64Encode(nonce),
      'ciphertext': base64Encode([...box.cipherText, ...box.mac.bytes]),
    });
    if (utf8.encode(envelope).length > _maxBackupBytes) {
      throw const FormatException(
        'This backup is larger than 100 MB. Remove some media and try again.',
      );
    }
    checkCancelled?.call();
    onProgress?.call('Encrypted backup ready', 82);
    return Uint8List.fromList(utf8.encode(envelope));
  }

  static Future<_MediaBackupReport> _includeMedia(
    Map<String, dynamic> data, {
    required ChatBackupSelection selection,
    BackupProgressCallback? onProgress,
    BackupCancellationCheck? checkCancelled,
  }) async {
    final messages = data['messages'];
    if (messages is! List) {
      onProgress?.call('Preparing backup contents', 56);
      return const _MediaBackupReport(
        included: 0,
        unavailable: 0,
        overLimit: 0,
      );
    }
    final mediaFiles = <String, dynamic>{};
    var totalBytes = 0;
    var unavailable = 0;
    var overLimit = 0;
    for (var index = 0; index < messages.length; index++) {
      checkCancelled?.call();
      final raw = messages[index];
      onProgress?.call(
        'Preparing attachments',
        12 + (((index + 1) / (messages.isEmpty ? 1 : messages.length)) * 44).round(),
      );
      if (raw is! Map || raw['attachment'] is! Map) continue;
      final message = Map<String, dynamic>.from(raw);
      final attachment = Map<String, dynamic>.from(message['attachment'] as Map);
      if (!selection.includesAttachment(attachment)) continue;
      final messageId = message['id']?.toString() ?? '';
      if (messageId.isEmpty) continue;
      final filename = attachment['name']?.toString() ?? 'attachment';
      Uint8List? bytes;
      final cachedPath = attachment['backupLocalPath']?.toString() ?? '';
      if (cachedPath.isNotEmpty) {
        try {
          final cachedFile = File(cachedPath);
          if (await cachedFile.exists()) {
            bytes = await cachedFile.readAsBytes();
          }
        } catch (_) {
          // A stale local cache must not block the rest of the backup.
          bytes = null;
        }
      }
      if (bytes == null || bytes.isEmpty) {
        final url = attachment['url']?.toString() ?? '';
        if (url.isEmpty) {
          unavailable++;
          continue;
        }
        try {
          bytes = await ApiService.downloadMediaBytes(url);
        } on BackupCancelledException {
          rethrow;
        } catch (_) {
          // One expired/deleted attachment should not discard chats or other
          // media that can still be exported successfully.
          unavailable++;
          continue;
        }
      }
      checkCancelled?.call();
      if (bytes.isEmpty) {
        unavailable++;
        continue;
      }
      if (bytes.length > _maxMediaBytes - totalBytes) {
        overLimit++;
        continue;
      }
      totalBytes += bytes.length;
      mediaFiles[messageId] = {
        'name': filename,
        'mime': attachment['mime']?.toString() ?? 'application/octet-stream',
        'bytes': base64Encode(bytes),
      };
    }
    data['mediaFiles'] = mediaFiles;
    onProgress?.call('Attachments prepared', 56);
    checkCancelled?.call();
    return _MediaBackupReport(
      included: mediaFiles.length,
      unavailable: unavailable,
      overLimit: overLimit,
    );
  }


  static String _selectionKey(String username) =>
      '$_selectionPrefix${_safeName(username.trim().toLowerCase())}';

  static Future<ChatBackupSelection> loadSelection(String username) async {
    final owner = username.trim().toLowerCase();
    if (owner.isEmpty) return const ChatBackupSelection();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_selectionKey(owner));
    if (raw == null || raw.isEmpty) return const ChatBackupSelection();
    try {
      return ChatBackupSelection.fromJson(jsonDecode(raw));
    } catch (_) {
      return const ChatBackupSelection();
    }
  }

  static Future<void> saveSelection(
    String username,
    ChatBackupSelection selection,
  ) async {
    final owner = username.trim().toLowerCase();
    if (owner.isEmpty) {
      throw ArgumentError.value(username, 'username', 'Account is required.');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_selectionKey(owner), jsonEncode(selection.toJson()));
  }

  static Future<Uint8List?> pickBackupFileBytes() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
      allowMultiple: false,
    );
    if (picked == null || picked.files.isEmpty) return null;
    final bytes = picked.files.single.bytes;
    if (bytes == null || bytes.isEmpty || bytes.length > _maxBackupBytes) {
      throw const FormatException('Backup file is missing or larger than 100 MB.');
    }
    return bytes;
  }

  static Future<Map<String, int>?> restoreBackup({
    required String username,
    required String password,
    required MessageEncryptionService encryption,
    List<String> previousUsernames = const <String>[],
  }) async {
    final bytes = await pickBackupFileBytes();
    if (bytes == null) return null;
    return restoreBackupBytes(
      bytes: bytes,
      username: username,
      password: password,
      encryption: encryption,
      previousUsernames: previousUsernames,
    );
  }

  static Future<Map<String, int>> restoreBackupBytes({
    required Uint8List bytes,
    required String username,
    required String password,
    required MessageEncryptionService encryption,
    List<String> previousUsernames = const <String>[],
  }) async {
    if (bytes.length > 100 * 1024 * 1024) {
      throw const FormatException('Backup file is larger than 100 MB.');
    }
    final envelope = jsonDecode(utf8.decode(bytes));
    if (envelope is! Map ||
        envelope['format'] != 'novyn-chat-backup' ||
        envelope['version'] != 1 ||
        envelope['iterations'] != _iterations) {
      throw const FormatException('This is not a supported Novyn chat backup.');
    }
    final activeOwner = username.trim().toLowerCase();
    final activeAccountId = (await LocalDbService.getAccountScope())
            ?.trim()
            .toLowerCase() ??
        '';
    if (activeAccountId.isEmpty) {
      throw const FormatException('No active Novyn account is associated with this device.');
    }
    final backupOwner = envelope['username']?.toString().trim().toLowerCase() ?? '';
    final backupAccountId =
        envelope['accountId']?.toString().trim().toLowerCase() ?? '';
    final allowedOwners = <String>{
      activeOwner,
      ...previousUsernames.map((value) => value.trim().toLowerCase()),
    }..removeWhere((value) => value.isEmpty);
    if (backupAccountId.isNotEmpty) {
      if (backupAccountId != activeAccountId) {
        throw const FormatException('This backup belongs to a different Novyn account.');
      }
    } else if (!allowedOwners.contains(backupOwner)) {
      // Legacy backups predate immutable account IDs; only accept their former
      // public handles when the authenticated server verifies the alias.
      throw const FormatException('This backup belongs to a different Novyn account.');
    }
    final salt = base64Decode(envelope['salt'] as String);
    final nonce = base64Decode(envelope['iv'] as String);
    final combined = base64Decode(envelope['ciphertext'] as String);
    if (salt.length != 16 || nonce.length != 12 || combined.length < 16) {
      throw const FormatException('The backup file is damaged.');
    }
    final key = await _pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final secretBox = SecretBox(
      combined.sublist(0, combined.length - 16),
      nonce: nonce,
      mac: Mac(combined.sublist(combined.length - 16)),
    );
    List<int> plaintext;
    try {
      plaintext = await AesGcm.with256bits().decrypt(secretBox, secretKey: key);
    } on SecretBoxAuthenticationError {
      throw const FormatException('Incorrect backup password or damaged backup.');
    }
    final decoded = jsonDecode(utf8.decode(plaintext));
    if (decoded is! Map) {
      throw const FormatException('The backup contents are invalid.');
    }
    final data = Map<String, dynamic>.from(decoded);
    if (data['username']?.toString().trim().toLowerCase() != backupOwner) {
      throw const FormatException('The backup contents belong to a different Novyn account.');
    }
    final dataAccountId =
        data['accountId']?.toString().trim().toLowerCase() ?? '';
    if (backupAccountId.isNotEmpty &&
        dataAccountId.isNotEmpty &&
        dataAccountId != backupAccountId) {
      throw const FormatException('The backup contents belong to a different Novyn account.');
    }
    // New backups are bound to the stable account ID. Legacy username-only
    // backups are rebound only after the authenticated alias check above.
    data['username'] = activeAccountId;
    data['accountId'] = activeAccountId;
    final rawMessages = data['messages'];
    final rawChats = data['chats'];
    final rawUsers = data['users'];
    final rawCallLogs = data['callLogs'];
    final rawMedia = data['mediaFiles'];
    final keyBackup = data['messageKeys'];
    if (rawMessages is! List ||
        rawChats is! List ||
        rawUsers is! List ||
        rawMessages.length > 200000 ||
        rawChats.length > 20000 ||
        rawUsers.length > 20000 ||
        (rawCallLogs != null && (rawCallLogs is! List || rawCallLogs.length > 500)) ||
        (rawMedia != null && (rawMedia is! Map || rawMedia.length > 200000)) ||
        (keyBackup != null && keyBackup is! Map)) {
      throw const FormatException('The backup contents are invalid or too large.');
    }
    var restoredKeys = 0;
    if (keyBackup is Map) {
      final normalizedKeyBackup =
          Map<String, dynamic>.from(keyBackup);
      final keyBackupOwner =
          normalizedKeyBackup['username']?.toString().trim().toLowerCase();
      if (keyBackupOwner != backupOwner &&
          keyBackupOwner != activeOwner) {
        throw const FormatException(
          'Backup encryption keys belong to a different Novyn account.',
        );
      }
      normalizedKeyBackup['username'] = activeOwner;
      restoredKeys = await encryption.importBackupKeys(
        normalizedKeyBackup,
        activeOwner,
      );
    }
    final restoredMedia = await _restoreMedia(data, username);
    final counts =
        await LocalDbService.restoreChatBackupData(data, activeAccountId);
    counts['encryptionKeys'] = restoredKeys;
    counts['mediaFiles'] = restoredMedia;
    return counts;
  }

  static Future<int> _restoreMedia(
    Map<String, dynamic> data,
    String username,
  ) async {
    final rawMedia = data['mediaFiles'];
    final rawMessages = data['messages'];
    if (rawMedia == null) return 0;
    if (rawMedia is! Map || rawMessages is! List || rawMedia.length > 200000) {
      throw const FormatException('The backup media index is invalid.');
    }
    final mediaRoot = await getApplicationDocumentsDirectory();
    final accountDir = Directory('${mediaRoot.path}/Novyn Backups/${_safeName(username)}');
    await accountDir.create(recursive: true);
    var totalBytes = 0;
    var restoredFiles = 0;
    for (var index = 0; index < rawMessages.length; index++) {
      final raw = rawMessages[index];
      if (raw is! Map || raw['id'] == null || raw['attachment'] is! Map) continue;
      final message = Map<String, dynamic>.from(raw);
      final id = message['id'].toString();
      final fileEntry = rawMedia[id];
      if (fileEntry is! Map || fileEntry['bytes'] is! String) continue;
      final bytes = base64Decode(fileEntry['bytes'] as String);
      totalBytes += bytes.length;
      if (totalBytes > _maxMediaBytes) {
        throw const FormatException('The backup contains more than 45 MB of media.');
      }
      final attachment = Map<String, dynamic>.from(message['attachment'] as Map);
      final name = _safeName(fileEntry['name']?.toString() ?? 'attachment');
      final target = File('${accountDir.path}/${_safeName(id)}_$name');
      await target.writeAsBytes(bytes, flush: true);
      attachment['backupLocalPath'] = target.path;
      message['attachment'] = attachment;
      rawMessages[index] = message;
      restoredFiles++;
    }
    return restoredFiles;
  }

  static String _safeName(String value) => value
      .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
      .replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_')
      .trim()
      .replaceAll(RegExp(r'\s+'), '_');
}
