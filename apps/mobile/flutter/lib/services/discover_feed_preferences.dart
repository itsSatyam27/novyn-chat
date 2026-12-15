import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stores per-account Discover visibility choices on this device.
class DiscoverFeedPreferences {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static const Map<String, bool> defaults = <String, bool>{
    'forYou': true,
    'communities': true,
    'global': true,
    'gaming': true,
    'tech': true,
    'casual': true,
  };

  static String _storageKey(String accountKey, String feedId) {
    final normalized = accountKey.trim().toLowerCase().replaceAll(
          RegExp(r'[^a-z0-9_-]'),
          '_',
        );
    final account = normalized.isEmpty ? 'guest' : normalized;
    return 'discover_feed_v1_${account}_$feedId';
  }

  static Future<Map<String, bool>> loadForAccount(String accountKey) async {
    final preferences = await SharedPreferences.getInstance();
    return <String, bool>{
      for (final entry in defaults.entries)
        entry.key: preferences.getBool(_storageKey(accountKey, entry.key)) ??
            entry.value,
    };
  }

  static Future<void> saveForAccount(
    String accountKey,
    String feedId,
    bool enabled,
  ) async {
    if (!defaults.containsKey(feedId)) {
      throw ArgumentError.value(feedId, 'feedId', 'Unknown Discover feed');
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_storageKey(accountKey, feedId), enabled);
    revision.value++;
  }
}
