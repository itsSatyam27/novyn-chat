import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:novyn/services/media_storage_service.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  test('download state is remembered per message and attachment URL', () async {
    const messageId = 'message-download-state-test';
    const originalUrl = 'https://cdn.example.test/files/report.pdf';
    const replacementUrl = 'https://cdn.example.test/files/revised-report.pdf';

    expect(
      await MediaStorageService.isAttachmentDownloaded(messageId, originalUrl),
      isFalse,
    );

    await MediaStorageService.markAttachmentDownloaded(
      messageId: messageId,
      url: originalUrl,
    );

    expect(
      await MediaStorageService.isAttachmentDownloaded(messageId, originalUrl),
      isTrue,
    );
    expect(
      await MediaStorageService.isAttachmentDownloaded(messageId, replacementUrl),
      isFalse,
    );
  });

  test('downloaded local path is only returned while the file exists', () async {
    final directory = await Directory.systemTemp.createTemp('novyn-media-test-');
    addTearDown(() async {
      await directory.delete(recursive: true);
    });
    final file = File('${directory.path}/voice-note.m4a');
    await file.writeAsBytes([1, 2, 3], flush: true);

    await MediaStorageService.markAttachmentDownloaded(
      messageId: 'message-local-path-test',
      url: 'https://cdn.example.test/voice/voice-note.m4a',
      localPath: file.path,
    );

    expect(
      await MediaStorageService.getDownloadedAttachmentPath(
        'message-local-path-test',
        'https://cdn.example.test/voice/voice-note.m4a',
      ),
      file.path,
    );

    await file.delete();
    expect(
      await MediaStorageService.getDownloadedAttachmentPath(
        'message-local-path-test',
        'https://cdn.example.test/voice/voice-note.m4a',
      ),
      isNull,
    );
  });
}
