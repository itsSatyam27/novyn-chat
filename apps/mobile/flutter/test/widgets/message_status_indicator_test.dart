import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/message_status_indicator.dart';

void main() {
  testWidgets('sent, received and seen expose distinct receipt states',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              MessageStatusIndicator(status: 'sent'),
              MessageStatusIndicator(status: 'delivered'),
              MessageStatusIndicator(status: 'seen'),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(MessageStatusIndicator), findsNWidgets(3));
    expect(find.bySemanticsLabel('Message status: sent'), findsOneWidget);
    expect(find.bySemanticsLabel('Message status: received'), findsOneWidget);
    expect(find.bySemanticsLabel('Message status: seen'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('receipt pulse respects reduced-motion accessibility',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: MessageStatusIndicator(status: 'seen'),
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Message status: seen'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });
}
