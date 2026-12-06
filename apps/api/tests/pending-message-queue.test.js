"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {
  DEFAULT_RETENTION_MS,
  createPendingMessageQueue,
} = require("../server/db/pending-message-queue");

function fakeCollection() {
  const records = new Map();
  const matches = (entry, filter) => Object.entries(filter).every(([key, expected]) => {
    if (expected && typeof expected === "object" && !(expected instanceof Date)) {
      if (Object.prototype.hasOwnProperty.call(expected, "$gt")) return entry[key] > expected.$gt;
      if (Object.prototype.hasOwnProperty.call(expected, "$ne")) return entry[key] !== expected.$ne;
      if (Object.prototype.hasOwnProperty.call(expected, "$in")) return expected.$in.includes(entry[key]);
    }
    return entry[key] === expected;
  });
  return {
    records,
    async updateOne(filter, update, options = {}) {
      const id = filter._id;
      const existing = records.get(id);
      if (existing && matches(existing, filter)) {
        let modified = false;
        for (const [key, value] of Object.entries(update.$set || {})) {
          if (existing[key] !== value) {
            existing[key] = value;
            modified = true;
          }
        }
        for (const key of Object.keys(update.$unset || {})) {
          if (Object.prototype.hasOwnProperty.call(existing, key)) {
            delete existing[key];
            modified = true;
          }
        }
        return { matchedCount: 1, modifiedCount: modified ? 1 : 0, upsertedCount: 0 };
      }
      if (existing) return { matchedCount: 1, modifiedCount: 0, upsertedCount: 0 };
      if (options.upsert) {
        const value = structuredClone(update.$setOnInsert || {});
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
        records.set(id, value);
        return { matchedCount: 0, upsertedCount: 1, upsertedId: id };
      }
      return { matchedCount: 0, modifiedCount: 0, upsertedCount: 0 };
    },
    async findOne(filter) {
      return Array.from(records.values()).find((entry) => matches(entry, filter)) || null;
    },
    find(filter) {
      let values = Array.from(records.values()).filter((entry) => matches(entry, filter));
      return {
        sort(spec) {
          values.sort((a, b) => {
            const sortKey = Object.keys(spec)[0];
            const direction = spec[sortKey] || 1;
            const left = a[sortKey] instanceof Date ? a[sortKey].getTime() : a[sortKey];
            const right = b[sortKey] instanceof Date ? b[sortKey].getTime() : b[sortKey];
            if (left < right) return -1 * direction;
            if (left > right) return 1 * direction;
            return 0;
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
    async deleteMany(filter) {
      let deletedCount = 0;
      for (const [id, entry] of records.entries()) {
        if (matches(entry, filter)) {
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
  assert.equal(await queue.acknowledge("carol", "msg-1"), null);
  const receipt = await queue.acknowledge("bob", "msg-1");
  assert.equal(receipt.senderKey, "alice");
  assert.equal(receipt.messageId, "msg-1");
  assert.ok(receipt.deliveredAt);
  assert.equal(await queue.acknowledge("bob", "msg-1"), null);
  assert.equal(collection.records.get("bob::msg-1").message, undefined);
  assert.equal(collection.records.get("bob::msg-1").acknowledged, true);
  assert.equal(collection.records.has("carol::msg-3"), true);
  const receipts = await queue.listReceiptsForSender("alice");
  assert.deepEqual(receipts.map((entry) => entry.messageId), ["msg-1"]);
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
