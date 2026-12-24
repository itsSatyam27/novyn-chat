import 'package:flutter/foundation.dart';
import '../models/user_model.dart';
import '../utils/presence_state.dart';

/// Contacts from the same Socket.IO backend used by Novyn web.
class BackendContacts extends ChangeNotifier {
  List<UserModel> friends = [];
  List<UserModel> discovered = [];
  List<String> requests = [];
  Set<String> sentRequests = {};
  bool _hasAuthoritativeFriendSnapshot = false;

  bool get hasAuthoritativeFriendSnapshot => _hasAuthoritativeFriendSnapshot;

  static UserModel userFromMap(Map data) {
    final username = data['username']?.toString() ?? '';
    final reportedPresence = data['presence']?.toString();
    final online = isPresenceOnline(data['online'] == true, reportedPresence);
    return UserModel(
      uid: username,
      username: username,
      name: data['displayName']?.toString() ?? username,
      email: '',
      bio: data['bio']?.toString() ?? '',
      createdAt: DateTime.tryParse(data['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      isOnline: online,
      status: normalizePresenceLabel(reportedPresence, isOnline: online),
      lastSeen: DateTime.tryParse(data['lastSeenAt']?.toString() ?? ''),
      photoUrl: data['avatarId']?.toString() ?? '',
      canMessage: data['canMessage'] == true,
      messageUnavailableReason: data['messageUnavailableReason']?.toString() ?? '',
    );
  }

  void applyEvent(String event, dynamic payload) {
    final data = payload is Map ? payload : <String, dynamic>{};
    switch (event) {
      case 'register_success':
      case 'init':
        _hasAuthoritativeFriendSnapshot = true;
        requests = _names(data['requests']);
        sentRequests = _names(data['sentRequests']).toSet();
        friends = _users(data['friends'], excludeGroups: true);
        break;
      case 'friend_list':
      case 'friend_list_updated':
        _hasAuthoritativeFriendSnapshot = true;
        friends = _users(payload is List ? payload : data['friends'],
            excludeGroups: true);
        sentRequests.removeWhere((name) => friends
            .any((user) => user.username.toLowerCase() == name.toLowerCase()));
        break;
      case 'requests_updated':
        requests = _names(data['requests']);
        break;
      case 'discover_online':
        discovered = _users(data['users']);
        break;
      case 'friend_request_sent':
        final name = data['to']?.toString();
        if (name != null) sentRequests.add(name);
        break;
      case 'friend_request_cancelled':
        final name = data['to']?.toString().toLowerCase();
        sentRequests.removeWhere((user) => user.toLowerCase() == name);
        break;
      case 'user_status':
        final hasLastSeenAt = data.containsKey('lastSeenAt');
        final lastSeenAt = DateTime.tryParse(data['lastSeenAt']?.toString() ?? '');
        final hasAvatarId = data.containsKey('avatarId');
        updateStatus(
          data['username']?.toString() ?? '',
          data['online'] == true,
          presence: data['presence']?.toString(),
          lastSeenAt: lastSeenAt,
          clearLastSeen: hasLastSeenAt && lastSeenAt == null,
          photoUrl: hasAvatarId ? data['avatarId']?.toString() ?? '' : null,
        );
        return;
      default:
        return;
    }
    notifyListeners();
  }

  void renameUser(String oldUsername, String newUsername) {
    final oldKey = oldUsername.trim().toLowerCase();
    final nextName = newUsername.trim();
    if (oldKey.isEmpty || nextName.isEmpty) return;
    UserModel rename(UserModel user) => user.username.toLowerCase() == oldKey
        ? user.copyWith(username: nextName)
        : user;
    friends = friends.map(rename).toList();
    discovered = discovered.map(rename).toList();
    requests = requests.map((name) => name.toLowerCase() == oldKey ? nextName : name).toList();
    sentRequests = sentRequests.map((name) => name.toLowerCase() == oldKey ? nextName : name).toSet();
    notifyListeners();
  }

  void updateProfile(Map<String, dynamic> data) {
    final username = data['username']?.toString().trim() ?? '';
    if (username.isEmpty) return;
    final displayName = data['displayName']?.toString();
    final bio = data['bio']?.toString();
    final avatarId = data['avatarId']?.toString();
    UserModel patch(UserModel user) => user.username.toLowerCase() == username.toLowerCase()
        ? user.copyWith(name: displayName, bio: bio, photoUrl: avatarId)
        : user;
    friends = friends.map(patch).toList();
    discovered = discovered.map(patch).toList();
    notifyListeners();
  }

  void updateStatus(
    String username,
    bool online, {
    String? presence,
    DateTime? lastSeenAt,
    bool clearLastSeen = false,
    String? photoUrl,
  }) {
    UserModel update(UserModel user) {
      if (user.username.toLowerCase() != username.toLowerCase()) return user;
      final normalizedOnline = isPresenceOnline(online, presence);
      final nextStatus = presence == null
          ? (normalizedOnline
              ? (user.status == 'offline' ? 'online' : user.status)
              : 'offline')
          : normalizePresenceLabel(presence, isOnline: normalizedOnline);
      return user.copyWith(
        isOnline: normalizedOnline,
        status: nextStatus,
        lastSeen: lastSeenAt,
        clearLastSeen: clearLastSeen,
        photoUrl: photoUrl,
      );
    }

    // Presence events are broadcast for every account, not only friends.
    // Keep the Discover directory in sync so online badges and sorting update live.
    friends = friends.map(update).toList();
    discovered = discovered.map(update).toList();
    notifyListeners();
  }

  UserModel? findUser(String username) {
    for (final user in [...friends, ...discovered]) {
      if (user.username.toLowerCase() == username.toLowerCase()) return user;
    }
    return null;
  }

  void clear() {
    _hasAuthoritativeFriendSnapshot = false;
    friends = [];
    discovered = [];
    requests = [];
    sentRequests = {};
    notifyListeners();
  }

  static List<String> _names(dynamic values) =>
      values is List ? values.map((value) => value.toString()).toList() : [];

  static List<UserModel> _users(dynamic values, {bool excludeGroups = false}) {
    if (values is! List) return [];
    return values
        .whereType<Map>()
        .where((data) {
          if (!excludeGroups) return true;
          final groupId = data['groupId']?.toString().trim() ?? '';
          return data['kind'] != 'group' && groupId.isEmpty;
        })
        .map(userFromMap)
        .where((user) => user.username.isNotEmpty)
        .toList();
  }
}
