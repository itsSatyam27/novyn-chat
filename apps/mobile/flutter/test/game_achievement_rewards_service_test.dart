import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/services/game_achievement_rewards_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GameAchievementRewardsService.resetTestHandlers();
  });

  tearDown(GameAchievementRewardsService.resetTestHandlers);

  test('loads authoritative claimed achievement IDs and reward XP', () async {
    GameAchievementRewardsService.loadHandlerForTesting = () async => {
          'ok': true,
          'claimedIds': ['first_match', 'unstoppable', 'unknown_reward'],
          'totalBonusXp': 225,
        };

    final snapshot = await GameAchievementRewardsService.load('alice');

    expect(snapshot.claimedIds, {'first_match', 'unstoppable'});
    expect(snapshot.totalBonusXp, 225);
    expect(snapshot.isClaimed('first_match'), isTrue);
    expect(snapshot.isClaimed('not-real'), isFalse);
  });

  test('falls back to the per-account claim cache when offline', () async {
    SharedPreferences.setMockInitialValues({
      'novyn_game_achievement_claims_v1_alice': ['first_match', 'five_wins'],
    });
    GameAchievementRewardsService.loadHandlerForTesting = () async => null;

    final snapshot = await GameAchievementRewardsService.load('alice');

    expect(snapshot.claimedIds, {'first_match', 'five_wins'});
    expect(snapshot.totalBonusXp, 100);
  });

  test('claims an unlocked reward once and persists the claim per account', () async {
    var requests = 0;
    GameAchievementRewardsService.claimHandlerForTesting = (id) async {
      requests++;
      expect(id, 'unstoppable');
      return {'ok': true, 'claimed': true, 'rewardXp': 200};
    };

    final first = await GameAchievementRewardsService.claim(
      username: 'alice',
      achievementId: 'unstoppable',
    );
    final second = await GameAchievementRewardsService.claim(
      username: 'alice',
      achievementId: 'unstoppable',
    );

    expect(first, isTrue);
    expect(second, isTrue);
    expect(requests, 1);

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getStringList('novyn_game_achievement_claims_v1_alice'),
      contains('unstoppable'),
    );
  });

  test('rejects unknown achievement IDs and unsuccessful server claims', () async {
    var requests = 0;
    GameAchievementRewardsService.claimHandlerForTesting = (id) async {
      requests++;
      return {'ok': false};
    };

    expect(
      await GameAchievementRewardsService.claim(
        username: 'alice',
        achievementId: 'unknown',
      ),
      isFalse,
    );
    expect(
      await GameAchievementRewardsService.claim(
        username: 'alice',
        achievementId: 'unstoppable',
      ),
      isFalse,
    );
    expect(requests, 1);
  });

  test('reward cache is isolated by signed-in username', () async {
    GameAchievementRewardsService.claimHandlerForTesting = (id) async =>
        {'ok': true, 'claimed': true, 'rewardXp': 25};
    await GameAchievementRewardsService.claim(
      username: 'alice',
      achievementId: 'first_match',
    );

    GameAchievementRewardsService.loadHandlerForTesting = () async => null;
    final alice = await GameAchievementRewardsService.load('alice');
    final bob = await GameAchievementRewardsService.load('bob');

    expect(alice.isClaimed('first_match'), isTrue);
    expect(bob.isClaimed('first_match'), isFalse);
    expect(bob.totalBonusXp, 0);
  });
}
