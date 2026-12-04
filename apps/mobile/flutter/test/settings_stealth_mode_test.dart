import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:novyn/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stealth Mode setting', () {
    test('defaults to off when no preference has been saved', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();

      await settings.load();

      expect(settings.stealthModeEnabled, isFalse);
    });

    test('updates the in-memory value immediately before local persistence completes', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();

      await settings.load();

      final update = settings.setStealthMode(true);
      expect(settings.stealthModeEnabled, isTrue);

      await update;
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getBool('stealth_mode_enabled'), isTrue);
    });

    test('advances the revision when the selected value changes', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();

      await settings.load();
      final initialRevision = settings.stealthModeRevision;

      await settings.setStealthMode(true);
      final enabledRevision = settings.stealthModeRevision;

      expect(enabledRevision, greaterThan(initialRevision));

      await settings.setStealthMode(false);
      expect(settings.stealthModeRevision, greaterThan(enabledRevision));
    });

    test('does not alter visibility or notification privacy', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();

      await settings.load();
      await settings.setLastSeenVisibility('everyone');
      await settings.setProfilePhotoVisibility('contacts');

      await settings.setStealthMode(true);

      expect(settings.lastSeenVisibility, 'everyone');
      expect(settings.profilePhotoVisibility, 'contacts');
      expect(settings.hideNotificationContent, isFalse);
    });

    test('clears the legacy notification-hiding side effect from Stealth Mode', () async {
      SharedPreferences.setMockInitialValues({
        'stealth_mode_enabled': true,
        'hide_notification_content': true,
      });
      final settings = SettingsService();

      await settings.load();

      final preferences = await SharedPreferences.getInstance();
      expect(settings.stealthModeEnabled, isTrue);
      expect(settings.hideNotificationContent, isFalse);
      expect(preferences.getBool('hide_notification_content'), isFalse);
    });

    test('turning on App Lock disables message previews and prevents re-enabling', () async {
      SharedPreferences.setMockInitialValues({
        'app_lock_pin': '1234',
        'message_preview': true,
      });
      final settings = SettingsService();

      await settings.load();
      await settings.setAppLockEnabled(true);

      final preferences = await SharedPreferences.getInstance();
      expect(settings.appLockEnabled, isTrue);
      expect(settings.messagePreview, isFalse);
      expect(preferences.getBool('message_preview'), isFalse);
      await expectLater(
        settings.setMessagePreview(true),
        throwsStateError,
      );
    });

    test('persists changes and restores the saved value on load', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();

      await settings.load();
      await settings.setStealthMode(true);

      expect(settings.stealthModeEnabled, isTrue);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getBool('stealth_mode_enabled'), isTrue);

      final restoredSettings = SettingsService();
      await restoredSettings.load();
      expect(restoredSettings.stealthModeEnabled, isTrue);

      await restoredSettings.setStealthMode(false);
      expect(restoredSettings.stealthModeEnabled, isFalse);
      expect(preferences.getBool('stealth_mode_enabled'), isFalse);
    });
  });
}
