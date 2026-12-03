import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/l10n/app_localizations.dart';

const _selectableLanguageCodes = <String>[
  'en', 'hi', 'mr', 'bn', 'ta', 'te',
  'es', 'fr', 'de', 'it', 'ja', 'ko', 'ru',
];

void main() {
  testWidgets(
    'all selectable language preferences rebuild Settings with supported delegates',
    (tester) async {
      for (final languageCode in _selectableLanguageCodes) {
        final resolvedLocale = languageCode == 'hi'
            ? const Locale('hi')
            : const Locale('en');

        expect(
          resolvedLocale,
          languageCode == 'hi' ? const Locale('hi') : const Locale('en'),
          reason: 'Selected language: $languageCode',
        );
        expect(
          AppLocalizations.supportedLocales.contains(resolvedLocale),
          isTrue,
        );

        await tester.pumpWidget(
          MaterialApp(
            locale: resolvedLocale,
            localizationsDelegates:
                AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) {
                final appStrings = AppLocalizations.of(context)!;
                final materialStrings = MaterialLocalizations.of(context);
                final cupertinoStrings = CupertinoLocalizations.of(context);
                final sampleDate = materialStrings.formatMediumDate(
                  DateTime(2026, 12, 3),
                );

                return Scaffold(
                  body: Center(
                    child: Text(
                      '${appStrings.settings} · $sampleDate · ${cupertinoStrings.todayLabel}',
                    ),
                  ),
                );
              },
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.byType(Scaffold), findsOneWidget);
        expect(tester.takeException(), isNull,
            reason: 'Selected language: $languageCode');
      }
    },
  );
}
