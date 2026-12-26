const test = require('node:test');
const assert = require('node:assert/strict');
const { buildProfileActivityEvents } = require('../server/profile/activity-feed');

test('builds a private timeline from chat, calls, friendships and group joins', () => {
  const userKey = 'alice';
  const users = new Map([
    ['alice', { username: 'alice', friends: new Set(['bob']), friendSince: { bob: '2026-12-01T10:00:00.000Z' }, callLogs: [
      { callId: 'call-1', callerId: 'alice', receiverId: 'bob', type: 'video', status: 'outgoing', createdAt: '2026-12-03T10:00:00.000Z' },
    ] }],
    ['bob', { username: 'bob', displayName: 'Bob' }],
    ['mallory', { username: 'mallory' }],
  ]);
  const groups = new Map([['group-1', {
    id: 'group-1', name: 'Study group', ownerKey: 'bob',
    members: new Set(['alice', 'bob']),
    memberSince: { alice: '2026-12-04T10:00:00.000Z' },
  }]]);
  const conversations = new Map([
    ['alice::bob', [
      { id: 'direct-1', fromKey: 'alice', toKey: 'bob', toType: 'friend', timestamp: '2026-12-05T10:00:00.000Z', expiresAt: '2027-01-05T10:00:00.000Z', text: 'private text must never leak' },
      { id: 'expired-1', fromKey: 'bob', toKey: 'alice', toType: 'friend', timestamp: '2026-12-06T10:00:00.000Z', expiresAt: '2026-12-07T10:00:00.000Z' },
      { id: 'not-mine', fromKey: 'mallory', toKey: 'bob', toType: 'friend', timestamp: '2026-12-08T10:00:00.000Z' },
      { id: 'deleted-1', fromKey: 'bob', toKey: 'alice', toType: 'friend', timestamp: '2026-12-07T10:00:00.000Z', deletedAt: '2026-12-07T10:01:00.000Z' },
    ]],
    ['group:group-1', [
      { id: 'group-msg-1', fromKey: 'bob', toKey: 'group-1', groupId: 'group-1', toType: 'group', timestamp: '2026-12-06T10:00:00.000Z', expiresAt: '2027-01-06T10:00:00.000Z' },
    ]],
  ]);

  const events = buildProfileActivityEvents({
    userKey, user: users.get(userKey), users, groups, conversations,
    now: Date.parse('2026-12-10T00:00:00.000Z'),
  });

  assert.deepEqual(events.map((event) => event.type), ['message', 'message', 'group', 'call', 'friend']);
  assert.equal(events[0].id, 'message:group-msg-1');
  assert.equal(events[1].id, 'message:direct-1');
  assert.equal(events.some((event) => event.id.includes('expired-1')), false);
  assert.equal(events.some((event) => event.id.includes('deleted-1')), false);
  assert.equal(JSON.stringify(events).includes('private text must never leak'), false);
  assert.equal(JSON.stringify(events).includes('ciphertext'), false);
});

test('does not invent join dates for legacy non-owner group members', () => {
  const events = buildProfileActivityEvents({
    userKey: 'alice',
    user: { username: 'alice', friends: new Set(), callLogs: [] },
    users: new Map([['alice', { username: 'alice' }]]),
    groups: new Map([['group-old', {
      id: 'group-old', name: 'Old group', ownerKey: 'bob',
      members: new Set(['alice', 'bob']), createdAt: '2026-01-01T00:00:00.000Z',
    }]]),
    conversations: new Map(),
    now: Date.parse('2026-12-10T00:00:00.000Z'),
  });
  assert.deepEqual(events, []);
});

test('returns only records belonging to the authenticated user', () => {
  const events = buildProfileActivityEvents({
    userKey: 'alice',
    user: { username: 'alice', friends: new Set(), callLogs: [] },
    users: new Map([['alice', { username: 'alice' }], ['bob', { username: 'bob' }]]),
    groups: new Map(),
    conversations: new Map([['bob::mallory', [
      { id: 'foreign', fromKey: 'bob', toKey: 'mallory', timestamp: '2026-12-08T10:00:00.000Z' },
    ]]]),
    now: Date.parse('2026-12-10T00:00:00.000Z'),
  });
  assert.deepEqual(events, []);
});

test('keeps durable event records after chat retention removes the message', () => {
  const user = {
    username: 'alice',
    friends: new Set(),
    callLogs: [],
    activityEvents: [
      { id: 'message:expired-but-recorded', type: 'message', title: 'Sent a message', description: '@bob', createdAt: '2026-12-01T10:00:00.000Z' },
    ],
  };
  const events = buildProfileActivityEvents({
    userKey: 'alice',
    user,
    users: new Map([['alice', user], ['bob', { username: 'bob' }]]),
    groups: new Map(),
    conversations: new Map(),
    now: Date.parse('2026-12-10T00:00:00.000Z'),
  });
  assert.equal(events.length, 1);
  assert.equal(events[0].id, 'message:expired-but-recorded');
  assert.equal(events[0].title, 'Sent a message');
});
