"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const {
  normalizePostInput,
  normalizeCommunityInput,
  serializePost,
  serializeCommunity,
  registerDiscoverRoutes,
} = require("../server/routes/discover");
const { normalizeRoom } = require("../server/realtime/discover-global-chat");

function createRouteHarness() {
  const routes = new Map();
  const app = {
    get(path, ...handlers) { routes.set("GET " + path, handlers.at(-1)); },
    post(path, ...handlers) { routes.set("POST " + path, handlers.at(-1)); },
  };
  registerDiscoverRoutes({
    app,
    requireUser(_req, _res, next) { next(); },
    requireCsrf(_req, _res, next) { next(); },
    getPostsCollection: () => null,
    getCommunitiesCollection: () => null,
    getReportsCollection: () => null,
    getUser: (key) => ({ username: key, displayName: key }),
    usersAreBlocked: () => false,
  });
  return async (method, path, req = {}) => {
    const handler = routes.get(method + " " + path);
    assert.equal(typeof handler, "function", "route should be registered: " + method + " " + path);
    const response = {
      statusCode: 200,
      body: null,
      status(code) { this.statusCode = code; return this; },
      json(body) { this.body = body; return this; },
      set() { return this; },
    };
    await handler({
      userKey: "satyam",
      query: {},
      params: {},
      body: {},
      ...req,
    }, response);
    return response;
  };
}

test("text posts and polls validate input before persistence", () => {
  assert.deepEqual(normalizePostInput({ text: " Hello world " }), {
    type: "text",
    text: "Hello world",
    options: [],
  });
  assert.deepEqual(normalizePostInput({
    type: "poll",
    text: "Which game?",
    options: ["Chess", "Tic-Tac-Toe"],
  }), {
    type: "poll",
    text: "Which game?",
    options: ["Chess", "Tic-Tac-Toe"],
  });
  assert.match(normalizePostInput({ text: " " }).error, /Write something/);
  assert.match(normalizePostInput({ type: "poll", text: "Pick", options: ["Only one"] }).error, /two options/);
  assert.match(normalizePostInput({ type: "poll", text: "Pick", options: ["Same", "same"] }).error, /different/);
});

test("community input restricts categories and bounds public fields", () => {
  assert.deepEqual(normalizeCommunityInput({
    name: " Game Builders ",
    description: "Build together.",
    category: "Gaming",
    isPrivate: true,
  }), {
    name: "Game Builders",
    description: "Build together.",
    category: "Gaming",
    isPrivate: true,
  });
  assert.match(normalizeCommunityInput({ name: "A", description: "x", category: "Gaming" }).error, /3 characters/);
  assert.match(normalizeCommunityInput({ name: "Valid name", description: "x", category: "Unknown" }).error, /valid community category/);
});

test("post serialization exposes viewer-specific reaction and poll state", () => {
  const post = serializePost({
    _id: "post-1",
    type: "poll",
    text: "Choose",
    authorKey: "creator",
    author: { username: "creator", displayName: "Creator" },
    createdAt: 123,
    likes: ["satyam", "other"],
    comments: [{ id: "c1", authorKey: "other", author: { username: "other" }, text: "Hi" }],
    options: [
      { text: "A", voters: ["satyam"] },
      { text: "B", voters: ["other", "friend"] },
    ],
  }, "satyam");
  assert.equal(post.likeCount, 2);
  assert.equal(post.likedByMe, true);
  assert.equal(post.commentCount, 1);
  assert.equal(post.hasVoted, true);
  assert.equal(post.options[0].selected, true);
  assert.equal(post.options[0].percent, 33);
  assert.equal(post.options[1].percent, 67);
});

test("community serialization keeps membership and ownership private to the viewer", () => {
  const community = {
    _id: "community-1",
    name: "Gaming",
    description: "Play together",
    category: "Gaming",
    isPrivate: true,
    ownerKey: "satyam",
    members: ["satyam", "friend"],
  };
  assert.equal(serializeCommunity(community, "satyam").isOwner, true);
  assert.equal(serializeCommunity(community, "satyam").isMember, true);
  assert.equal(serializeCommunity(community, "other").isMember, false);
  assert.equal(Object.hasOwn(serializeCommunity(community, "satyam"), "emoji"), false);
});

test("discover room normalization accepts known global rooms and safe community IDs only", () => {
  assert.equal(normalizeRoom("GLOBAL"), "global");
  assert.equal(normalizeRoom("gaming"), "gaming");
  assert.equal(normalizeRoom("tech"), "tech");
  assert.equal(normalizeRoom("casual"), "casual");
  assert.equal(normalizeRoom("community:community-12345678"), "community:community-12345678");
  assert.equal(normalizeRoom("community:../../private"), "");
  assert.equal(normalizeRoom("admin"), "");
});

test("community settings are editable only by the community owner", async () => {
  const call = createRouteHarness();
  const created = await call("POST", "/api/discover/communities", {
    body: {
      name: "Game Friends",
      description: "Play and build together.",
      category: "Gaming",
      isPrivate: false,
    },
  });
  assert.equal(created.statusCode, 201);
  const communityId = created.body.community.id;

  const updated = await call("POST", "/api/discover/communities/:communityId/settings", {
    params: { communityId },
    body: {
      name: "Game Friends Plus",
      description: "A private place to play and build together.",
      category: "Gaming",
      isPrivate: true,
    },
  });
  assert.equal(updated.statusCode, 200);
  assert.equal(updated.body.community.name, "Game Friends Plus");
  assert.equal(updated.body.community.isPrivate, true);
  assert.equal(updated.body.community.isOwner, true);
  assert.match(updated.body.inviteCode, /^[A-F0-9]{10}$/);

  const denied = await call("POST", "/api/discover/communities/:communityId/settings", {
    userKey: "another-user",
    params: { communityId },
    body: {
      name: "Hijacked community",
      description: "This should not be saved.",
      category: "Gaming",
      isPrivate: false,
    },
  });
  assert.equal(denied.statusCode, 403);
  assert.equal(denied.body.error, "Only this community's admin can change its settings.");
});

test("feed, reactions, comments and polls work through authenticated route handlers", async () => {
  const call = createRouteHarness();
  const create = await call("POST", "/api/discover/posts", {
    body: { text: "Hello Novyn!" },
  });
  assert.equal(create.statusCode, 201);
  const postId = create.body.post.id;
  assert.equal(create.body.post.text, "Hello Novyn!");

  const feed = await call("GET", "/api/discover/posts");
  assert.equal(feed.body.posts.length, 1);
  assert.equal(feed.body.posts[0].id, postId);

  const liked = await call("POST", "/api/discover/posts/:postId/like", {
    params: { postId },
  });
  assert.equal(liked.body.liked, true);
  const unliked = await call("POST", "/api/discover/posts/:postId/like", {
    params: { postId },
  });
  assert.equal(unliked.body.liked, false);

  const comment = await call("POST", "/api/discover/posts/:postId/comments", {
    params: { postId },
    body: { text: "Welcome!" },
  });
  assert.equal(comment.statusCode, 201);
  const comments = await call("GET", "/api/discover/posts/:postId/comments", {
    params: { postId },
  });
  assert.equal(comments.body.comments[0].text, "Welcome!");

  const poll = await call("POST", "/api/discover/posts", {
    body: { type: "poll", text: "Choose", options: ["A", "B"] },
  });
  const pollId = poll.body.post.id;
  const vote = await call("POST", "/api/discover/posts/:postId/vote", {
    params: { postId: pollId },
    body: { optionIndex: 1 },
  });
  assert.equal(vote.body.post.hasVoted, true);
  assert.equal(vote.body.post.options[1].selected, true);
});

test("only user-created communities are discoverable; public join and private invite codes are enforced", async () => {
  const call = createRouteHarness();
  const initial = await call("GET", "/api/discover/communities");
  assert.deepEqual(initial.body.communities, []);

  const created = await call("POST", "/api/discover/communities", {
    body: {
      name: "Open Builders",
      description: "Build projects together.",
      category: "Technology",
    },
  });
  assert.equal(created.statusCode, 201);
  const publicId = created.body.community.id;

  const otherUserJoin = await call("POST", "/api/discover/communities/:communityId/join", {
    userKey: "friend",
    params: { communityId: publicId },
  });
  assert.equal(otherUserJoin.body.community.isMember, true);
  assert.equal(otherUserJoin.body.community.memberCount, 2);

  const privateCreated = await call("POST", "/api/discover/communities", {
    body: {
      name: "Private Circle",
      description: "Invite only.",
      category: "Casual",
      isPrivate: true,
    },
  });
  const inviteCode = privateCreated.body.inviteCode;
  assert.ok(inviteCode);
  const privateJoin = await call("POST", "/api/discover/communities/join-by-code", {
    userKey: "friend",
    body: { inviteCode },
  });
  assert.equal(privateJoin.body.community.isMember, true);
});

test("reports validate target type and moderation reason", async () => {
  const call = createRouteHarness();
  const invalid = await call("POST", "/api/discover/reports", {
    body: { targetType: "unknown", targetId: "post-1", reason: "spam" },
  });
  assert.equal(invalid.statusCode, 400);

  const valid = await call("POST", "/api/discover/reports", {
    body: { targetType: "post", targetId: "post-1", reason: "spam" },
  });
  assert.equal(valid.statusCode, 201);
});
