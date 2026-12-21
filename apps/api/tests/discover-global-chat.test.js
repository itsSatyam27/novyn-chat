"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const {
  registerDiscoverGlobalChatHandlers,
} = require("../server/realtime/discover-global-chat");

function createHarness({
  messages = [],
  communityMembers = ["satyam"],
  allowSocketAction = () => true,
  sessionId = require("node:crypto").randomUUID(),
  now = Date.now,
  onlineSessionGraceMs,
} = {}) {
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

  const matchesCreatedAt = (message, query) => {
    const range = query.createdAt;
    if (!range) return true;
    if (range.$gte != null && message.createdAt < range.$gte) return false;
    if (range.$gt != null && message.createdAt <= range.$gt) return false;
    if (range.$lt != null && message.createdAt >= range.$lt) return false;
    return true;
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
            .filter((message) => matchesCreatedAt(message, query))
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
        message.authorKey === query.authorKey &&
        matchesCreatedAt(message, query)
      );
      if (index < 0) return { matchedCount: 0, modifiedCount: 0 };
      messages[index] = { ...messages[index], ...update.$set };
      return { matchedCount: 1, modifiedCount: 1 };
    },
    async deleteOne(query) {
      const index = messages.findIndex((message) =>
        message._id === query._id &&
        message.room === query.room &&
        message.authorKey === query.authorKey &&
        matchesCreatedAt(message, query)
      );
      if (index < 0) return { deletedCount: 0 };
      messages.splice(index, 1);
      return { deletedCount: 1 };
    },
  };

  const socket = {
    id: require("node:crypto").randomUUID(),
    data: { userKey: "satyam", sessionId },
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
    now,
    onlineSessionGraceMs,
  });

  return {
    messages,
    sessionId,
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

test("public room history begins with the authenticated online session", async () => {
  const sessionStart = Date.now();
  const harness = createHarness({
    now: () => sessionStart,
    messages: [
      {
        _id: "before-session",
        room: "global",
        authorKey: "friend",
        author: { username: "friend" },
        text: "Before this session",
        createdAt: sessionStart - 60_000,
      },
    ],
  });

  const joined = await harness.request("discover_global_join", { room: "global" });
  assert.equal(joined.ok, true);
  const firstHistory = harness.socketEvents.find((event) => event.event === "discover_global_history");
  assert.deepEqual(firstHistory.payload.messages, []);
  assert.deepEqual(harness.queries[0].createdAt, { $gte: sessionStart });

  const sent = await harness.request("discover_global_send", {
    room: "global",
    text: "Visible in this session",
  });
  assert.equal(sent.ok, true);

  const resumedSocket = createHarness({
    messages: harness.messages,
    sessionId: harness.sessionId,
    now: () => sessionStart + 1_000,
  });
  const resumed = await resumedSocket.request("discover_global_join", { room: "global" });
  assert.equal(resumed.ok, true);
  const resumedHistory = resumedSocket.socketEvents.find(
    (event) => event.event === "discover_global_history",
  );
  assert.deepEqual(resumedHistory.payload.messages.map((message) => message.id), [sent.message.id]);

  const newLogin = createHarness({
    messages: harness.messages,
    now: () => sessionStart + 2_000,
  });
  const newLoginJoin = await newLogin.request("discover_global_join", { room: "global" });
  assert.equal(newLoginJoin.ok, true);
  const newLoginHistory = newLogin.socketEvents.find(
    (event) => event.event === "discover_global_history",
  );
  assert.deepEqual(newLoginHistory.payload.messages, []);
});

test("community messages retain their 24-hour expiry", async () => {
  const room = "community:community-12345678";
  const harness = createHarness();
  const joined = await harness.request("discover_global_join", { room });
  assert.equal(joined.ok, true);

  const sent = await harness.request("discover_global_send", {
    room,
    text: "Hello community",
  });
  assert.equal(sent.ok, true);

  const saved = harness.messages.find((message) => message._id === sent.message.id);
  assert.ok(saved.expiresAt instanceof Date);
  assert.equal(saved.expiresAt.getTime() - saved.createdAt, 24 * 60 * 60 * 1000);
});

test("public Discover rooms do not add a fixed message expiry", async () => {
  for (const room of ["global", "gaming", "tech", "casual"]) {
    const harness = createHarness();
    const joined = await harness.request("discover_global_join", { room });
    assert.equal(joined.ok, true, room + " should join");

    const sent = await harness.request("discover_global_send", {
      room,
      text: "Hello public room",
    });
    assert.equal(sent.ok, true, room + " should send");

    const saved = harness.messages.find((message) => message._id === sent.message.id);
    assert.equal(saved.expiresAt, undefined, room + " should use session visibility");
    assert.ok(Number.isFinite(harness.queries[0].createdAt.$gte));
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


test("owners can edit their own public-room messages from the current session", async () => {
  const harness = createHarness();
  const joined = await harness.request("discover_global_join", { room: "gaming" });
  assert.equal(joined.ok, true);

  const sent = await harness.request("discover_global_send", {
    room: "gaming",
    text: "Game night",
  });
  assert.equal(sent.ok, true);

  const edited = await harness.request("discover_global_edit", {
    room: "gaming",
    id: sent.message.id,
    text: "Updated game message",
  });
  assert.equal(edited.ok, true);
  const saved = harness.messages.find((message) => message._id === sent.message.id);
  assert.equal(saved.text, "Updated game message");
  assert.ok(saved.editedAt >= saved.createdAt);
  assert.equal(
    harness.socketEvents.some((event) =>
      event.event === "discover_global_message_updated" &&
      event.payload.id === sent.message.id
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

test("a new online session cannot edit or delete pre-session public messages", async () => {
  const sessionStart = Date.now();
  const oldMessage = {
    _id: "previous-session-message",
    room: "global",
    authorKey: "satyam",
    author: { username: "satyam" },
    text: "From the previous session",
    createdAt: sessionStart - 5_000,
  };
  const harness = createHarness({
    messages: [oldMessage],
    now: () => sessionStart,
  });
  const joined = await harness.request("discover_global_join", { room: "global" });
  assert.equal(joined.ok, true);

  const edited = await harness.request("discover_global_edit", {
    room: "global",
    id: oldMessage._id,
    text: "Should not be editable now",
  });
  assert.equal(edited.ok, false);

  const deleted = await harness.request("discover_global_delete", {
    room: "global",
    id: oldMessage._id,
  });
  assert.equal(deleted.ok, false);
  assert.equal(harness.messages.length, 1);
  assert.equal(harness.messages[0].text, "From the previous session");
});

test("reconnecting within the grace window keeps the same online-session feed", async () => {
  let now = Date.now();
  const firstConnection = createHarness({
    sessionId: "reconnect-grace-session",
    now: () => now,
  });
  const joined = await firstConnection.request("discover_global_join", { room: "global" });
  assert.equal(joined.ok, true);

  const sent = await firstConnection.request("discover_global_send", {
    room: "global",
    text: "Keep this during a brief reconnect",
  });
  assert.equal(sent.ok, true);

  await firstConnection.request("disconnecting", {});
  now += 1_000;

  const reconnected = createHarness({
    messages: firstConnection.messages,
    sessionId: firstConnection.sessionId,
    now: () => now,
  });
  const rejoined = await reconnected.request("discover_global_join", { room: "global" });
  assert.equal(rejoined.ok, true);
  const history = reconnected.socketEvents.find(
    (event) => event.event === "discover_global_history",
  );
  assert.deepEqual(history.payload.messages.map((message) => message.id), [sent.message.id]);
});

test("owners can delete their own public-room messages from the current session", async () => {
  const harness = createHarness();
  const joined = await harness.request("discover_global_join", { room: "global" });
  assert.equal(joined.ok, true);

  const sent = await harness.request("discover_global_send", {
    room: "global",
    text: "Please remove this",
  });
  assert.equal(sent.ok, true);

  const deleted = await harness.request("discover_global_delete", {
    room: "global",
    id: sent.message.id,
  });
  assert.equal(deleted.ok, true);
  assert.equal(harness.messages.length, 0);
  assert.equal(
    harness.socketEvents.some((event) =>
      event.event === "discover_global_message_deleted" &&
      event.payload.id === sent.message.id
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
