"use strict";

const ACHIEVEMENT_REWARDS = Object.freeze({
  first_match: Object.freeze({ xp: 25, target: 1 }),
  getting_started: Object.freeze({ xp: 40, target: 5 }),
  game_regular: Object.freeze({ xp: 100, target: 25 }),
  first_victory: Object.freeze({ xp: 50, target: 1 }),
  five_wins: Object.freeze({ xp: 75, target: 5 }),
  hat_trick: Object.freeze({ xp: 100, target: 3 }),
  unstoppable: Object.freeze({ xp: 200, target: 5 }),
  all_rounder: Object.freeze({ xp: 150, target: 4 }),
});

function normalizeGameType(value) {
  const normalized = String(value || "").toLowerCase().replace(/[^a-z0-9]/g, "");
  if (normalized === "rockpaperscissors") return "rps";
  if (normalized === "rmcs") return "rajamantri";
  return ["tictactoe", "rps", "chess", "rajamantri"].includes(normalized)
    ? normalized
    : null;
}

function evaluateGameAchievements(matches) {
  const eligible = (Array.isArray(matches) ? matches : [])
    .filter((match) =>
      match &&
      match.source === "server" &&
      match.isBotMatch !== true &&
      ["win", "loss", "draw"].includes(match.result) &&
      normalizeGameType(match.gameType) !== null &&
      Number.isFinite(Date.parse(match.playedAt))
    )
    .map((match) => ({
      id: String(match.id || match._id || ""),
      gameType: normalizeGameType(match.gameType),
      result: match.result,
      playedAt: Date.parse(match.playedAt),
    }))
    .sort((a, b) =>
      a.playedAt - b.playedAt || a.id.localeCompare(b.id)
    );

  let wins = 0;
  let bestStreak = 0;
  const currentStreaks = new Map();
  const seenGames = new Set();

  for (const match of eligible) {
    seenGames.add(match.gameType);
    if (match.result === "win") {
      wins += 1;
      const streak = (currentStreaks.get(match.gameType) || 0) + 1;
      currentStreaks.set(match.gameType, streak);
      bestStreak = Math.max(bestStreak, streak);
    } else {
      currentStreaks.set(match.gameType, 0);
    }
  }

  const progress = {
    first_match: eligible.length,
    getting_started: eligible.length,
    game_regular: eligible.length,
    first_victory: wins,
    five_wins: wins,
    hat_trick: bestStreak,
    unstoppable: bestStreak,
    all_rounder: seenGames.size,
  };

  return Object.fromEntries(
    Object.entries(ACHIEVEMENT_REWARDS).map(([id, reward]) => [
      id,
      Math.min(progress[id] || 0, reward.target),
    ]),
  );
}

function isGameAchievementUnlocked(matches, achievementId) {
  const reward = ACHIEVEMENT_REWARDS[achievementId];
  if (!reward) return false;
  const progress = evaluateGameAchievements(matches);
  return (progress[achievementId] || 0) >= reward.target;
}

function getGameAchievementReward(achievementId) {
  return ACHIEVEMENT_REWARDS[achievementId] || null;
}

module.exports = {
  ACHIEVEMENT_REWARDS,
  evaluateGameAchievements,
  getGameAchievementReward,
  isGameAchievementUnlocked,
  normalizeGameType,
};
