const test = require('node:test');
const assert = require('node:assert/strict');
const { normalizePresenceMode } = require('../server/core/normalization');

test('legacy offline values normalize to invisible instead of defaulting to online', () => {
  assert.equal(normalizePresenceMode('offline'), 'invisible');
  assert.equal(normalizePresenceMode(' OFFLINE '), 'invisible');
});

test('supported presence modes are preserved', () => {
  assert.equal(normalizePresenceMode('online'), 'online');
  assert.equal(normalizePresenceMode('away'), 'away');
  assert.equal(normalizePresenceMode('busy'), 'busy');
  assert.equal(normalizePresenceMode('invisible'), 'invisible');
});

test('unknown presence values retain the requested safe fallback', () => {
  assert.equal(normalizePresenceMode('unknown'), 'online');
  assert.equal(normalizePresenceMode('unknown', 'offline'), 'offline');
});
