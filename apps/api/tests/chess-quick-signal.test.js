"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { createChessQuickSignalPacket } = require("../server/realtime/chess-quick-signal");

test("friend Chess quick messages create match-scoped transient packets", () => {
  const result = createChessQuickSignalPacket({
    from: "Alice",
    displayName: "Alice",
    kind: "message",
    content: "  Good move! 👏  ",
    messageId: "chess-message-1",
    now: 1234,
    createId: () => "signal-1",
  });

  assert.equal(result.ok, true);
  assert.deepEqual(result.packet, {
    id: "signal-1",
    messageId: "chess-message-1",
    from: "alice",
    displayName: "Alice",
    kind: "message",
    content: "Good move! 👏",
    createdAt: 1234,
  });
  assert.equal(Object.hasOwn(result.packet, "text"), false);
});

test("random Chess reactions are scoped to the active random session", () => {
  const result = createChessQuickSignalPacket({
    from: "Bob",
    kind: "reaction",
    content: "😎",
    sessionId: "random-session-1",
    now: 5678,
    createId: () => "signal-2",
  });

  assert.equal(result.ok, true);
  assert.equal(result.packet.sessionId, "random-session-1");
  assert.equal(result.packet.kind, "reaction");
  assert.equal(result.packet.content, "😎");
  assert.equal(result.packet.displayName, "Bob");
});

test("Chess quick signal packets reject invalid types, empty content and oversized content", () => {
  assert.equal(createChessQuickSignalPacket({
    from: "alice", kind: "chat", content: "hello", messageId: "m1",
  }).ok, false);
  assert.equal(createChessQuickSignalPacket({
    from: "alice", kind: "message", content: " ", messageId: "m1",
  }).ok, false);
  assert.equal(createChessQuickSignalPacket({
    from: "alice", kind: "reaction", content: "😀".repeat(9), messageId: "m1",
  }).ok, false);
  assert.equal(createChessQuickSignalPacket({
    from: "alice", kind: "message", content: "x".repeat(121), messageId: "m1",
  }).ok, false);
});

test("Chess quick signal packets require exactly one match identifier and remove control characters", () => {
  const both = createChessQuickSignalPacket({
    from: "alice", kind: "message", content: "hello",
    messageId: "m1", sessionId: "s1",
  });
  assert.equal(both.ok, false);

  const neither = createChessQuickSignalPacket({
    from: "alice", kind: "message", content: "hello",
  });
  assert.equal(neither.ok, false);

  const cleaned = createChessQuickSignalPacket({
    from: "alice", kind: "message", content: "Good\nmove\u0007!", messageId: "m1",
  });
  assert.equal(cleaned.ok, true);
  assert.equal(cleaned.packet.content, "Good move !");
});
