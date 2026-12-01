import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/models/chat_preview.dart';
import 'package:novyn/models/user_model.dart';

void main() {
  final now = DateTime.utc(2026, 12, 1);

  ChatPreview preview({
    DateTime? deliveredAt,
    DateTime? seenAt,
  }) {
    return ChatPreview(
      chatId: 'friend',
      peerUid: 'friend',
      peer: UserModel(
        uid: 'friend',
        name: 'Friend',
        username: 'friend',
        email: '',
        bio: '',
        createdAt: now,
      ),
      lastMessage: 'Hello',
      lastTime: now,
      unreadCount: 0,
      lastMessageId: 'message-1',
      lastMessageFrom: 'me',
      lastMessageDeliveredAt: deliveredAt,
      lastMessageSeenAt: seenAt,
    );
  }

  test('latest outgoing preview resolves sent, received and seen states', () {
    expect(preview().lastMessageStatus, 'sent');
    expect(preview(deliveredAt: now).lastMessageStatus, 'delivered');
    expect(preview(deliveredAt: now, seenAt: now).lastMessageStatus, 'seen');
  });

  test('receipt metadata survives ChatPreview copyWith updates', () {
    final sent = preview();
    final delivered = sent.copyWith(lastMessageDeliveredAt: now);
    final seen = delivered.copyWith(lastMessageSeenAt: now);

    expect(delivered.lastMessageStatus, 'delivered');
    expect(seen.lastMessageStatus, 'seen');
    expect(seen.lastMessageFrom, 'me');
    expect(seen.lastMessageId, 'message-1');
  });
}
