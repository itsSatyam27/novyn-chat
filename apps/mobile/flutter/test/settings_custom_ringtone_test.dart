import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:novyn/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('custom incoming ringtone selection and app-private path persist locally', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService();

    await settings.load();
    await settings.setCustomRingtonePath('/app-support/ringtones/custom-call.mp3');
    await settings.setCallRingtone('Custom');

    final restored = SettingsService();
    await restored.load();

    expect(restored.callRingtone, 'Custom');
    expect(
      restored.customRingtonePath,
      '/app-support/ringtones/custom-call.mp3',
    );
  });

  test('cloud settings fall back to the built-in ringtone without a local custom file', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService();

    await settings.load();
    await settings.applyCloudSyncSnapshot({'callRingtone': 'Custom'});

    expect(settings.customRingtonePath, isNull);
    expect(settings.callRingtone, 'Binary');
  });
}
