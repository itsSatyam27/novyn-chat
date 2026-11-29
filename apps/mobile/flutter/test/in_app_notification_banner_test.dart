import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/in_app_notification_banner.dart';

void main() {
  testWidgets('notification card is compact and has no bottom time bar',
      (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6556E8)),
        ),
        home: Scaffold(
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: InAppNotificationBanner(
                title: 'Aarav',
                body: 'Bro, are you ready for a chess match?',
                leading: const CircleAvatar(child: Text('A')),
                actions: [
                  InAppNotificationAction(
                    label: 'Open chat',
                    primary: true,
                    onPressed: () => opened = true,
                  ),
                ],
                onDismiss: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Aarav'), findsOneWidget);
    expect(find.text('Bro, are you ready for a chess match?'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      tester.getSize(find.byType(InAppNotificationBanner)).height,
      lessThan(130),
    );

    await tester.tap(find.text('Open chat'));
    expect(opened, isTrue);
  });

  testWidgets('notification card follows the active dark theme', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        darkTheme: ThemeData.dark(),
        themeMode: ThemeMode.dark,
        home: const Scaffold(
          body: InAppNotificationBanner(
            title: 'Game complete',
            body: 'You won against Kabir',
            leading: CircleAvatar(child: Icon(Icons.emoji_events_rounded)),
          ),
        ),
      ),
    );

    expect(find.text('Game complete'), findsOneWidget);
    expect(find.text('You won against Kabir'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
