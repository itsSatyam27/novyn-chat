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
