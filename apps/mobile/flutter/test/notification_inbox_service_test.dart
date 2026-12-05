import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:novyn/services/notification_inbox_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final inbox = NotificationInboxService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'novyn_notification_account': 'alice',
    });
    await inbox.activate('alice');
    await inbox.clearAll();
  });

  group('Notification inbox persistence', () {
    test('stores messages once when socket and FCM report the same ID', () async {
      await inbox.record(
        account: 'alice',
        id: 'message:msg-1',
        category: InboxNotificationCategory.message,
        type: 'message',
        title: 'Aarav',
        body: 'See you tomorrow',
        username: 'aarav',
        chatId: 'aarav',
      );
      await inbox.record(
        account: 'alice',
        id: 'message:msg-1',
        category: InboxNotificationCategory.message,
        type: 'message',
        title: 'Aarav',
        body: 'See you tomorrow',
        username: 'aarav',
        chatId: 'aarav',
      );

      expect(inbox.items, hasLength(1));
      expect(inbox.items.single.body, 'See you tomorrow');
      expect(inbox.unreadCount, 1);
    });

    test('read state survives reload and mark all read', () async {
      await inbox.record(
        account: 'alice',
        id: 'request:req-1',
        category: InboxNotificationCategory.request,
        type: 'friend_request',
        title: 'Neha',
        body: 'sent you a friend request',
        username: 'neha',
      );
      await inbox.markRead('request:req-1');

      await inbox.activate('alice');

      expect(inbox.unreadCount, 0);
      expect(inbox.items.single.isRead, isTrue);
    });

    test('redacts message previews when privacy settings disable previews',
        () async {
      SharedPreferences.setMockInitialValues({
        'novyn_notification_account': 'alice',
        'message_preview': false,
      });
      await NotificationInboxService.recordPush({
        'type': 'message',
        'recipient': 'alice',
        'chat': 'aarav',
        'messageId': 'private-msg',
        'body': 'Sensitive message text',
      });
      await inbox.activate('alice');

      expect(inbox.items, hasLength(1));
      expect(inbox.items.single.body, 'You have a new message');
    });

    test('does not mix notification history between accounts', () async {
      await inbox.record(
        account: 'bob',
        id: 'message:bob-1',
        category: InboxNotificationCategory.message,
        type: 'message',
        title: 'Bob contact',
        body: 'Private to Bob',
      );

      await inbox.activate('alice');
      expect(inbox.items, isEmpty);

      await inbox.activate('bob');
      expect(inbox.items, hasLength(1));
      expect(inbox.items.single.body, 'Private to Bob');
    });

    test('clear and clear all remove persisted notifications', () async {
      await inbox.record(
        account: 'alice',
        id: 'message:msg-1',
        category: InboxNotificationCategory.message,
        type: 'message',
        title: 'Aarav',
        body: 'Hello',
      );
      await inbox.record(
        account: 'alice',
        id: 'call:call-1',
        category: InboxNotificationCategory.call,
        type: 'missed_call',
        title: 'Missed call',
        body: 'Rohan',
      );
      await inbox.clear('message:msg-1');
      expect(inbox.items.map((item) => item.id), ['call:call-1']);

      await inbox.clearAll();
      expect(inbox.items, isEmpty);
      expect(inbox.unreadCount, 0);
    });
  });
}
