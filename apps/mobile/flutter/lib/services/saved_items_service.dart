import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A lightweight, account-scoped pointer to a real message in the local chat
/// database. Message content stays in the chat store; this only records which
/// message the user chose to keep.
class SavedMessageReference {
  const SavedMessageReference({
    required this.messageId,
    required this.chatId,
    required this.isGroup,
    required this.peerUid,
    required this.peerUsername,
    required this.peerName,
    required this.peerPhotoUrl,
    required this.savedAt,
  });

  final String messageId;
  final String chatId;
  final bool isGroup;
  final String peerUid;
  final String peerUsername;
  final String peerName;
  final String peerPhotoUrl;
  final DateTime savedAt;

  String get key => '${chatId.trim()}::${messageId.trim()}';

  Map<String, dynamic> toJson() => {
        'messageId': messageId,
        'chatId': chatId,
        'isGroup': isGroup,
        'peerUid': peerUid,
        'peerUsername': peerUsername,
        'peerName': peerName,
        'peerPhotoUrl': peerPhotoUrl,
        'savedAt': savedAt.toIso8601String(),
      };

  factory SavedMessageReference.fromJson(Map<String, dynamic> json) {
    return SavedMessageReference(
      messageId: json['messageId']?.toString() ?? '',
      chatId: json['chatId']?.toString() ?? '',
      isGroup: json['isGroup'] == true,
      peerUid: json['peerUid']?.toString() ?? '',
      peerUsername: json['peerUsername']?.toString() ?? '',
      peerName: json['peerName']?.toString() ?? '',
      peerPhotoUrl: json['peerPhotoUrl']?.toString() ?? '',
      savedAt: DateTime.tryParse(json['savedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

class SavedItemsService {
  SavedItemsService._();

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static const _keyPrefix = 'novyn_saved_message_refs_v1_';

  static String _key(String username) =>
      '$_keyPrefix${Uri.encodeComponent(username.trim().toLowerCase())}';

  static Future<List<SavedMessageReference>> load(String username) async {
    if (username.trim().isEmpty) return const <SavedMessageReference>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(username));
      if (raw == null || raw.isEmpty) return const <SavedMessageReference>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <SavedMessageReference>[];
      final unique = <String, SavedMessageReference>{};
      for (final value in decoded) {
        if (value is! Map) continue;
        try {
          final reference = SavedMessageReference.fromJson(
            Map<String, dynamic>.from(value),
          );
          if (reference.messageId.isEmpty || reference.chatId.isEmpty) continue;
          unique[reference.key] = reference;
        } catch (_) {
          // Skip one malformed pointer without hiding the rest of the list.
        }
      }
      final items = unique.values.toList()
        ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
      return List<SavedMessageReference>.unmodifiable(items);
    } catch (_) {
      return const <SavedMessageReference>[];
    }
  }

  /// Returns true only when a new saved reference was added.
  static Future<bool> save({
    required String username,
    required String messageId,
    required String chatId,
    required bool isGroup,
    required String peerUid,
    required String peerUsername,
    required String peerName,
    required String peerPhotoUrl,
  }) async {
    if (username.trim().isEmpty ||
        messageId.trim().isEmpty ||
        chatId.trim().isEmpty) {
      return false;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = await load(username);
      final reference = SavedMessageReference(
        messageId: messageId.trim(),
        chatId: chatId.trim(),
        isGroup: isGroup,
        peerUid: peerUid,
        peerUsername: peerUsername,
        peerName: peerName,
        peerPhotoUrl: peerPhotoUrl,
        savedAt: DateTime.now(),
      );
      if (existing.any((item) => item.key == reference.key)) return false;
      await prefs.setString(
        _key(username),
        jsonEncode([reference, ...existing].map((item) => item.toJson()).toList()),
      );
      revision.value++;
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> remove(
    String username,
    SavedMessageReference reference,
  ) async {
    if (username.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = await load(username);
      final remaining = existing
          .where((item) => item.key != reference.key)
          .toList(growable: false);
      if (remaining.length != existing.length) {
        await prefs.setString(
          _key(username),
          jsonEncode(remaining.map((item) => item.toJson()).toList()),
        );
        revision.value++;
      }
    } catch (_) {
      // A preferences failure should never interrupt chat interactions.
    }
  }
}
