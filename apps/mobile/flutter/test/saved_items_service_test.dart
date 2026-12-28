import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/services/saved_items_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('saved references are isolated by signed-in account', () async {
    await SavedItemsService.save(
      username: 'alice',
      messageId: 'message-1',
      chatId: 'friend-1',
      isGroup: false,
      peerUid: 'friend-uid',
      peerUsername: 'friend',
      peerName: 'Friend',
      peerPhotoUrl: '',
    );

    expect((await SavedItemsService.load('alice')), hasLength(1));
    expect(await SavedItemsService.load('bob'), isEmpty);
  });

  test('duplicate saved reference is ignored', () async {
    final args = <String, dynamic>{
      'username': 'alice',
      'messageId': 'message-1',
      'chatId': 'friend-1',
      'isGroup': false,
      'peerUid': 'friend-uid',
      'peerUsername': 'friend',
      'peerName': 'Friend',
      'peerPhotoUrl': '',
    };

    expect(await SavedItemsService.save(
      username: args['username'] as String,
      messageId: args['messageId'] as String,
      chatId: args['chatId'] as String,
      isGroup: args['isGroup'] as bool,
      peerUid: args['peerUid'] as String,
      peerUsername: args['peerUsername'] as String,
      peerName: args['peerName'] as String,
      peerPhotoUrl: args['peerPhotoUrl'] as String,
    ), isTrue);
    expect(await SavedItemsService.save(
      username: args['username'] as String,
      messageId: args['messageId'] as String,
      chatId: args['chatId'] as String,
      isGroup: args['isGroup'] as bool,
      peerUid: args['peerUid'] as String,
      peerUsername: args['peerUsername'] as String,
      peerName: args['peerName'] as String,
      peerPhotoUrl: args['peerPhotoUrl'] as String,
    ), isFalse);
    expect(await SavedItemsService.load('alice'), hasLength(1));
  });

  test('remove deletes only the selected saved message reference', () async {
    await SavedItemsService.save(
      username: 'alice',
      messageId: 'message-1',
      chatId: 'friend-1',
      isGroup: false,
      peerUid: 'friend-uid',
      peerUsername: 'friend',
      peerName: 'Friend',
      peerPhotoUrl: '',
    );
    await SavedItemsService.save(
      username: 'alice',
      messageId: 'message-2',
      chatId: 'friend-1',
      isGroup: false,
      peerUid: 'friend-uid',
      peerUsername: 'friend',
      peerName: 'Friend',
      peerPhotoUrl: '',
    );

    final saved = await SavedItemsService.load('alice');
    await SavedItemsService.remove('alice', saved.first);

    final remaining = await SavedItemsService.load('alice');
    expect(remaining, hasLength(1));
    expect(remaining.single.messageId, isNot(saved.first.messageId));
  });
}
