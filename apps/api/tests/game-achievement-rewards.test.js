"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {
  evaluateGameAchievements,
  getGameAchievementReward,
  isGameAchievementUnlocked,
} = require("../server/games/achievement-rewards");

function match(id, gameType, result, minute, overrides = {}) {
  return {
    id,
    gameType,
    result,
    playedAt: new Date(Date.UTC(2026, 10, 1, 0, minute)).toISOString(),
    source: "server",
    ...overrides,
  };
}

test("game achievement progress is derived only from verified human matches", () => {
  const progress = evaluateGameAchievements([
    match("1", "tictactoe", "win", 1),
    match("2", "tictactoe", "win", 2),
    match("3", "rps", "win", 3),
    match("4", "chess", "win", 4),
    match("5", "rajamantri", "loss", 5),
    match("bot", "chess", "win", 6, { isBotMatch: true }),
    match("client", "chess", "win", 7, { source: "client" }),
  ]);

  assert.equal(progress.first_match, 1);
  assert.equal(progress.getting_started, 5);
  assert.equal(progress.first_victory, 1);
  assert.equal(progress.hat_trick, 2);
  assert.equal(progress.all_rounder, 4);
});

test("same-game win streak requirements do not combine wins from other games", () => {
  const alternating = evaluateGameAchievements([
    match("1", "tictactoe", "win", 1),
    match("2", "rps", "win", 2),
    match("3", "tictactoe", "win", 3),
    match("4", "rps", "win", 4),
    match("5", "tictactoe", "win", 5),
  ]);
  assert.equal(alternating.hat_trick, 3);
  assert.equal(alternating.unstoppable, 3);
});

test("claim eligibility uses capped progress and known reward IDs only", () => {
  const matches = Array.from({ length: 5 }, (_, index) =>
    match(String(index), "chess", "win", index + 1),
  );
  assert.equal(isGameAchievementUnlocked(matches, "unstoppable"), true);
  assert.equal(isGameAchievementUnlocked(matches, "getting_started"), true);
  assert.equal(isGameAchievementUnlocked(matches, "all_rounder"), false);
  assert.equal(isGameAchievementUnlocked(matches, "not-real"), false);
  assert.deepEqual(getGameAchievementReward("unstoppable"), { xp: 200, target: 5 });
  assert.equal(getGameAchievementReward("not-real"), null);
});
