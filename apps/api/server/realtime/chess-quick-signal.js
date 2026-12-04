"use strict";

const crypto = require("node:crypto");

const QUICK_SIGNAL_TYPES = new Set(["message", "reaction"]);

function createChessQuickSignalPacket({
  from,
  displayName,
  kind,
  content,
  messageId,
  sessionId,
  now = Date.now(),
  createId = () => crypto.randomUUID(),
} = {}) {
  const sender = String(from || "").trim().toLowerCase();
  const name = String(displayName || from || "").trim().slice(0, 48);
  const signalKind = String(kind || "").trim().toLowerCase();
  const text = String(content || "")
    .replace(/[\u0000-\u001f\u007f]/g, " ")
    .trim();
  const matchMessageId = String(messageId || "").trim().slice(0, 128);
  const randomSessionId = String(sessionId || "").trim().slice(0, 128);

  if (!sender) {
    return { ok: false, message: "Please sign in again." };
  }
  if (!QUICK_SIGNAL_TYPES.has(signalKind)) {
    return { ok: false, message: "Choose a valid quick message or reaction." };
  }
  if (!text || text.length > (signalKind === "reaction" ? 16 : 120)) {
    return { ok: false, message: "Quick messages are limited to 120 characters." };
  }
  if (Boolean(matchMessageId) === Boolean(randomSessionId)) {
    return { ok: false, message: "An active Chess match is required." };
  }

  return {
    ok: true,
    packet: {
      id: createId(),
      ...(matchMessageId ? { messageId: matchMessageId } : {}),
      ...(randomSessionId ? { sessionId: randomSessionId } : {}),
      from: sender,
      displayName: name || sender,
      kind: signalKind,
      content: text,
      createdAt: now,
    },
  };
}

module.exports = { createChessQuickSignalPacket };
