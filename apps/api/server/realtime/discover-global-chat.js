"use strict";

const memoryMessages = new Map();
const DISCOVER_CHAT_RETENTION_MS = 24 * 60 * 60 * 1000;

function uses24HourRetention(room) {
  return room === "global" || room.startsWith("community:");
}

function pruneRoomMessages(room, messages, now = Date.now()) {
  if (!uses24HourRetention(room)) return messages;
  const cutoff = now - DISCOVER_CHAT_RETENTION_MS;
  return messages.filter((message) => Number(message.createdAt) > cutoff);
}

function normalizeRoom(value) {
  const room = String(value || "").trim().toLowerCase();
  if (["global", "gaming", "tech", "casual"].includes(room)) return room;
  const match = room.match(/^community:([a-z0-9_-]{8,100})$/);
  return match ? "community:" + match[1] : "";
}

function profileFor(userKey, user) {
  return {
    username: String(user?.username || userKey),
    displayName: String(user?.displayName || user?.name || user?.username || userKey),
    avatarId: String(user?.avatarId || ""),
  };
}

function registerDiscoverGlobalChatHandlers(options) {
  const {
    socket,
    io,
    getMessagesCollection,
    getCommunitiesCollection,
    getUser,
    usersAreBlocked = () => false,
    allowSocketAction = () => true,
  } = options;

  if (!socket || !io) return;
  if (!(socket.data.discoverRooms instanceof Set)) socket.data.discoverRooms = new Set();

  const currentUserKey = () => String(socket.data.userKey || "").trim().toLowerCase();
  const socketRoom = (room) => "novyn-discover:" + room;
  const respond = (callback, payload) => {
    if (typeof callback === "function") callback(payload);
  };

  async function canJoinRoom(room, userKey) {
    if (!room.startsWith("community:")) return true;
    const communityId = room.slice("community:".length);
    const collection = getCommunitiesCollection();
    const community = collection
      ? await collection.findOne({ _id: communityId, members: userKey })
      : null;
    return Boolean(community);
  }

  async function emitPresence(room) {
    const roomName = socketRoom(room);
    const sockets = await io.in(roomName).fetchSockets();
    io.to(roomName).emit("discover_global_presence", { room, online: sockets.length });
  }

  socket.on("discover_global_join", async (payload = {}, callback) => {
    const userKey = currentUserKey();
    const user = getUser(userKey);
    if (!userKey || user?.isRegistered !== true || user?.isSuspended === true) {
      return respond(callback, { ok: false, message: "Sign in again to join public chat." });
    }
    if (!allowSocketAction(socket, "discover_global_join", 12, 60_000)) {
      return respond(callback, { ok: false, message: "Please wait before joining another room." });
    }
    const room = normalizeRoom(payload?.room);
    if (!room) return respond(callback, { ok: false, message: "That chat room is not available." });
    try {
      if (!(await canJoinRoom(room, userKey))) {
        return respond(callback, { ok: false, message: "Join this community before opening its chat." });
      }
      await socket.join(socketRoom(room));
      socket.data.discoverRooms.add(room);
      const collection = getMessagesCollection();
      const now = Date.now();
      const historyQuery = { room };
      if (uses24HourRetention(room)) {
        historyQuery.createdAt = { $gt: now - DISCOVER_CHAT_RETENTION_MS };
      }
      const inMemoryMessages = pruneRoomMessages(
        room,
        memoryMessages.get(room) || [],
        now,
      );
      if (uses24HourRetention(room)) memoryMessages.set(room, inMemoryMessages);
      const messages = collection
        ? await collection.find(historyQuery).sort({ createdAt: -1 }).limit(60).toArray()
        : inMemoryMessages.slice(-60).reverse();
      const visibleMessages = messages.filter((message) =>
        !usersAreBlocked(message.authorKey, userKey) &&
        !usersAreBlocked(userKey, message.authorKey),
      );
      socket.emit("discover_global_history", {
        room,
        messages: visibleMessages.reverse().map((message) => ({
          id: String(message._id || message.id),
          room,
          author: message.author,
          text: message.text,
          createdAt: Number(message.createdAt) || 0,
          ...(Number(message.editedAt) > 0 ? { editedAt: Number(message.editedAt) } : {}),
        })),
      });
      await emitPresence(room);
      return respond(callback, { ok: true, room });
    } catch (error) {
      console.warn("[NovynDiscover] Room join failed:", error?.message || error);
      return respond(callback, { ok: false, message: "The room could not be opened right now." });
    }
  });

  socket.on("discover_global_leave", async (payload = {}) => {
    const room = normalizeRoom(payload?.room);
    if (!room || !socket.data.discoverRooms.has(room)) return;
    socket.data.discoverRooms.delete(room);
    await socket.leave(socketRoom(room));
    await emitPresence(room);
  });

  socket.on("discover_global_send", async (payload = {}, callback) => {
    const userKey = currentUserKey();
    const user = getUser(userKey);
    const room = normalizeRoom(payload?.room);
    const text = String(payload?.text || "").replace(/\u0000/g, "").trim();
    if (!userKey || user?.isRegistered !== true) {
      return respond(callback, { ok: false, message: "Sign in again before sending a message." });
    }
    if (!room || !socket.data.discoverRooms.has(room)) {
      return respond(callback, { ok: false, message: "Join the room before sending a message." });
    }
    if (!allowSocketAction(socket, "discover_global_send", 1, 10_000)) {
      return respond(callback, { ok: false, message: "Slow down a little before sending another message." });
    }
    if (!text || text.length > 150) {
      return respond(callback, { ok: false, message: "Messages must be between 1 and 150 characters." });
    }
    const createdAt = Date.now();
    const message = {
      _id: require("node:crypto").randomUUID(),
      room,
      authorKey: userKey,
      author: profileFor(userKey, user),
      text,
      createdAt,
      ...(uses24HourRetention(room)
        ? { expiresAt: new Date(createdAt + DISCOVER_CHAT_RETENTION_MS) }
        : {}),
    };
    try {
      const collection = getMessagesCollection();
      if (collection) await collection.insertOne(message);
      else {
        const list = pruneRoomMessages(
          room,
          memoryMessages.get(room) || [],
          createdAt,
        );
        list.push(message);
        memoryMessages.set(room, list.slice(-120));
      }
      const payloadToSend = {
        id: message._id,
        room,
        author: message.author,
        text,
        createdAt: message.createdAt,
      };
      const recipients = await io.in(socketRoom(room)).fetchSockets();
      for (const recipient of recipients) {
        const recipientKey = String(recipient.data.userKey || "").toLowerCase();
        if (!recipientKey || usersAreBlocked(userKey, recipientKey) || usersAreBlocked(recipientKey, userKey)) continue;
        recipient.emit("discover_global_message", payloadToSend);
      }
      return respond(callback, { ok: true, message: payloadToSend });
    } catch (error) {
      console.warn("[NovynDiscover] Message send failed:", error?.message || error);
      return respond(callback, { ok: false, message: "Your message could not be sent." });
    }
  });

  socket.on("discover_global_edit", async (payload = {}, callback) => {
    const userKey = currentUserKey();
    const user = getUser(userKey);
    const room = normalizeRoom(payload?.room);
    const messageId = String(payload?.id || "").trim().slice(0, 128);
    const text = String(payload?.text || "").replace(/\u0000/g, "").trim();
    if (!userKey || user?.isRegistered !== true || user?.isSuspended === true) {
      return respond(callback, { ok: false, message: "Sign in again before editing a message." });
    }
    if (!room || !messageId || !socket.data.discoverRooms.has(room)) {
      return respond(callback, { ok: false, message: "Join the room before editing this message." });
    }
    if (!text || text.length > 150) {
      return respond(callback, { ok: false, message: "Messages must be between 1 and 150 characters." });
    }
    if (!allowSocketAction(socket, "discover_global_edit", 10, 10_000)) {
      return respond(callback, { ok: false, message: "Please wait before editing another message." });
    }

    const editedAt = Date.now();
    try {
      const collection = getMessagesCollection();
      let updated = false;
      if (collection) {
        const result = await collection.updateOne(
          { _id: messageId, room, authorKey: userKey },
          { $set: { text, editedAt } },
        );
        updated = Number(result?.matchedCount || result?.modifiedCount || 0) > 0;
      } else {
        const messages = memoryMessages.get(room) || [];
        const index = messages.findIndex(
          (message) => String(message._id || message.id) === messageId &&
            String(message.authorKey || "").toLowerCase() === userKey,
        );
        if (index >= 0) {
          messages[index] = { ...messages[index], text, editedAt };
          memoryMessages.set(room, messages);
          updated = true;
        }
      }
      if (!updated) {
        return respond(callback, { ok: false, message: "This message is no longer available to edit." });
      }

      const updatedPayload = { id: messageId, room, text, editedAt };
      const recipients = await io.in(socketRoom(room)).fetchSockets();
      for (const recipient of recipients) {
        const recipientKey = String(recipient.data.userKey || "").toLowerCase();
        if (!recipientKey || usersAreBlocked(userKey, recipientKey) || usersAreBlocked(recipientKey, userKey)) continue;
        recipient.emit("discover_global_message_updated", updatedPayload);
      }
      return respond(callback, { ok: true, message: updatedPayload });
    } catch (error) {
      console.warn("[NovynDiscover] Message edit failed:", error?.message || error);
      return respond(callback, { ok: false, message: "Your message could not be edited." });
    }
  });

  socket.on("discover_global_delete", async (payload = {}, callback) => {
    const userKey = currentUserKey();
    const user = getUser(userKey);
    const room = normalizeRoom(payload?.room);
    const messageId = String(payload?.id || "").trim().slice(0, 128);
    if (!userKey || user?.isRegistered !== true || user?.isSuspended === true) {
      return respond(callback, { ok: false, message: "Sign in again before deleting a message." });
    }
    if (!room || !messageId || !socket.data.discoverRooms.has(room)) {
      return respond(callback, { ok: false, message: "Join the room before deleting this message." });
    }
    if (!allowSocketAction(socket, "discover_global_delete", 10, 10_000)) {
      return respond(callback, { ok: false, message: "Please wait before deleting another message." });
    }

    try {
      const collection = getMessagesCollection();
      let deleted = false;
      if (collection) {
        const result = await collection.deleteOne({ _id: messageId, room, authorKey: userKey });
        deleted = Number(result?.deletedCount || 0) > 0;
      } else {
        const messages = memoryMessages.get(room) || [];
        const index = messages.findIndex(
          (message) => String(message._id || message.id) === messageId &&
            String(message.authorKey || "").toLowerCase() === userKey,
        );
        if (index >= 0) {
          messages.splice(index, 1);
          memoryMessages.set(room, messages);
          deleted = true;
        }
      }
      if (!deleted) {
        return respond(callback, { ok: false, message: "This message is no longer available to delete." });
      }

      const deletedPayload = { id: messageId, room, deletedBy: userKey };
      const recipients = await io.in(socketRoom(room)).fetchSockets();
      for (const recipient of recipients) {
        const recipientKey = String(recipient.data.userKey || "").toLowerCase();
        if (!recipientKey || usersAreBlocked(userKey, recipientKey) || usersAreBlocked(recipientKey, userKey)) continue;
        recipient.emit("discover_global_message_deleted", deletedPayload);
      }
      return respond(callback, { ok: true, message: deletedPayload });
    } catch (error) {
      console.warn("[NovynDiscover] Message delete failed:", error?.message || error);
      return respond(callback, { ok: false, message: "Your message could not be deleted." });
    }
  });

  socket.on("disconnecting", () => {
    const rooms = Array.from(socket.data.discoverRooms || []);
    socket.data.discoverRooms.clear();
    for (const room of rooms) {
      setTimeout(() => { emitPresence(room).catch(() => {}); }, 0);
    }
  });
}

module.exports = { normalizeRoom, registerDiscoverGlobalChatHandlers };
