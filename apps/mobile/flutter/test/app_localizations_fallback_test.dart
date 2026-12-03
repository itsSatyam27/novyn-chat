import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/l10n/app_localizations.dart';

void main() {
  testWidgets('selectable Marathi locale safely falls back to English strings',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('mr'),
        localizationsDelegates: [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: _LocalizationProbe(),
      ),
    );

    expect(find.text('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selectable regional locales are accepted by app localization',
      (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const _LocalizationProbe(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget, reason: locale.toString());
      expect(tester.takeException(), isNull, reason: locale.toString());
    }
  });
}

class _LocalizationProbe extends StatelessWidget {
  const _LocalizationProbe();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Text(AppLocalizations.of(context)!.settings),
    );
  }
}
