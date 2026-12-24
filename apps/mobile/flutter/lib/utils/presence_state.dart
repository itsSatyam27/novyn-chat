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
