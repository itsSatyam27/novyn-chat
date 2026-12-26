"use strict";

function normalizeKey(value) {
  return String(value || "").trim().toLowerCase();
}

function parseTimestamp(value) {
  const parsed = Date.parse(value || "");
  return Number.isFinite(parsed) ? parsed : null;
}

function buildProfileActivityEvents({
  userKey,
  user,
  conversations,
  groups,
  users,
  now = Date.now(),
  limit = 1500,
}) {
  const ownerKey = normalizeKey(userKey);
  if (!ownerKey || !user) return [];

  const events = [];
  const seenIds = new Set();
  const add = (event) => {
    if (!event.id || seenIds.has(event.id)) return;
    const timestamp = parseTimestamp(event.createdAt);
    if (timestamp === null || timestamp > now) return;
    seenIds.add(event.id);
    events.push({ ...event, createdAt: new Date(timestamp).toISOString() });
  };

  // New activity is durably recorded on the account. These bounded records
  // survive chat retention cleanup; legacy records below backfill what is still
  // available in the existing conversation, call and social snapshots.
  for (const stored of Array.isArray(user.activityEvents) ? user.activityEvents : []) {
    const type = String(stored?.type || "");
    if (!["message", "call", "friend", "group"].includes(type)) continue;
    add({
      id: String(stored.id || ""),
      type,
      title: String(stored.title || "Activity").slice(0, 100),
      description: String(stored.description || "").slice(0, 120),
      createdAt: stored.createdAt,
    });
  }

  // Messages remain the source of truth for legacy chat activity. Do not copy
  // bodies, encrypted payloads, attachment URLs, or other private content.
  for (const messages of conversations?.values?.() || []) {
    if (!Array.isArray(messages)) continue;
    for (const message of messages) {
      if (!message || message.localFirst === true || message.deletedAt ||
          message.messageRequestStatus === "pending" ||
          String(message.text || "").startsWith("__call_log__:")) continue;
      const createdAt = message.timestamp;
      const timestamp = parseTimestamp(createdAt);
      if (timestamp === null || timestamp > now) continue;
      const expiry = parseTimestamp(message.expiresAt);
      if (expiry !== null && expiry <= now) continue;

      const fromKey = normalizeKey(message.fromKey);
      const toKey = normalizeKey(message.toKey);
      const isGroup = String(message.toType || "").toLowerCase() === "group";
      let description = "";
      if (isGroup) {
        const groupId = String(message.groupId || message.toKey || "").trim();
        const group = groups?.get?.(groupId);
        const memberSince = group?.memberSince && typeof group.memberSince === "object"
          ? group.memberSince[ownerKey]
          : null;
        if (!group || (!group.members?.has?.(ownerKey) && !memberSince)) continue;
        description = String(group.name || "Group chat").trim();
      } else {
        if (fromKey !== ownerKey && toKey !== ownerKey) continue;
        const peerKey = fromKey === ownerKey ? toKey : fromKey;
        if (!peerKey || peerKey === ownerKey) continue;
        const peer = users?.get?.(peerKey);
        description = "@" + (peer?.username || peerKey);
      }

      add({
        id: "message:" + String(message.id || message.messageId || timestamp),
        type: "message",
        title: isGroup
          ? (fromKey === ownerKey ? "Sent a group message" : "Received a group message")
          : (fromKey === ownerKey ? "Sent a message" : "Received a message"),
        description,
        createdAt,
      });
    }
  }

  // Call logs are already persisted per account and contain only call metadata.
  for (const call of Array.isArray(user.callLogs) ? user.callLogs : []) {
    const callerKey = normalizeKey(call?.callerId);
    const receiverKey = normalizeKey(call?.receiverId);
    if (callerKey !== ownerKey && receiverKey !== ownerKey) continue;
    const peerKey = callerKey === ownerKey ? receiverKey : callerKey;
    if (!peerKey || peerKey === ownerKey) continue;
    const status = String(call.status || "outgoing").toLowerCase();
    const direction = status === "missed"
      ? "Missed"
      : callerKey === ownerKey ? "Outgoing" : "Incoming";
    const media = String(call.type || "voice").toLowerCase() === "video" ? "Video" : "Voice";
    const peer = users?.get?.(peerKey);
    add({
      id: "call:" + String(call.callId || call.createdAt || peerKey),
      type: "call",
      title: direction + " " + media.toLowerCase() + " call",
      description: "@" + (peer?.username || peerKey),
      createdAt: call.createdAt,
    });
  }

  // Friend connections have a durable timestamp on both users.
  for (const rawFriendKey of user.friends || []) {
    const friendKey = normalizeKey(rawFriendKey);
    if (!friendKey) continue;
    const peer = users?.get?.(friendKey);
    add({
      id: "friend:" + ownerKey + ":" + friendKey,
      type: "friend",
      title: "Connected with a friend",
      description: "@" + (peer?.username || friendKey),
      createdAt: user.friendSince?.[friendKey],
    });
  }

  // Group member join timestamps are persisted with the group record.
  for (const group of groups?.values?.() || []) {
    const memberSince = group?.memberSince && typeof group.memberSince === "object"
      ? group.memberSince[ownerKey]
      : null;
    // Legacy groups did not record join times. The creation date is safe only
    // for the owner; never invent a join date for members added later.
    const joinedAt = memberSince || (
      normalizeKey(group?.ownerKey) === ownerKey ? group?.createdAt : null
    );
    if (!joinedAt) continue;
    add({
      id: "group:" + String(group.id || "") + ":" + ownerKey,
      type: "group",
      title: "Joined a group",
      description: String(group.name || "Group chat").trim(),
      createdAt: joinedAt,
    });
  }

  events.sort((a, b) => Date.parse(b.createdAt) - Date.parse(a.createdAt));
  const safeLimit = Math.max(1, Math.min(3000, Math.floor(Number(limit) || 1500)));
  return events.slice(0, safeLimit);
}

module.exports = { buildProfileActivityEvents };
