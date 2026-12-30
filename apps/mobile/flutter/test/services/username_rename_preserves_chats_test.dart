import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:novyn/models/chat_models.dart';
import 'package:novyn/models/user_model.dart';
import 'package:novyn/services/local_db_service.dart';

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
    await LocalDbService.init();
    await LocalDbService.setAccountScope('zingotchi');
  });

  tearDown(() async {
    await LocalDbService.close();
    await Hive.close();
    if (await testDirectory.exists()) {
      await testDirectory.delete(recursive: true);
    }
  });

  test('renaming a username keeps local messages in the new account cache',
      () async {
    await LocalDbService.saveMessage(
      Message(
        id: 'message-1',
        text: 'Keep this chat',
        isFromMe: true,
        chatId: 'friend_username',
        senderId: 'zingotchi',
      ),
    );

    await LocalDbService.renameAccountScope('zingotchi', 'harsh');

    expect(await LocalDbService.getAccountScope(), 'harsh');
    final messages = await LocalDbService.getMessages('friend_username');
    expect(messages, hasLength(1));
    expect(messages.single.text, 'Keep this chat');
    expect(messages.single.senderId, 'harsh');

    // The original namespace is intentionally retained as a recovery copy.
    final oldMessages = await Hive.openBox<Message>('messages');
    expect(oldMessages.get('message-1')?.text, 'Keep this chat');
  });
}
