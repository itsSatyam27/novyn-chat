"use strict";

const { MongoClient } = require("mongodb");

function createMongoStorage(options = {}) {
  const uri = String(options.uri || "").trim();
  const dbName = String(options.dbName || "novyn").trim() || "novyn";
  const legacyCollectionName = String(options.legacyCollectionName || "chat_state").trim() || "chat_state";
  const usersCollectionName = String(options.usersCollectionName || "users").trim() || "users";
  const conversationsCollectionName = String(options.conversationsCollectionName || "conversations").trim() || "conversations";
  const messagesCollectionName = String(options.messagesCollectionName || "messages").trim() || "messages";
  const pendingMessagesCollectionName = String(options.pendingMessagesCollectionName || "pending_messages").trim() || "pending_messages";
  const gameHistoryCollectionName = String(options.gameHistoryCollectionName || "game_history").trim() || "game_history";
  const MongoClientClass = options.MongoClientClass || MongoClient;

  let client = null;
  let db = null;
  let collections = null;

  function isConnected() {
    return Boolean(
      collections?.legacy &&
      collections?.users &&
      collections?.conversations &&
      collections?.messages &&
      collections?.pending_messages &&
      collections?.auth_sessions &&
      collections?.media &&
      collections?.game_history
    );
  }

  async function ensureIndexes() {
    if (!isConnected()) return;
    await Promise.all([
      collections.users.createIndex({ email: 1 }, { name: "email_idx" }),
      collections.conversations.createIndex({ updatedAt: -1 }, { name: "updated_at_idx" }),
      collections.messages.createIndex(
        { conversationKey: 1, timestamp: 1, messageId: 1 },
        { name: "conversation_time_idx" }
      ),
      collections.messages.createIndex({ messageId: 1 }, { name: "message_id_idx" }),
      collections.pending_messages.createIndex(
        { expiresAt: 1 },
        { name: "pending_message_ttl", expireAfterSeconds: 0 }
      ),
      collections.pending_messages.createIndex(
        { recipientKey: 1, createdAt: 1, messageId: 1 },
        { name: "pending_message_recipient_created" }
      ),
      collections.pending_messages.createIndex(
        { recipientKey: 1, senderKey: 1, clientTempId: 1 },
        { name: "pending_message_idempotency", unique: true }
      ),
      collections.media.createIndex({ ownerKey: 1 }, { name: "media_owner_idx" }),
    ]);
  }

  async function connect() {
    if (!uri) return false;
    if (isConnected()) return true;

    client = new MongoClientClass(uri, {
      // Fail promptly when Atlas is unreachable instead of leaving API calls
      // waiting on the driver's long default server-selection window.
      serverSelectionTimeoutMS: Number(options.serverSelectionTimeoutMS) || 8000,
      connectTimeoutMS: Number(options.connectTimeoutMS) || 8000,
      socketTimeoutMS: Number(options.socketTimeoutMS) || 15000,
      waitQueueTimeoutMS: Number(options.waitQueueTimeoutMS) || 5000,
      maxPoolSize: Number(options.maxPoolSize) || 20,
    });
    try {
      await client.connect();
      db = client.db(dbName);
      collections = {
        legacy: db.collection(legacyCollectionName),
        users: db.collection(usersCollectionName),
        conversations: db.collection(conversationsCollectionName),
        messages: db.collection(messagesCollectionName),
        pending_messages: db.collection(pendingMessagesCollectionName),
        auth_sessions: db.collection(options.authSessionsCollectionName || "auth_sessions"),
        feedback: db.collection("feedback"),
        media: db.collection(options.mediaCollectionName || "media_metadata"),
        game_history: db.collection(gameHistoryCollectionName),
      };
      await ensureIndexes();
      return true;
    } catch (error) {
      await close();
      throw error;
    }
  }

  async function close() {
    if (client) {
      await client.close();
    }
    client = null;
    db = null;
    collections = null;
  }

  async function ping() {
    if (!client || !db || !isConnected()) {
      throw new Error("MongoDB storage is not initialized.");
    }
    await db.admin().ping();
    return true;
  }

  function getCollection(name) {
    if (!collections) return null;
    const key = String(name || "").trim();
    if (!key) return null;
    return collections[key] || null;
  }

  return {
    connect,
    close,
    isConnected,
    ping,
    getCollection,
    get db() {
      return db;
    },
    get client() {
      return client;
    },
    get collections() {
      return collections;
    },
  };
}

module.exports = { createMongoStorage };
