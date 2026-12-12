"use strict";

const memoryMessages = new Map();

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
      const messages = collection
        ? await collection.find({ room }).sort({ createdAt: -1 }).limit(60).toArray()
        : (memoryMessages.get(room) || []).slice(-60).reverse();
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
    if (!allowSocketAction(socket, "discover_global_send", 8, 10_000)) {
      return respond(callback, { ok: false, message: "Slow down a little before sending another message." });
    }
    if (!text || text.length > 500) {
      return respond(callback, { ok: false, message: "Messages must be between 1 and 500 characters." });
    }
    const message = {
      _id: require("node:crypto").randomUUID(),
      room,
      authorKey: userKey,
      author: profileFor(userKey, user),
      text,
      createdAt: Date.now(),
    };
    try {
      const collection = getMessagesCollection();
      if (collection) await collection.insertOne(message);
      else {
        const list = memoryMessages.get(room) || [];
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

  socket.on("disconnecting", () => {
    const rooms = Array.from(socket.data.discoverRooms || []);
    socket.data.discoverRooms.clear();
    for (const room of rooms) {
      setTimeout(() => { emitPresence(room).catch(() => {}); }, 0);
    }
  });
}

module.exports = { normalizeRoom, registerDiscoverGlobalChatHandlers };
