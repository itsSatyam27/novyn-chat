"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const {
  registerDiscoverGlobalChatHandlers,
} = require("../server/realtime/discover-global-chat");

function createHarness({ messages = [], communityMembers = ["satyam"], allowSocketAction = () => true } = {}) {
  const handlers = new Map();
  const socketEvents = [];
  const broadcasts = [];
  const queries = [];
  const socketRooms = new Set();
  const user = {
    username: "satyam",
    displayName: "Satyam",
    isRegistered: true,
  };

  const collection = {
    find(query) {
      queries.push(query);
      let sortSpec = { createdAt: -1 };
      let limitCount = 60;
      return {
        sort(value) {
          sortSpec = value;
          return this;
        },
        limit(value) {
          limitCount = value;
          return this;
        },
        async toArray() {
          const result = messages
            .filter((message) => message.room === query.room)
            .filter((message) =>
              !query.createdAt || message.createdAt > query.createdAt.$gt
            )
            .sort((a, b) => (a.createdAt - b.createdAt) * (sortSpec.createdAt || 1));
          return result.slice(0, limitCount);
        },
      };
    },
    async insertOne(message) {
      messages.push(message);
    },
    async updateOne(query, update) {
      const index = messages.findIndex((message) =>
        message._id === query._id &&
        message.room === query.room &&
        message.authorKey === query.authorKey
      );
      if (index < 0) return { matchedCount: 0, modifiedCount: 0 };
      messages[index] = { ...messages[index], ...update.$set };
      return { matchedCount: 1, modifiedCount: 1 };
    },
    async deleteOne(query) {
      const index = messages.findIndex((message) =>
        message._id === query._id &&
        message.room === query.room &&
        message.authorKey === query.authorKey
      );
      if (index < 0) return { deletedCount: 0 };
      messages.splice(index, 1);
      return { deletedCount: 1 };
    },
  };

  const socket = {
    data: { userKey: "satyam" },
    on(event, handler) {
      handlers.set(event, handler);
    },
    async join(room) {
      socketRooms.add(room);
    },
    async leave(room) {
      socketRooms.delete(room);
    },
    emit(event, payload) {
      socketEvents.push({ event, payload });
    },
  };

  const io = {
    in() {
      return { fetchSockets: async () => [socket] };
    },
    to(room) {
      return {
        emit(event, payload) {
          broadcasts.push({ room, event, payload });
        },
      };
    },
  };

  registerDiscoverGlobalChatHandlers({
    socket,
    io,
    getMessagesCollection: () => collection,
    getCommunitiesCollection: () => ({
      findOne: async (query) =>
        query._id === "community-12345678" && communityMembers.includes(query.members)
          ? { _id: query._id, members: communityMembers }
          : null,
    }),
    getUser: () => user,
    usersAreBlocked: () => false,
    allowSocketAction,
  });

  return {
    messages,
    queries,
    socketEvents,
    broadcasts,
    async request(event, payload) {
      const handler = handlers.get(event);
      assert.equal(typeof handler, "function", "handler should be registered: " + event);
      let response;
      await handler(payload, (value) => {
        response = value;
      });
      return response;
    },
  };
}

test("Global Lounge history hides messages older than 24 hours", async () => {
  const now = Date.now();
  const harness = createHarness({
    messages: [
      {
        _id: "old-global",
        room: "global",
        authorKey: "friend",
        author: { username: "friend" },
        text: "Old message",
        createdAt: now - 25 * 60 * 60 * 1000,
      },
      {
        _id: "recent-global",
        room: "global",
        authorKey: "friend",
        author: { username: "friend" },
        text: "Recent message",
        createdAt: now - 60_000,
      },
    ],
  });

  const joined = await harness.request("discover_global_join", { room: "global" });
  assert.equal(joined.ok, true);

  const history = harness.socketEvents.find((event) => event.event === "discover_global_history");
  assert.deepEqual(history.payload.messages.map((message) => message.id), ["recent-global"]);
  assert.ok(harness.queries[0].createdAt.$gt >= now - 24 * 60 * 60 * 1000);
});

test("community and Global Lounge messages receive a 24-hour expiry", async () => {
  for (const room of ["global", "community:community-12345678"]) {
    const harness = createHarness();
    const joined = await harness.request("discover_global_join", { room });
    assert.equal(joined.ok, true, room + " should join");

    const sent = await harness.request("discover_global_send", {
      room,
      text: "Hello room",
    });
    assert.equal(sent.ok, true, room + " should send");

    const saved = harness.messages.find((message) => message._id === sent.message.id);
    assert.ok(saved.expiresAt instanceof Date);
    assert.equal(saved.expiresAt.getTime() - saved.createdAt, 24 * 60 * 60 * 1000);
  }
});

test("topic rooms keep their existing retention behavior", async () => {
  const harness = createHarness();
  const joined = await harness.request("discover_global_join", { room: "gaming" });
  assert.equal(joined.ok, true);

  const sent = await harness.request("discover_global_send", {
    room: "gaming",
    text: "Game night",
  });
  assert.equal(sent.ok, true);
  const saved = harness.messages.find((message) => message._id === sent.message.id);
  assert.equal(saved.expiresAt, undefined);
});


test("owners can edit their own topic-room messages without an edit deadline", async () => {
  const oldMessage = {
    _id: "old-topic-message",
    room: "gaming",
    authorKey: "satyam",
    author: { username: "satyam", displayName: "Satyam" },
    text: "Old game message",
    createdAt: Date.now() - 45 * 24 * 60 * 60 * 1000,
  };
  const harness = createHarness({ messages: [oldMessage] });
  const joined = await harness.request("discover_global_join", { room: "gaming" });
  assert.equal(joined.ok, true);

  const edited = await harness.request("discover_global_edit", {
    room: "gaming",
    id: "old-topic-message",
    text: "Updated game message",
  });
  assert.equal(edited.ok, true);
  assert.equal(harness.messages[0].text, "Updated game message");
  assert.ok(harness.messages[0].editedAt > oldMessage.createdAt);
  assert.equal(
    harness.socketEvents.some((event) =>
      event.event === "discover_global_message_updated" &&
      event.payload.id === "old-topic-message"
    ),
    true,
  );
});

test("users cannot edit or delete another person's room messages", async () => {
  const otherMessage = {
    _id: "friend-message",
    room: "tech",
    authorKey: "friend",
    author: { username: "friend", displayName: "Friend" },
    text: "Original text",
    createdAt: Date.now(),
  };
  const harness = createHarness({ messages: [otherMessage] });
  const joined = await harness.request("discover_global_join", { room: "tech" });
  assert.equal(joined.ok, true);

  const edited = await harness.request("discover_global_edit", {
    room: "tech",
    id: "friend-message",
    text: "Not my message",
  });
  assert.equal(edited.ok, false);
  assert.equal(harness.messages[0].text, "Original text");

  const deleted = await harness.request("discover_global_delete", {
    room: "tech",
    id: "friend-message",
  });
  assert.equal(deleted.ok, false);
  assert.equal(harness.messages.length, 1);
});

test("owners can delete their own room messages", async () => {
  const ownMessage = {
    _id: "my-message-to-delete",
    room: "global",
    authorKey: "satyam",
    author: { username: "satyam" },
    text: "Please remove this",
    createdAt: Date.now(),
  };
  const harness = createHarness({ messages: [ownMessage] });
  const joined = await harness.request("discover_global_join", { room: "global" });
  assert.equal(joined.ok, true);

  const deleted = await harness.request("discover_global_delete", {
    room: "global",
    id: "my-message-to-delete",
  });
  assert.equal(deleted.ok, true);
  assert.equal(harness.messages.length, 0);
  assert.equal(
    harness.socketEvents.some((event) =>
      event.event === "discover_global_message_deleted" &&
      event.payload.id === "my-message-to-delete"
    ),
    true,
  );
});

test("Discover room message length is limited to 150 characters on the server", async () => {
  const harness = createHarness();
  const joined = await harness.request("discover_global_join", { room: "tech" });
  assert.equal(joined.ok, true);

  const sent = await harness.request("discover_global_send", {
    room: "tech",
    text: "x".repeat(151),
  });
  assert.equal(sent.ok, false);
  assert.match(sent.message, /1 and 150 characters/);
});


test("Discover room sending is throttled to one message per 10 seconds", async () => {
  const limiterCalls = [];
  const harness = createHarness({
    allowSocketAction: (_socket, action, maxActions, windowMs) => {
      limiterCalls.push({ action, maxActions, windowMs });
      return action !== "discover_global_send";
    },
  });
  const joined = await harness.request("discover_global_join", { room: "global" });
  assert.equal(joined.ok, true);

  const sent = await harness.request("discover_global_send", {
    room: "global",
    text: "Please slow down",
  });
  assert.equal(sent.ok, false);
  assert.match(sent.message, /Slow down/);
  assert.deepEqual(
    limiterCalls.find((call) => call.action === "discover_global_send"),
    { action: "discover_global_send", maxActions: 1, windowMs: 10_000 },
  );
  assert.equal(harness.messages.length, 0);
});
