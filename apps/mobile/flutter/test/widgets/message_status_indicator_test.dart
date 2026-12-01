import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/message_status_indicator.dart';

void main() {
  testWidgets('sent, delivered and seen use the three dot states',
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
    expect(find.bySemanticsLabel('Message status: delivered'), findsOneWidget);
    expect(find.bySemanticsLabel('Message status: seen'), findsOneWidget);
  });
}
