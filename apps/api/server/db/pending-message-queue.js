"use strict";

const DEFAULT_RETENTION_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_RECIPIENT_BATCH = 100;

function normalizeKey(value) {
  return String(value || "").trim().toLowerCase();
}

function createPendingMessageQueue(options = {}) {
  const collection = options.collection || null;
  const now = typeof options.now === "function" ? options.now : () => new Date();
  const retentionMs = Math.min(
    DEFAULT_RETENTION_MS,
    Math.max(60 * 1000, Number(options.retentionMs) || DEFAULT_RETENTION_MS),
  );

  function isReady() {
    return Boolean(collection);
  }

  async function enqueue({ recipientKey, senderKey, message } = {}) {
    const recipient = normalizeKey(recipientKey);
    const sender = normalizeKey(senderKey);
    const id = String(message?.id || "").trim();
    const clientTempId = String(message?.clientTempId || "").trim().slice(0, 64);
    if (!collection || !recipient || !sender || !id || !clientTempId || !message) {
      return { ok: false, reason: "invalid" };
    }

    const createdAt = new Date(message.timestamp || now());
    if (!Number.isFinite(createdAt.getTime())) {
      return { ok: false, reason: "invalid_timestamp" };
    }
    const maxExpiry = new Date(now().getTime() + retentionMs);
    const messageExpiry = message.expiresAt ? new Date(message.expiresAt) : maxExpiry;
    if (!Number.isFinite(messageExpiry.getTime())) {
      return { ok: false, reason: "invalid_expiry" };
    }
    const expiresAt = messageExpiry < maxExpiry ? messageExpiry : maxExpiry;
    if (expiresAt <= now()) {
      return { ok: false, reason: "expired" };
    }

    const prior = await collection.findOne({
      recipientKey: recipient,
      senderKey: sender,
      clientTempId,
    });
    if (prior) {
      return {
        ok: true,
        inserted: false,
        id: String(prior.messageId || id),
        expiresAt: new Date(prior.expiresAt).toISOString(),
        message: prior.message || null,
        acknowledged: prior.acknowledged === true,
      };
    }

    const document = {
      _id: `${recipient}::${id}`,
      recipientKey: recipient,
      senderKey: sender,
      messageId: id,
      clientTempId,
      message,
      createdAt,
      expiresAt,
      acknowledged: false,
    };

    try {
      const result = await collection.updateOne(
        { _id: document._id },
        { $setOnInsert: document },
        { upsert: true },
      );
      return {
        ok: true,
        inserted: result?.upsertedCount === 1 || result?.upsertedId != null,
        id,
        expiresAt: expiresAt.toISOString(),
      };
    } catch (error) {
      // A duplicate clientTempId must never create a second pending delivery.
      if (error?.code === 11000) {
        const existing = await collection.findOne({
          recipientKey: recipient,
          senderKey: sender,
          clientTempId,
        });
        if (existing) {
          return {
            ok: true,
            inserted: false,
            id: String(existing.messageId || existing._id || id),
            expiresAt: new Date(existing.expiresAt).toISOString(),
            message: existing.message || null,
            acknowledged: existing.acknowledged === true,
          };
        }
      }
      throw error;
    }
  }

  async function listForRecipient(recipientKey, options = {}) {
    const recipient = normalizeKey(recipientKey);
    if (!collection || !recipient) return [];
    const limit = Math.min(
      MAX_RECIPIENT_BATCH,
      Math.max(1, Math.floor(Number(options.limit) || MAX_RECIPIENT_BATCH)),
    );
    const currentTime = now();
    return collection
      .find({
        recipientKey: recipient,
        acknowledged: { $ne: true },
        expiresAt: { $gt: currentTime },
      })
      .sort({ createdAt: 1, messageId: 1 })
      .limit(limit)
      .toArray();
  }

  async function getForRecipient(recipientKey, messageId) {
    const recipient = normalizeKey(recipientKey);
    const id = String(messageId || "").trim();
    if (!collection || !recipient || !id) return null;
    return collection.findOne({
      _id: `${recipient}::${id}`,
      recipientKey: recipient,
      acknowledged: { $ne: true },
      expiresAt: { $gt: now() },
    });
  }

  async function acknowledge(recipientKey, messageId, options = {}) {
    const recipient = normalizeKey(recipientKey);
    const id = String(messageId || "").trim();
    if (!collection || !recipient || !id) return null;
    const filter = {
      _id: `${recipient}::${id}`,
      recipientKey: recipient,
      acknowledged: { $ne: true },
    };
    const existing = await collection.findOne(filter);
    if (!existing) return null;
    const deliveredAt = now();
    const seenAt = options.seenAt ? new Date(options.seenAt) : null;
    const result = await collection.updateOne(
      filter,
      {
        $set: { acknowledged: true, deliveredAt, ...(seenAt ? { seenAt } : {}) },
        // Keep only receipt metadata after the recipient has safely saved the
        // message locally; the server-side ciphertext/envelope is removed.
        $unset: { message: "" },
      },
    );
    if ((result?.modifiedCount || 0) !== 1) return null;
    return {
      recipientKey: recipient,
      senderKey: existing.senderKey,
      messageId: id,
      deliveredAt: deliveredAt.toISOString(),
      seenAt: seenAt ? seenAt.toISOString() : null,
    };
  }

  async function listReceiptsForSender(senderKey, options = {}) {
    const sender = normalizeKey(senderKey);
    if (!collection || !sender) return [];
    const limit = Math.min(
      MAX_RECIPIENT_BATCH,
      Math.max(1, Math.floor(Number(options.limit) || MAX_RECIPIENT_BATCH)),
    );
    return collection
      .find({ senderKey: sender, acknowledged: true, expiresAt: { $gt: now() } })
      .sort({ deliveredAt: -1, messageId: 1 })
      .limit(limit)
      .toArray();
  }

  async function removeForRecipient(recipientKey, messageIds) {
    const recipient = normalizeKey(recipientKey);
    const ids = Array.from(new Set((Array.isArray(messageIds) ? messageIds : [])
      .map((value) => String(value || "").trim())
      .filter(Boolean)));
    if (!collection || !recipient || !ids.length) return 0;
    const result = await collection.deleteMany({
      recipientKey: recipient,
      messageId: { $in: ids },
    });
    return Math.max(0, Number(result?.deletedCount) || 0);
  }

  return {
    isReady,
    enqueue,
    listForRecipient,
    acknowledge,
    getForRecipient,
    listReceiptsForSender,
    removeForRecipient,
    retentionMs,
  };
}

module.exports = {
  DEFAULT_RETENTION_MS,
  MAX_RECIPIENT_BATCH,
  createPendingMessageQueue,
};
