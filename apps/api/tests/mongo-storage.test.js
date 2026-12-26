"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { createMongoStorage } = require("../server/db/mongo");
const {
  buildMongoLegacyStateFields,
  buildMongoUserPolicyFields,
  buildMessageExpiryFields,
} = require("../server/db/mongo-snapshot");

function createFakeMongoClient() {
  const collections = new Map();
  const indexes = new Map();
  class FakeMongoClient {
    constructor(uri) {
      this.uri = uri;
      this.closed = false;
    }

    async connect() {}

    db(name) {
      return {
        collection(collectionName) {
          if (!collections.has(collectionName)) {
            collections.set(collectionName, {
              collectionName,
              async createIndex(keys, options) {
                const current = indexes.get(collectionName) || [];
                current.push({ keys, options });
                indexes.set(collectionName, current);
                return options?.name || "index";
              },
              async updateMany(filter, update) {
                this.lastUpdateMany = { filter, update };
                this.updateManyCalls = [...(this.updateManyCalls || []), { filter, update }];
                return { acknowledged: true, matchedCount: 0, modifiedCount: 0 };
              },
            });
          }
          return collections.get(collectionName);
        },
        admin() {
          return { ping: async () => ({ ok: 1 }) };
        },
      };
    }

    async close() {
      this.closed = true;
    }
  }

  return { FakeMongoClient, collections, indexes };
}

test("Mongo storage exposes game_history for leaderboard queries", async () => {
  const { FakeMongoClient, collections } = createFakeMongoClient();
  const storage = createMongoStorage({
    uri: "mongodb://example.test/novyn",
    MongoClientClass: FakeMongoClient,
  });

  assert.equal(await storage.connect(), true);
  assert.equal(storage.isConnected(), true);

  const history = storage.getCollection("game_history");
  assert.ok(history);
  assert.equal(history, collections.get("game_history"));

  await storage.close();
  assert.equal(storage.isConnected(), false);
  assert.equal(storage.getCollection("game_history"), null);
});

test("Discover messages keep 24-hour TTL only for member-only community rooms", async () => {
  const { FakeMongoClient, collections, indexes } = createFakeMongoClient();
  const storage = createMongoStorage({
    uri: "mongodb://example.test/novyn",
    MongoClientClass: FakeMongoClient,
  });

  assert.equal(await storage.connect(), true);
  const discoverMessages = collections.get("discover_messages");
  assert.ok((indexes.get("discover_messages") || []).some((entry) =>
    entry.options?.name === "discover_messages_expiry" &&
    entry.options?.expireAfterSeconds === 0
  ));
  assert.deepEqual(discoverMessages.updateManyCalls, [
    {
      filter: {
        room: { $in: ["global", "gaming", "tech", "casual"] },
        expiresAt: { $exists: true },
      },
      update: { $unset: { expiresAt: "" } },
    },
    {
      filter: {
        expiresAt: { $exists: false },
        createdAt: { $type: "number" },
        room: { $regex: "^community:" },
      },
      update: [
        {
          $set: {
            expiresAt: {
              $add: [{ $toDate: "$createdAt" }, 24 * 60 * 60 * 1000],
            },
          },
        },
      ],
    },
  ]);

  await storage.close();
});

test("Mongo storage exposes the temporary pending message queue with TTL and idempotency indexes", async () => {
  const { FakeMongoClient, collections, indexes } = createFakeMongoClient();
  const storage = createMongoStorage({
    uri: "mongodb://example.test/novyn",
    MongoClientClass: FakeMongoClient,
  });

  assert.equal(await storage.connect(), true);
  const pending = storage.getCollection("pending_messages");
  assert.ok(pending);
  assert.equal(pending, collections.get("pending_messages"));
  const created = indexes.get("pending_messages") || [];
  assert.ok(created.some((entry) =>
    entry.options?.name === "pending_message_ttl" &&
    entry.options?.expireAfterSeconds === 0
  ));
  assert.ok(created.some((entry) =>
    entry.options?.name === "pending_message_idempotency" &&
    entry.options?.unique === true
  ));

  await storage.close();
});

test("Mongo storage supports a configured game history collection name", async () => {
  const { FakeMongoClient, collections } = createFakeMongoClient();
  const storage = createMongoStorage({
    uri: "mongodb://example.test/novyn",
    gameHistoryCollectionName: "novyn_game_history",
    MongoClientClass: FakeMongoClient,
  });

  assert.equal(await storage.connect(), true);
  assert.ok(storage.getCollection("game_history"));
  assert.ok(collections.has("novyn_game_history"));
  assert.equal(storage.getCollection("game_history"), collections.get("novyn_game_history"));

  await storage.close();
});

test("Mongo user snapshots preserve per-account retention and disappearing-message policy", () => {
  assert.deepEqual(
    buildMongoUserPolicyFields({
      retentionDays: 15,
      friendSince: { bob: "2026-11-20T00:00:00.000Z" },
      disappearingMessages: { bob: 1 },
      activityEvents: [{ id: "message:one", type: "message", title: "Sent a message", description: "@bob", createdAt: "2026-12-01T00:00:00.000Z" }],
    }),
    {
      retentionDays: 15,
      friendSince: { bob: "2026-11-20T00:00:00.000Z" },
      disappearingMessages: { bob: 1 },
      activityEvents: [{ id: "message:one", type: "message", title: "Sent a message", description: "@bob", createdAt: "2026-12-01T00:00:00.000Z" }],
    },
  );
  assert.equal(buildMongoUserPolicyFields({ retentionDays: 0 }).retentionDays, 7);
  assert.equal(buildMongoUserPolicyFields({ retentionDays: 30 }).retentionDays, 30);
});

test("legacy Mongo snapshot metadata is derived only from aggregate state", () => {
  const updatedAt = new Date("2026-12-04T00:00:00.000Z");
  const state = {
    users: [
      { key: "alice", retentionDays: 15 },
      { key: "bob", retentionDays: 30 },
    ],
    groups: [{ id: "group-1" }],
    wallpapers: [["alice::bob", "wallpaper.png"]],
    scheduledMessages: [{ id: "scheduled-1" }],
  };
  assert.deepEqual(buildMongoLegacyStateFields(state, updatedAt), {
    _id: "main",
    migratedToCollections: true,
    updatedAt,
    groups: state.groups,
    wallpapers: state.wallpapers,
    scheduledMessages: state.scheduledMessages,
  });
});

test("Mongo message snapshots retain explicit expiry timestamps", () => {
  assert.deepEqual(
    buildMessageExpiryFields({ expiresAt: "2026-12-05T10:00:00.000Z" }),
    { expiresAt: "2026-12-05T10:00:00.000Z" },
  );
  assert.deepEqual(buildMessageExpiryFields({}), {});
});