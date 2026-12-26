"use strict";

function safeRecord(value) {
  return value && typeof value === "object" && !Array.isArray(value) ? value : {};
}

function normalizeRetentionDays(value) {
  const days = Number(value);
  return [7, 15, 30].includes(days) ? days : 7;
}

function buildMongoUserPolicyFields(user = {}) {
  return {
    retentionDays: normalizeRetentionDays(user.retentionDays),
    friendSince: safeRecord(user.friendSince),
    disappearingMessages: safeRecord(user.disappearingMessages),
    activityEvents: Array.isArray(user.activityEvents)
      ? user.activityEvents.slice(0, 1000)
      : [],
  };
}

function buildMongoLegacyStateFields(state = {}, updatedAt = new Date()) {
  return {
    _id: "main",
    migratedToCollections: true,
    updatedAt,
    groups: Array.isArray(state.groups) ? state.groups : [],
    wallpapers: Array.isArray(state.wallpapers) ? state.wallpapers : [],
    scheduledMessages: Array.isArray(state.scheduledMessages) ? state.scheduledMessages : [],
  };
}

function buildMessageExpiryFields(message = {}) {
  const expiry = Date.parse(message.expiresAt || "");
  return Number.isFinite(expiry)
    ? { expiresAt: new Date(expiry).toISOString() }
    : {};
}

module.exports = {
  buildMongoLegacyStateFields,
  buildMongoUserPolicyFields,
  buildMessageExpiryFields,
  normalizeRetentionDays,
};