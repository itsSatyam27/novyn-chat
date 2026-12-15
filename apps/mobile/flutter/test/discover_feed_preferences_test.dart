import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:novyn/services/discover_feed_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Discover feed preferences', () {
    test('all feed sections are visible by default', () async {
      SharedPreferences.setMockInitialValues({});
      final values = await DiscoverFeedPreferences.loadForAccount('satyam');
      expect(values, DiscoverFeedPreferences.defaults);
    });

    test('feed visibility persists independently per account', () async {
      SharedPreferences.setMockInitialValues({});
      await DiscoverFeedPreferences.saveForAccount('alice', 'gaming', false);

      final alice = await DiscoverFeedPreferences.loadForAccount('alice');
      final bob = await DiscoverFeedPreferences.loadForAccount('bob');

      expect(alice['gaming'], isFalse);
      expect(alice['forYou'], isTrue);
      expect(bob['gaming'], isTrue);
    });

    test('unknown feed identifiers are rejected', () async {
      SharedPreferences.setMockInitialValues({});
      await expectLater(
        DiscoverFeedPreferences.saveForAccount('alice', 'unknown', false),
        throwsArgumentError,
      );
    });
  });
}
