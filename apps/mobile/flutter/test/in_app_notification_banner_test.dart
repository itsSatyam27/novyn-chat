import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/in_app_notification_banner.dart';

Widget _host(Widget child) => MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6556E8)),
      ),
      home: Scaffold(
        body: SafeArea(
          child: Align(alignment: Alignment.topCenter, child: child),
        ),
      ),
    );

void main() {
  group('capsule notifications', () {
    testWidgets('uses the compact pill by default', (tester) async {
      var opened = false;
      await tester.pumpWidget(_host(InAppNotificationBanner(
        title: 'Aarav',
        body: 'Bro, are you ready for a chess match?',
        leading: const CircleAvatar(child: Text('A')),
        onTap: () => opened = true,
      )));
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.text('Aarav'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
      expect(
        tester.getSize(find.byType(InAppNotificationBanner)).height,
        lessThan(80),
      );

      await tester.tap(find.text('Aarav'));
      expect(opened, isTrue);
    });

    testWidgets('incoming call shows reject and answer icon buttons',
        (tester) async {
      var answered = false;
      var declined = false;
      await tester.pumpWidget(_host(InAppNotificationBanner(
        title: 'Incoming voice call',
        body: 'Priya Nair is calling you',
        leading: const SizedBox(),
        actions: [
          InAppNotificationAction(
            label: 'Decline',
            destructive: true,
            onPressed: () => declined = true,
          ),
          InAppNotificationAction(
            label: 'Answer',
            primary: true,
            onPressed: () => answered = true,
          ),
        ],
      )));
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.byIcon(Icons.call_end_rounded), findsOneWidget);
      expect(find.byIcon(Icons.call_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.call_end_rounded));
      expect(declined, isTrue);
      await tester.tap(find.byIcon(Icons.call_rounded));
      expect(answered, isTrue);
    });

    testWidgets('disabled actions do not fire', (tester) async {
      var fired = false;
      await tester.pumpWidget(_host(InAppNotificationBanner(
        title: 'Game invitation',
        body: 'Aarav invited you to play Chess',
        leading: const SizedBox(),
        actions: [
          InAppNotificationAction(
            label: 'Accept',
            primary: true,
            enabled: false,
            onPressed: () => fired = true,
          ),
        ],
      )));
      await tester.pump(const Duration(milliseconds: 700));

      await tester.tap(find.byIcon(Icons.check_rounded));
      expect(fired, isFalse);
    });

    testWidgets('swiping up dismisses when onDismiss is provided',
        (tester) async {
      var dismissed = false;
      await tester.pumpWidget(_host(InAppNotificationBanner(
        title: 'Aarav',
        body: 'New message',
        leading: const CircleAvatar(child: Text('A')),
        onDismiss: () => dismissed = true,
      )));
      await tester.pump(const Duration(milliseconds: 700));

      await tester.drag(find.text('Aarav'), const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 400));
      expect(dismissed, isTrue);
    });
  });
}
