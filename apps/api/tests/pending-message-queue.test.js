"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {
  DEFAULT_RETENTION_MS,
  createPendingMessageQueue,
} = require("../server/db/pending-message-queue");

function fakeCollection() {
  const records = new Map();
  return {
    records,
    async updateOne(filter, update, options) {
      const id = filter._id;
      if (records.has(id)) return { matchedCount: 1, upsertedCount: 0 };
      const value = update.$setOnInsert;
      const duplicate = Array.from(records.values()).find((entry) =>
        entry.recipientKey === value.recipientKey &&
        entry.senderKey === value.senderKey &&
        entry.clientTempId === value.clientTempId
      );
      if (duplicate) {
        const error = new Error("Duplicate key");
        error.code = 11000;
        throw error;
      }
      records.set(id, structuredClone(value));
      return { matchedCount: 0, upsertedCount: options.upsert ? 1 : 0, upsertedId: id };
    },
    async findOne(filter) {
      return Array.from(records.values()).find((entry) =>
        Object.entries(filter).every(([key, value]) => entry[key] === value)
      ) || null;
    },
    find(filter) {
      let values = Array.from(records.values()).filter((entry) =>
        entry.recipientKey === filter.recipientKey &&
        entry.expiresAt > filter.expiresAt.$gt
      );
      return {
        sort(spec) {
          values.sort((a, b) => {
            const time = a.createdAt - b.createdAt;
            if (time !== 0) return time * (spec.createdAt || 1);
            return String(a.messageId).localeCompare(String(b.messageId)) * (spec.messageId || 1);
          });
          return this;
        },
        limit(count) {
          values = values.slice(0, count);
          return this;
        },
        async toArray() {
          return structuredClone(values);
        },
      };
    },
    async deleteOne(filter) {
      const existing = records.get(filter._id);
      if (!existing || existing.recipientKey !== filter.recipientKey) {
        return { deletedCount: 0 };
      }
      records.delete(filter._id);
      return { deletedCount: 1 };
    },
    async deleteMany(filter) {
      let deletedCount = 0;
      for (const [id, entry] of records.entries()) {
        if (entry.recipientKey === filter.recipientKey &&
            filter.messageId.$in.includes(entry.messageId)) {
          records.delete(id);
          deletedCount++;
        }
      }
      return { deletedCount };
    },
  };
}

test("pending delivery stores only a recipient-scoped encrypted envelope", async () => {
  const collection = fakeCollection();
  const now = new Date("2026-12-06T10:00:00.000Z");
  const queue = createPendingMessageQueue({ collection, now: () => now });
  const message = {
    id: "msg-1",
    clientTempId: "tmp-1",
    timestamp: now.toISOString(),
    expiresAt: new Date(now.getTime() + 30 * 24 * 60 * 60 * 1000).toISOString(),
    isEncrypted: true,
    ciphertext: "ciphertext-only",
    iv: "nonce",
    senderPublicKey: "public-key",
    text: "🔒 Encrypted message",
  };

  const result = await queue.enqueue({
    recipientKey: "Bob",
    senderKey: "Alice",
    message,
  });

  assert.equal(result.ok, true);
  assert.equal(result.inserted, true);
  const stored = collection.records.get("bob::msg-1");
  assert.equal(stored.recipientKey, "bob");
  assert.equal(stored.senderKey, "alice");
  assert.equal(stored.message.ciphertext, "ciphertext-only");
  assert.equal(stored.message.text, "🔒 Encrypted message");
  assert.ok(stored.expiresAt <= new Date(now.getTime() + DEFAULT_RETENTION_MS));
});

test("same client temporary ID is idempotent and does not create a second delivery", async () => {
  const collection = fakeCollection();
  const now = new Date("2026-12-06T10:00:00.000Z");
  const queue = createPendingMessageQueue({ collection, now: () => now });
  const base = {
    recipientKey: "bob",
    senderKey: "alice",
    message: {
      id: "msg-1",
      clientTempId: "tmp-1",
      timestamp: now.toISOString(),
      isEncrypted: true,
      ciphertext: "ciphertext",
      iv: "nonce",
      senderPublicKey: "key",
    },
  };

  assert.equal((await queue.enqueue(base)).inserted, true);
  const retry = await queue.enqueue({
    ...base,
    message: { ...base.message, id: "msg-2" },
  });
  assert.equal(retry.ok, true);
  assert.equal(retry.inserted, false);
  assert.equal(retry.id, "msg-1");
  assert.equal(collection.records.size, 1);
});

test("recipient fetch is ordered and acknowledgement cannot delete another user's copy", async () => {
  const collection = fakeCollection();
  const now = new Date("2026-12-06T10:00:00.000Z");
  const queue = createPendingMessageQueue({ collection, now: () => now });
  for (const [id, recipient, minute] of [
    ["msg-2", "bob", 2],
    ["msg-1", "bob", 1],
    ["msg-3", "carol", 3],
  ]) {
    await queue.enqueue({
      recipientKey: recipient,
      senderKey: "alice",
      message: {
        id,
        clientTempId: id,
        timestamp: new Date(now.getTime() + minute * 60000).toISOString(),
        isEncrypted: true,
        ciphertext: id,
        iv: "nonce",
        senderPublicKey: "key",
      },
    });
  }

  const pending = await queue.listForRecipient("BOB");
  assert.deepEqual(pending.map((entry) => entry.messageId), ["msg-1", "msg-2"]);
  assert.equal(await queue.acknowledge("carol", "msg-1"), false);
  assert.equal(await queue.acknowledge("bob", "msg-1"), true);
  assert.equal(await queue.acknowledge("bob", "msg-1"), false);
  assert.equal(collection.records.has("carol::msg-3"), true);
});

test("expired messages cannot be queued or returned", async () => {
  const collection = fakeCollection();
  const now = new Date("2026-12-06T10:00:00.000Z");
  const queue = createPendingMessageQueue({ collection, now: () => now });
  const expired = await queue.enqueue({
    recipientKey: "bob",
    senderKey: "alice",
    message: {
      id: "expired",
      clientTempId: "expired-temp",
      timestamp: new Date(now.getTime() - DEFAULT_RETENTION_MS * 2).toISOString(),
      expiresAt: new Date(now.getTime() - 1000).toISOString(),
    },
  });
  assert.equal(expired.ok, false);
  assert.equal(expired.reason, "expired");
  assert.deepEqual(await queue.listForRecipient("bob"), []);
});
