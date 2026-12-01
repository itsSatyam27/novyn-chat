import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/services/incoming_share_service.dart';

void main() {
  group('IncomingSharePayload', () {
    test('keeps shared text and multiple file attachments together', () {
      final payload = IncomingSharePayload.fromPlatformItems([
        {
          'type': 'text',
          'text': 'https://example.com/article',
          'mimeType': 'text/plain',
          'name': 'Shared text',
        },
        {
          'type': 'image',
          'path': '/cache/photo.jpg',
          'name': 'photo.jpg',
          'mimeType': 'image/jpeg',
        },
        {
          'type': 'file',
          'path': '/cache/notes.pdf',
          'name': 'notes.pdf',
          'mimeType': 'application/pdf',
        },
      ]);

      expect(payload, isNotNull);
      expect(payload!.text, 'https://example.com/article');
      expect(payload.files, hasLength(2));
      expect(payload.summary, '2 attachments');
    });

    test('ignores blank text-only shares', () {
      final payload = IncomingSharePayload.fromPlatformItems([
        {'type': 'text', 'text': '  '},
        {'type': 'unknown'},
      ]);

      expect(payload, isNull);
    });

    test('accepts a plain text share without an attachment', () {
      final payload = IncomingSharePayload.fromPlatformItems([
        {'type': 'text', 'text': 'Hello from another app'},
      ]);

      expect(payload, isNotNull);
      expect(payload!.text, 'Hello from another app');
      expect(payload.files, isEmpty);
    });
  });
}
