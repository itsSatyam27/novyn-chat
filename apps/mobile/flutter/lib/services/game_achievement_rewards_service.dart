import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';

class GameAchievementRewardsSnapshot {
  const GameAchievementRewardsSnapshot({
    this.claimedIds = const <String>{},
    this.totalBonusXp = 0,
  });

  static const empty = GameAchievementRewardsSnapshot();

  final Set<String> claimedIds;
  final int totalBonusXp;

  bool isClaimed(String achievementId) => claimedIds.contains(achievementId);
}

class GameAchievementRewardsService {
  GameAchievementRewardsService._();

  static const Map<String, int> rewardXp = <String, int>{
    'first_match': 25,
    'getting_started': 40,
    'game_regular': 100,
    'first_victory': 50,
    'five_wins': 75,
    'hat_trick': 100,
    'unstoppable': 200,
    'all_rounder': 150,
  };

  static Future<Map<String, dynamic>?> Function()? loadHandlerForTesting;
  static Future<Map<String, dynamic>?> Function(String id)?
      claimHandlerForTesting;

  static String _cacheKey(String username) =>
      'novyn_game_achievement_claims_v1_${Uri.encodeComponent(username.trim().toLowerCase())}';

  static int _bonusFor(Set<String> ids) => ids.fold<int>(
        0,
        (total, id) => total + (rewardXp[id] ?? 0),
      );

  static Future<GameAchievementRewardsSnapshot> load(String username) async {
    if (username.trim().isEmpty) return GameAchievementRewardsSnapshot.empty;

    SharedPreferences? prefs;
    var cachedIds = <String>{};
    try {
      prefs = await SharedPreferences.getInstance();
      cachedIds = (prefs.getStringList(_cacheKey(username)) ?? const <String>[])
          .where(rewardXp.containsKey)
          .toSet();
    } catch (_) {
      // Continue with the server read if local storage is unavailable.
    }

    try {
      final loader = loadHandlerForTesting;
      final response = loader == null
          ? await ApiService.getGameAchievementRewards()
          : await loader();
      if (response != null && response['ok'] == true) {
        final ids = (response['claimedIds'] as List? ?? const <dynamic>[])
            .map((id) => id.toString())
            .where(rewardXp.containsKey)
            .toSet();
        if (prefs != null) {
          await prefs.setStringList(_cacheKey(username), ids.toList());
        }
        return GameAchievementRewardsSnapshot(
          claimedIds: Set<String>.unmodifiable(ids),
          totalBonusXp: _bonusFor(ids),
        );
      }
    } catch (error) {
      debugPrint('[NovynGames] Achievement claim cache retained: $error');
    }

    return GameAchievementRewardsSnapshot(
      claimedIds: Set<String>.unmodifiable(cachedIds),
      totalBonusXp: _bonusFor(cachedIds),
    );
  }

  static Future<bool> claim({
    required String username,
    required String achievementId,
  }) async {
    if (username.trim().isEmpty || !rewardXp.containsKey(achievementId)) {
      return false;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedIds = (prefs.getStringList(_cacheKey(username)) ?? const <String>[])
          .where(rewardXp.containsKey)
          .toSet();
      if (cachedIds.contains(achievementId)) return true;

      final handler = claimHandlerForTesting;
      final response = handler == null
          ? await ApiService.claimGameAchievementReward(achievementId)
          : await handler(achievementId);
      if (response == null || response['ok'] != true) return false;

      cachedIds.add(achievementId);
      await prefs.setStringList(_cacheKey(username), cachedIds.toList());
      return true;
    } catch (error) {
      debugPrint('[NovynGames] Achievement reward claim failed: $error');
      return false;
    }
  }

  @visibleForTesting
  static void resetTestHandlers() {
    loadHandlerForTesting = null;
    claimHandlerForTesting = null;
  }
}
