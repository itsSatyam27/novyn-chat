"use strict";

const crypto = require("node:crypto");

const DEFAULT_COMMUNITIES = [
  { _id: "gaming-zone", name: "Gaming Zone", description: "Find teammates, share clips and talk about the games you love.", category: "Gaming", emoji: "🎮" },
  { _id: "developers-hub", name: "Developers Hub", description: "Build in public, ask questions and share what you are learning.", category: "Technology", emoji: "💻" },
  { _id: "anime-universe", name: "Anime Universe", description: "Anime, manga, theories and recommendations. Keep spoilers tagged.", category: "Anime", emoji: "🌸" },
  { _id: "music-lounge", name: "Music Lounge", description: "Share discoveries, playlists and what is on repeat.", category: "Music", emoji: "🎧" },
  { _id: "student-corner", name: "Student Corner", description: "College life, study groups, projects and placement prep.", category: "Students", emoji: "📚" },
  { _id: "photo-walks", name: "Photo Walks", description: "Photography, travel frames and everyday moments.", category: "Photography", emoji: "📷" },
  { _id: "casual-talks", name: "Casual Talks", description: "A friendly place for random conversations and new perspectives.", category: "Casual", emoji: "💬" },
];

const COMMUNITY_CATEGORIES = new Set([
  "Gaming", "Technology", "Anime", "Music", "Students", "Photography", "Casual",
]);

function cleanText(value, maxLength) {
  return String(value ?? "").replace(/\u0000/g, "").trim().slice(0, maxLength);
}

function normalizePostInput(body = {}) {
  const type = body.type === "poll" ? "poll" : "text";
  const text = cleanText(body.text, type === "poll" ? 220 : 1200);
  if (!text) return { error: type === "poll" ? "Add a question for your poll." : "Write something before posting." };
  if (type === "text") return { type, text, options: [] };

  const rawOptions = Array.isArray(body.options) ? body.options : [];
  const options = rawOptions.map((option) => cleanText(option, 70)).filter(Boolean).slice(0, 4);
  if (options.length < 2) return { error: "A poll needs at least two options." };
  if (new Set(options.map((option) => option.toLowerCase())).size !== options.length) {
    return { error: "Poll options must be different." };
  }
  return { type, text, options };
}

function normalizeCommunityInput(body = {}) {
  const name = cleanText(body.name, 36);
  const description = cleanText(body.description, 180);
  const category = cleanText(body.category, 30);
  const emoji = cleanText(body.emoji, 8) || "🌍";
  if (name.length < 3) return { error: "Community names need at least 3 characters." };
  if (!description) return { error: "Add a short community description." };
  if (!COMMUNITY_CATEGORIES.has(category)) return { error: "Choose a valid community category." };
  return { name, description, category, emoji, isPrivate: body.isPrivate === true };
}

function serializePost(post, viewerKey, isBlocked = () => false) {
  const likes = Array.isArray(post.likes) ? post.likes : [];
  const comments = (Array.isArray(post.comments) ? post.comments : [])
    .filter((comment) => !isBlocked(comment.authorKey, viewerKey))
    .slice(-3)
    .map((comment) => ({
      id: String(comment.id || ""),
      author: comment.author || {},
      text: String(comment.text || ""),
      createdAt: Number(comment.createdAt) || 0,
    }));
  const options = (Array.isArray(post.options) ? post.options : []).map((option) => {
    const voters = Array.isArray(option.voters) ? option.voters : [];
    return { text: String(option.text || ""), votes: voters.length, selected: voters.includes(viewerKey) };
  });
  const totalVotes = options.reduce((total, option) => total + option.votes, 0);
  return {
    id: String(post._id),
    type: post.type === "poll" ? "poll" : "text",
    text: String(post.text || ""),
    author: post.author || { username: post.authorKey || "novyn", displayName: post.authorKey || "Novyn" },
    createdAt: Number(post.createdAt) || 0,
    likeCount: likes.length,
    likedByMe: likes.includes(viewerKey),
    commentCount: Array.isArray(post.comments) ? post.comments.length : 0,
    comments,
    options: options.map((option) => ({
      ...option,
      percent: totalVotes ? Math.round((option.votes / totalVotes) * 100) : 0,
    })),
    totalVotes,
    hasVoted: options.some((option) => option.selected),
  };
}

function serializeCommunity(community, userKey) {
  const members = Array.isArray(community.members) ? community.members : [];
  return {
    id: String(community._id),
    name: String(community.name || ""),
    description: String(community.description || ""),
    category: String(community.category || "Casual"),
    emoji: String(community.emoji || "🌍"),
    isPrivate: community.isPrivate === true,
    memberCount: members.length,
    isMember: members.includes(userKey),
    isOwner: community.ownerKey === userKey,
  };
}

function registerDiscoverRoutes(options) {
  const {
    app,
    requireUser,
    requireCsrf,
    getPostsCollection,
    getCommunitiesCollection,
    getReportsCollection,
    getUser,
    usersAreBlocked = () => false,
  } = options;

  const memoryPosts = new Map();
  const memoryCommunities = new Map();
  const memoryReports = [];
  const actionBuckets = new Map();

  function allowAction(userKey, action, maximum, windowMs) {
    const key = String(userKey || "").toLowerCase() + ":" + action;
    const now = Date.now();
    const windowDuration = Math.max(1000, Number(windowMs) || 1000);
    const max = Math.max(1, Number(maximum) || 1);
    let bucket = actionBuckets.get(key);
    if (!bucket || now - bucket.startedAt >= windowDuration) {
      bucket = { startedAt: now, count: 0 };
      actionBuckets.set(key, bucket);
    }
    if (bucket.count >= max) return false;
    bucket.count += 1;
    if (actionBuckets.size > 5000) {
      for (const [storedKey, stored] of actionBuckets) {
        if (now - stored.startedAt >= windowDuration) actionBuckets.delete(storedKey);
      }
    }
    return true;
  }

  function authorFor(userKey) {
    const user = getUser(userKey) || {};
    return {
      username: String(user.username || userKey),
      displayName: String(user.displayName || user.name || user.username || userKey),
      avatarId: String(user.avatarId || ""),
    };
  }

  async function ensureSeedCommunities() {
    const collection = getCommunitiesCollection();
    if (!collection) {
      for (const seed of DEFAULT_COMMUNITIES) {
        if (!memoryCommunities.has(seed._id)) {
          memoryCommunities.set(seed._id, {
            ...seed, isPrivate: false, ownerKey: "", members: [], createdAt: 0, isSeed: true,
          });
        }
      }
      return;
    }
    await Promise.all(DEFAULT_COMMUNITIES.map((seed) => collection.updateOne(
      { _id: seed._id },
      { $setOnInsert: { ...seed, isPrivate: false, ownerKey: "", members: [], createdAt: 0, isSeed: true } },
      { upsert: true },
    )));
  }

  app.get("/api/discover/posts", requireUser, async (req, res) => {
    const userKey = req.userKey;
    try {
      const limit = Math.min(40, Math.max(1, Number.parseInt(req.query.limit, 10) || 24));
      const collection = getPostsCollection();
      let posts = collection
        ? await collection.find({ deletedAt: { $exists: false } }).sort({ createdAt: -1 }).limit(limit).toArray()
        : Array.from(memoryPosts.values()).sort((a, b) => b.createdAt - a.createdAt).slice(0, limit);
      posts = posts.filter((post) => !usersAreBlocked(post.authorKey, userKey));
      res.set("Cache-Control", "no-store, max-age=0");
      res.json({ ok: true, posts: posts.map((post) => serializePost(post, userKey, usersAreBlocked)) });
    } catch (error) {
      console.warn("[NovynDiscover] Feed read failed:", error?.message || error);
      res.status(503).json({ error: "The Discover feed is temporarily unavailable." });
    }
  });

  app.post("/api/discover/posts", requireUser, requireCsrf, async (req, res) => {
    const input = normalizePostInput(req.body);
    if (input.error) return res.status(400).json({ error: input.error });
    if (!allowAction(req.userKey, "create-post", 4, 60_000)) {
      return res.status(429).json({ error: "You are posting too quickly. Please try again shortly." });
    }
    const post = {
      _id: crypto.randomUUID(),
      type: input.type,
      text: input.text,
      options: input.type === "poll" ? input.options.map((text) => ({ text, voters: [] })) : [],
      authorKey: req.userKey,
      author: authorFor(req.userKey),
      createdAt: Date.now(),
      likes: [],
      comments: [],
    };
    try {
      const collection = getPostsCollection();
      if (collection) await collection.insertOne(post);
      else memoryPosts.set(post._id, post);
      res.status(201).json({ ok: true, post: serializePost(post, req.userKey) });
    } catch (error) {
      console.warn("[NovynDiscover] Post create failed:", error?.message || error);
      res.status(503).json({ error: "Your post could not be published. Please retry." });
    }
  });

  app.post("/api/discover/posts/:postId/like", requireUser, requireCsrf, async (req, res) => {
    try {
      const collection = getPostsCollection();
      let post = collection
        ? await collection.findOne({ _id: req.params.postId, deletedAt: { $exists: false } })
        : memoryPosts.get(req.params.postId);
      if (!post || usersAreBlocked(post.authorKey, req.userKey)) {
        return res.status(404).json({ error: "This post is no longer available." });
      }
      const liked = (post.likes || []).includes(req.userKey);
      if (collection) {
        await collection.updateOne(
          { _id: post._id },
          liked ? { $pull: { likes: req.userKey } } : { $addToSet: { likes: req.userKey } },
        );
        post = await collection.findOne({ _id: post._id });
      } else {
        post.likes = liked
          ? (post.likes || []).filter((key) => key !== req.userKey)
          : [...(post.likes || []), req.userKey];
      }
      res.json({ ok: true, liked: !liked, likeCount: (post.likes || []).length });
    } catch (error) {
      console.warn("[NovynDiscover] Like update failed:", error?.message || error);
      res.status(503).json({ error: "Your reaction could not be saved." });
    }
  });

  app.post("/api/discover/posts/:postId/vote", requireUser, requireCsrf, async (req, res) => {
    const optionIndex = Number(req.body?.optionIndex);
    if (!Number.isInteger(optionIndex) || optionIndex < 0 || optionIndex > 3) {
      return res.status(400).json({ error: "Choose a valid poll option." });
    }
    try {
      const collection = getPostsCollection();
      let post = collection
        ? await collection.findOne({ _id: req.params.postId, type: "poll", deletedAt: { $exists: false } })
        : memoryPosts.get(req.params.postId);
      if (!post || post.type !== "poll" || usersAreBlocked(post.authorKey, req.userKey)) {
        return res.status(404).json({ error: "This poll is no longer available." });
      }
      if (optionIndex >= (post.options || []).length) {
        return res.status(400).json({ error: "Choose a valid poll option." });
      }
      if (collection) {
        await collection.updateOne({ _id: post._id }, { $pull: { "options.$[].voters": req.userKey } });
        await collection.updateOne(
          { _id: post._id },
          { $addToSet: { ["options." + optionIndex + ".voters"]: req.userKey } },
        );
        post = await collection.findOne({ _id: post._id });
      } else {
        post.options.forEach((option) => {
          option.voters = (option.voters || []).filter((key) => key !== req.userKey);
        });
        post.options[optionIndex].voters.push(req.userKey);
      }
      res.json({ ok: true, post: serializePost(post, req.userKey) });
    } catch (error) {
      console.warn("[NovynDiscover] Poll vote failed:", error?.message || error);
      res.status(503).json({ error: "Your vote could not be saved." });
    }
  });

  app.get("/api/discover/posts/:postId/comments", requireUser, async (req, res) => {
    try {
      const collection = getPostsCollection();
      const post = collection
        ? await collection.findOne({ _id: req.params.postId, deletedAt: { $exists: false } })
        : memoryPosts.get(req.params.postId);
      if (!post || usersAreBlocked(post.authorKey, req.userKey)) {
        return res.status(404).json({ error: "This post is no longer available." });
      }
      const comments = (post.comments || [])
        .filter((comment) => !usersAreBlocked(comment.authorKey, req.userKey))
        .slice(-100)
        .map((comment) => ({
          id: String(comment.id), author: comment.author || {}, text: String(comment.text || ""),
          createdAt: Number(comment.createdAt) || 0,
        }));
      res.json({ ok: true, comments });
    } catch (error) {
      console.warn("[NovynDiscover] Comments read failed:", error?.message || error);
      res.status(503).json({ error: "Comments are temporarily unavailable." });
    }
  });

  app.post("/api/discover/posts/:postId/comments", requireUser, requireCsrf, async (req, res) => {
    const text = cleanText(req.body?.text, 500);
    if (!text) return res.status(400).json({ error: "Write a comment first." });
    if (!allowAction(req.userKey, "create-comment", 12, 60_000)) {
      return res.status(429).json({ error: "You are commenting too quickly. Please try again shortly." });
    }
    const comment = {
      id: crypto.randomUUID(), authorKey: req.userKey, author: authorFor(req.userKey), text, createdAt: Date.now(),
    };
    try {
      const collection = getPostsCollection();
      const post = collection
        ? await collection.findOne({ _id: req.params.postId, deletedAt: { $exists: false } })
        : memoryPosts.get(req.params.postId);
      if (!post || usersAreBlocked(post.authorKey, req.userKey)) {
        return res.status(404).json({ error: "This post is no longer available." });
      }
      if (collection) await collection.updateOne({ _id: post._id }, { $push: { comments: comment } });
      else post.comments = [...(post.comments || []), comment];
      res.status(201).json({ ok: true, comment: {
        id: comment.id, author: comment.author, text: comment.text, createdAt: comment.createdAt,
      } });
    } catch (error) {
      console.warn("[NovynDiscover] Comment create failed:", error?.message || error);
      res.status(503).json({ error: "Your comment could not be added." });
    }
  });

  app.get("/api/discover/communities", requireUser, async (req, res) => {
    try {
      await ensureSeedCommunities();
      const collection = getCommunitiesCollection();
      const search = cleanText(req.query.q, 80).toLowerCase();
      const communities = collection
        ? await collection.find({
            $or: [{ isPrivate: { $ne: true } }, { ownerKey: req.userKey }, { members: req.userKey }],
          }).sort({ isSeed: -1, name: 1 }).limit(80).toArray()
        : Array.from(memoryCommunities.values()).filter((community) =>
            community.isPrivate !== true || community.ownerKey === req.userKey ||
            (community.members || []).includes(req.userKey),
          );
      const visible = communities.filter((community) =>
        !search || (community.name + " " + community.description + " " + community.category).toLowerCase().includes(search),
      );
      res.json({ ok: true, communities: visible.map((community) => serializeCommunity(community, req.userKey)) });
    } catch (error) {
      console.warn("[NovynDiscover] Community list failed:", error?.message || error);
      res.status(503).json({ error: "Communities are temporarily unavailable." });
    }
  });

  app.post("/api/discover/communities", requireUser, requireCsrf, async (req, res) => {
    const input = normalizeCommunityInput(req.body);
    if (input.error) return res.status(400).json({ error: input.error });
    if (!allowAction(req.userKey, "create-community", 3, 10 * 60_000)) {
      return res.status(429).json({ error: "Please wait before creating another community." });
    }
    const inviteCode = input.isPrivate ? crypto.randomBytes(5).toString("hex").toUpperCase() : "";
    const community = {
      _id: "community-" + crypto.randomUUID(),
      ...input,
      inviteCode,
      ownerKey: req.userKey,
      members: [req.userKey],
      createdAt: Date.now(),
      isSeed: false,
    };
    try {
      const collection = getCommunitiesCollection();
      if (collection) await collection.insertOne(community);
      else memoryCommunities.set(community._id, community);
      res.status(201).json({
        ok: true,
        community: serializeCommunity(community, req.userKey),
        ...(inviteCode ? { inviteCode } : {}),
      });
    } catch (error) {
      console.warn("[NovynDiscover] Community create failed:", error?.message || error);
      res.status(503).json({ error: "Your community could not be created." });
    }
  });

  app.post("/api/discover/communities/:communityId/join", requireUser, requireCsrf, async (req, res) => {
    try {
      const collection = getCommunitiesCollection();
      let community = collection
        ? await collection.findOne({ _id: req.params.communityId, isPrivate: { $ne: true } })
        : memoryCommunities.get(req.params.communityId);
      if (!community || community.isPrivate === true) {
        return res.status(404).json({ error: "This public community is not available." });
      }
      if (collection) {
        await collection.updateOne({ _id: community._id }, { $addToSet: { members: req.userKey } });
        community = await collection.findOne({ _id: community._id });
      } else {
        community.members = Array.from(new Set([...(community.members || []), req.userKey]));
      }
      res.json({ ok: true, community: serializeCommunity(community, req.userKey) });
    } catch (error) {
      console.warn("[NovynDiscover] Community join failed:", error?.message || error);
      res.status(503).json({ error: "You could not join this community." });
    }
  });

  app.post("/api/discover/communities/join-by-code", requireUser, requireCsrf, async (req, res) => {
    const inviteCode = cleanText(req.body?.inviteCode, 20).toUpperCase();
    if (!inviteCode) return res.status(400).json({ error: "Enter a community invite code." });
    try {
      const collection = getCommunitiesCollection();
      let community = collection
        ? await collection.findOne({ inviteCode, isPrivate: true })
        : Array.from(memoryCommunities.values()).find((item) => item.inviteCode === inviteCode);
      if (!community) return res.status(404).json({ error: "That invite code is not valid." });
      if (collection) {
        await collection.updateOne({ _id: community._id }, { $addToSet: { members: req.userKey } });
        community = await collection.findOne({ _id: community._id });
      } else {
        community.members = Array.from(new Set([...(community.members || []), req.userKey]));
      }
      res.json({ ok: true, community: serializeCommunity(community, req.userKey) });
    } catch (error) {
      console.warn("[NovynDiscover] Private community join failed:", error?.message || error);
      res.status(503).json({ error: "The invite could not be used right now." });
    }
  });

  app.post("/api/discover/communities/:communityId/leave", requireUser, requireCsrf, async (req, res) => {
    try {
      const collection = getCommunitiesCollection();
      const community = collection
        ? await collection.findOne({ _id: req.params.communityId })
        : memoryCommunities.get(req.params.communityId);
      if (!community) return res.status(404).json({ error: "Community not found." });
      if (community.ownerKey === req.userKey) {
        return res.status(400).json({ error: "The creator cannot leave their own community." });
      }
      if (collection) await collection.updateOne({ _id: community._id }, { $pull: { members: req.userKey } });
      else community.members = (community.members || []).filter((key) => key !== req.userKey);
      const updated = collection ? await collection.findOne({ _id: community._id }) : community;
      res.json({ ok: true, community: serializeCommunity(updated, req.userKey) });
    } catch (error) {
      console.warn("[NovynDiscover] Community leave failed:", error?.message || error);
      res.status(503).json({ error: "You could not leave this community." });
    }
  });

  app.post("/api/discover/reports", requireUser, requireCsrf, async (req, res) => {
    const targetType = cleanText(req.body?.targetType, 20);
    const targetId = cleanText(req.body?.targetId, 100);
    const reason = cleanText(req.body?.reason, 40);
    const allowedTypes = new Set(["post", "comment", "message", "community"]);
    const allowedReasons = new Set(["spam", "harassment", "hate", "unsafe", "other"]);
    if (!allowedTypes.has(targetType) || !targetId || !allowedReasons.has(reason)) {
      return res.status(400).json({ error: "Choose a valid report reason." });
    }
    if (!allowAction(req.userKey, "create-report", 10, 60_000)) {
      return res.status(429).json({ error: "You have sent too many reports. Please try again later." });
    }
    const report = {
      _id: crypto.randomUUID(),
      reporterKey: req.userKey,
      targetType,
      targetId,
      reason,
      details: cleanText(req.body?.details, 300),
      createdAt: Date.now(),
      status: "open",
    };
    try {
      const collection = getReportsCollection();
      if (collection) await collection.insertOne(report);
      else memoryReports.push(report);
      res.status(201).json({ ok: true });
    } catch (error) {
      if (error?.code === 11000) return res.status(409).json({ error: "You have already reported this item." });
      console.warn("[NovynDiscover] Report create failed:", error?.message || error);
      res.status(503).json({ error: "Your report could not be sent." });
    }
  });
}

module.exports = {
  DEFAULT_COMMUNITIES,
  COMMUNITY_CATEGORIES,
  normalizePostInput,
  normalizeCommunityInput,
  serializePost,
  serializeCommunity,
  registerDiscoverRoutes,
};
