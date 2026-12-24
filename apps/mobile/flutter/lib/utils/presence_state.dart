import '../models/user_model.dart';

/// Normalizes the server's online flag against its explicit presence value.
///
/// The presence value is authoritative: an outdated or malformed
/// `online: true` must never make Offline/Invisible users appear online.
bool isPresenceOnline(bool online, String? presence) {
  final mode = presence?.trim().toLowerCase();
  return online && mode != 'offline' && mode != 'invisible';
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

/// Reconciles a persisted local chat peer with the latest server/contact
/// presence. Local chat rows are durable and can outlive the server message
/// preview, so cached profile fields must never override fresher presence or
/// privacy-filtered avatar data from the server.
UserModel reconcileCachedUserPresence({
  required UserModel cachedUser,
  UserModel? liveContact,
  Map<String, dynamic>? serverRecord,
}) {
  final hasServerPresence = serverRecord != null &&
      (serverRecord.containsKey('online') ||
          serverRecord.containsKey('presence'));

  if (hasServerPresence) {
    final reportedPresence = serverRecord['presence']?.toString();
    final isOnline = isPresenceOnline(
      serverRecord['online'] == true,
      reportedPresence,
    );
    final lastSeenRaw = serverRecord['lastSeenAt']?.toString();
    final lastSeen = DateTime.tryParse(lastSeenRaw ?? '');
    final hasLastSeen = serverRecord.containsKey('lastSeenAt');
    final hasAvatar = serverRecord.containsKey('avatarId');
    final displayName = (serverRecord['displayName'] ??
            serverRecord['name'] ??
            '')
        .toString()
        .trim();
    final bio = serverRecord['bio']?.toString();

    return cachedUser.copyWith(
      name: displayName.isNotEmpty ? displayName : cachedUser.name,
      bio: bio ?? cachedUser.bio,
      isOnline: isOnline,
      status: normalizePresenceLabel(
        reportedPresence,
        isOnline: isOnline,
      ),
      lastSeen: lastSeen,
      clearLastSeen: hasLastSeen && lastSeen == null,
      photoUrl: hasAvatar
          ? serverRecord['avatarId']?.toString() ?? ''
          : liveContact?.photoUrl ?? cachedUser.photoUrl,
    );
  }

  if (liveContact != null) {
    return cachedUser.copyWith(
      name: liveContact.name,
      bio: liveContact.bio,
      isOnline: liveContact.isOnline,
      status: liveContact.status,
      lastSeen: liveContact.lastSeen,
      clearLastSeen: liveContact.lastSeen == null,
      photoUrl: liveContact.photoUrl,
    );
  }

  return cachedUser;
}
