const test = require('node:test');
const assert = require('node:assert/strict');
const { buildUserSearchResults } = require('../server/users/search');

function makeUser(username, overrides = {}) {
  return {
    username,
    isRegistered: true,
    displayName: username.toUpperCase(),
    avatarId: `avatar-${username}`,
    bio: 'hello',
    createdAt: '2026-01-12T10:30:00.000Z',
    friends: new Set(),
    requests: new Set(),
    friendRequestPrivacy: 'everyone',
    messagePrivacy: 'friends',
    messageRequests: [],
    ...overrides,
  };
}

function searchFixture(users, options = {}) {
  const byName = new Map(users.map((user) => [user.username.toLowerCase(), user]));
  return buildUserSearchResults({
    users: byName,
    userKey: 'me',
    query: options.query || 'ali',
    usersAreBlocked: (left, right) =>
      options.blocked?.has(`${left}:${right}`) ||
      options.blocked?.has(`${right}:${left}`),
    privacyAllows: (user, viewer, setting) => {
      if (options.hidden?.has(`${user.username}:${setting}`) === true) return false;
      const audience = user[setting] || 'everyone';
      if (audience === 'nobody') return false;
      if (audience === 'friends') return user.friends?.has(viewer) === true;
      return true;
    },
    conversations: options.conversations || new Map(),
    getConversationKey: (left, right) => [left, right].sort().join(':'),
    getEffectivePresence: (key) => options.presence?.get(key) || 'offline',
    getVisibleLastSeen: (user) => user.lastSeenAt || null,
    limit: options.limit || 8,
  });
}

test('username search is case-insensitive and ranks exact and prefix matches first', () => {
  const me = makeUser('me');
  const contains = makeUser('xali');
  const prefix = makeUser('alice');
  const exact = makeUser('ali');
  const results = searchFixture([contains, exact, me, prefix]);

  assert.deepEqual(
    results.map((user) => user.username),
    ['ali', 'alice', 'xali'],
  );
});

test('username search excludes self, unregistered and blocked users while marking existing friends', () => {
  const me = makeUser('me');
  me.friends.add('alicia');
  const results = searchFixture([
    me,
    makeUser('alicia'),
    makeUser('alina', { isRegistered: false }),
    makeUser('alison'),
  ], { blocked: new Set(['me:alison']) });

  assert.deepEqual(results.map((user) => user.username), ['alicia']);
  assert.equal(results[0].requestStatus, 'friend');
  assert.equal(results[0].canRequest, false);
});

test('username search reports request state and respects friend-request privacy', () => {
  const me = makeUser('me');
  const sent = makeUser('alina');
  sent.requests.add('me');
  const incoming = makeUser('alison');
  me.requests.add('alison');
  const nobody = makeUser('alice', { friendRequestPrivacy: 'nobody' });
  const results = searchFixture([me, sent, incoming, nobody]);

  assert.equal(results.find((user) => user.username === 'alina').requestStatus, 'sent');
  assert.equal(results.find((user) => user.username === 'alison').requestStatus, 'incoming');
  assert.equal(results.find((user) => user.username === 'alice').canRequest, false);
});

test('username search limits profile data and honors avatar and presence privacy', () => {
  const me = makeUser('me');
  const alice = makeUser('alice', {
    email: 'private@example.com',
    age: 30,
    lastSeenAt: '2026-11-14T00:00:00.000Z',
  });
  const results = searchFixture([me, alice], {
    hidden: new Set(['alice:profilePhotoPrivacy']),
    presence: new Map([['alice', 'online']]),
  });
  const result = results[0];

  assert.equal(result.avatarId, '');
  assert.equal(result.online, true);
  assert.equal(result.createdAt, '2026-01-12T10:30:00.000Z');
  assert.equal(Object.hasOwn(result, 'email'), false);
  assert.equal(Object.hasOwn(result, 'age'), false);
});

test('Discover message availability follows the target message privacy', () => {
  const me = makeUser('me');
  me.friends.add('alifriend');
  const everyone = makeUser('alice', { messagePrivacy: 'everyone' });
  const friendOnly = makeUser('alifriend', { messagePrivacy: 'friends' });
  const nobody = makeUser('alinoone', { messagePrivacy: 'nobody' });

  const results = searchFixture([me, everyone, friendOnly, nobody]);
  assert.equal(results.find((user) => user.username === 'alice').canMessage, true);
  assert.equal(results.find((user) => user.username === 'alifriend').canMessage, true);
  assert.equal(results.find((user) => user.username === 'alinoone').canMessage, false);
  assert.equal(
    results.find((user) => user.username === 'alinoone').messageUnavailableReason,
    'This person is not accepting messages right now.',
  );
});

test('Discover message availability preserves accepted chats and blocks pending requests', () => {
  const me = makeUser('me', {
    messageRequests: [{ fromKey: 'alipast' }],
  });
  const past = makeUser('alipast', { messagePrivacy: 'nobody' });
  const previouslyConnected = makeUser('aliexisting', { messagePrivacy: 'nobody' });
  const pendingSender = makeUser('alipending', { messagePrivacy: 'everyone' });
  const conversations = new Map([
    ['aliexisting:me', [{ id: 'accepted-1', messageRequestStatus: undefined }]],
    ['alipast:me', [{ id: 'pending-1', messageRequestStatus: 'pending' }]],
  ]);

  const results = searchFixture([me, past, previouslyConnected, pendingSender], { conversations });
  assert.equal(results.find((user) => user.username === 'aliexisting').canMessage, true);
  assert.equal(results.find((user) => user.username === 'alipast').canMessage, false);
  assert.equal(results.find((user) => user.username === 'alipending').canMessage, true);
});

test('Discover privacy excludes profiles hidden from search', () => {
  const me = makeUser('me');
  const alice = makeUser('alice', { discoverPrivacy: 'everyone' });
  const hidden = makeUser('alihidden', { discoverPrivacy: 'nobody' });
  const results = searchFixture([me, alice, hidden]);
  assert.deepEqual(results.map((user) => user.username), ['alice']);
});
