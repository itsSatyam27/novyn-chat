"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const {
  registerDiscoverGlobalChatHandlers,
} = require("../server/realtime/discover-global-chat");

function createHarness({ messages = [], communityMembers = ["satyam"] } = {}) {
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
    allowSocketAction: () => true,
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
