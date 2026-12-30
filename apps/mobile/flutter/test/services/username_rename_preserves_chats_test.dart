import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:novyn/models/chat_models.dart';
import 'package:novyn/models/user_model.dart';
import 'package:novyn/services/local_db_service.dart';
import 'package:novyn/services/sync_service.dart';

void main() {
  late Directory testDirectory;

  setUp(() async {
    testDirectory = await Directory.systemTemp.createTemp(
      'novyn-username-rename-',
    );
    Hive.init(testDirectory.path);
    Hive.registerAdapter(ChatAdapter());
    Hive.registerAdapter(MessageAdapter());
    Hive.registerAdapter(UserModelAdapter());
    await SyncService().deactivateAccount();
    await LocalDbService.init();
    await LocalDbService.setAccountScope('zingotchi');
  });

  tearDown(() async {
    await SyncService().deactivateAccount();
    await LocalDbService.close();
    await Hive.close();
    if (await testDirectory.exists()) {
      await testDirectory.delete(recursive: true);
    }
  });

  test('username changes keep chats under the immutable account ID', () async {
    const accountId = '123e4567-e89b-42d3-a456-426614174000';

    await LocalDbService.saveMessage(
      Message(
        id: 'message-1',
        text: 'Keep this chat',
        isFromMe: true,
        chatId: 'friend_username',
        senderId: 'zingotchi',
      ),
    );
    await SyncService().activateAccount('zingotchi');
    await SyncService().addPendingMessage(PendingMessage(
      accountId: 'zingotchi',
      tempId: 'pending-1',
      text: 'Offline message should stay queued',
      receiverId: 'friend_username',
      chatId: 'friend_username',
      createdAt: DateTime.utc(2026, 12, 30),
    ));

    // Mirror the username-change flow: pause the queue, then migrate the
    // previous handle-owned cache into the permanent account ID.
    await SyncService().deactivateAccount();
    await LocalDbService.activateAccount(
      accountId,
      previousUsernames: const <String>['zingotchi'],
    );
    await SyncService().activateAccount(accountId);
    expect(SyncService().pendingMessages, hasLength(1));
    expect(SyncService().pendingMessages.single.accountId, accountId);

    await LocalDbService.setAccountUsername('zingotchi');
    await LocalDbService.setAccountUsername('harsh');

    expect(await LocalDbService.getAccountScope(), accountId);
    final messages = await LocalDbService.getMessages('friend_username');
    expect(messages, hasLength(1));
    expect(messages.single.text, 'Keep this chat');
    expect(messages.single.senderId, 'zingotchi');

    final backup = await LocalDbService.exportChatBackupData();
    expect(backup['username'], 'harsh');
    expect(backup['accountId'], accountId);

    // The old cache is retained as a non-destructive recovery copy.
    final originalMessages = await Hive.openBox<Message>('messages');
    expect(originalMessages.get('message-1')?.text, 'Keep this chat');
  });
}
