import '../models/user_model.dart';

/// Normalizes the server's online flag against its explicit presence value.
///
/// The presence value is authoritative: an outdated or malformed
/// `online: true` must never make Offline/Invisible users appear online.
bool isPresenceOnline(bool online, String? presence) {
  final mode = presence?.trim().toLowerCase();
  return online && mode != 'offline' && mode != 'invisible';
}

/// Matches a live presence event to a direct-chat preview.
///
/// Some older local chat rows keep a provider/legacy ID in [peerUid], while
/// newer server rows use the username. The peer's username is the stable
/// cross-surface identity and must also be checked.
bool isPresenceEventForChatPeer({
  required String eventUsername,
  required String peerUid,
  required String peerUsername,
}) {
  final target = eventUsername.trim().toLowerCase();
  if (target.isEmpty) return false;
  return peerUid.trim().toLowerCase() == target ||
      peerUsername.trim().toLowerCase() == target;
}

/// Produces the UI status label while preserving non-online states such as Busy.
String normalizePresenceLabel(
  String? presence, {
  required bool isOnline,
}) {
  final mode = presence?.trim().toLowerCase() ?? '';
  if (mode == 'offline' || mode == 'invisible') return 'offline';
  if (mode.isNotEmpty) return mode;
  return isOnline ? 'online' : 'offline';
}


/// Reconciles a locally cached chat peer with the authoritative friend-list
/// record. Local Hive users can retain an old `isOnline: true` value; Home
/// must never prefer it over the latest server presence snapshot.
UserModel mergeServerPresenceIntoCachedUser(
  UserModel cached,
  Map<String, dynamic>? serverPeer,
) {
  if (serverPeer == null) {
    // If the server no longer lists this direct contact, it cannot be treated
    // as online based only on a local profile cache.
    return cached.copyWith(
      isOnline: false,
      status: 'offline',
      photoUrl: '',
    );
  }

  final reportedPresence = serverPeer['presence']?.toString();
  final online = isPresenceOnline(
    serverPeer['online'] == true,
    reportedPresence,
  );
  final hasLastSeenAt = serverPeer.containsKey('lastSeenAt');
  final lastSeenAt = DateTime.tryParse(
    serverPeer['lastSeenAt']?.toString() ?? '',
  );
  final hasAvatarId = serverPeer.containsKey('avatarId');

  return cached.copyWith(
    isOnline: online,
    status: normalizePresenceLabel(reportedPresence, isOnline: online),
    lastSeen: lastSeenAt,
    clearLastSeen: hasLastSeenAt && lastSeenAt == null,
    photoUrl: hasAvatarId ? serverPeer['avatarId']?.toString() ?? '' : null,
  );
}
