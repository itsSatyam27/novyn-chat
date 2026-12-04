import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/services/settings_service.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('message preview guard explains why App Lock blocks enabling it',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_lock_pin': '1234'});
    final settings = SettingsService();
    await settings.load();
    await settings.setAppLockEnabled(true);

    var blocked = false;
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsService>.value(
        value: settings,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  blocked = NovynAlert.guardMessagePreviewEnable(context);
                },
                child: const Text('Enable preview'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Enable preview'));
    await tester.pump(const Duration(milliseconds: 600));

    expect(blocked, isTrue);
    expect(find.text('App Lock is on'), findsOneWidget);
    expect(
      find.text('Turn off App Lock before enabling message previews.'),
      findsOneWidget,
    );

    NovynAlert.hide();
    settings.dispose();
  });
}
