import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/services/incoming_share_service.dart';
import 'package:novyn/widgets/share_recipient_picker_redesigned.dart';

void main() {
  group('sharePreviewPresentationFor', () {
    test('recognizes an Instagram reel without exposing its long URL', () {
      final payload = IncomingSharePayload(
        id: 'share-1',
        items: const [
          IncomingShareItem(
            type: 'url',
            text: 'https://www.instagram.com/reel/DgXBMNKBduh/?igsh=abc123',
          ),
        ],
      );

      final preview = sharePreviewPresentationFor(payload);

      expect(preview.title, 'Instagram reel');
      expect(preview.subtitle, 'instagram.com');
      expect(preview.url, contains('/reel/DgXBMNKBduh/'));
    });

    test('uses a generic rich-link label for other websites', () {
      final payload = IncomingSharePayload(
        id: 'share-2',
        items: const [
          IncomingShareItem(
            type: 'text',
            text: 'Look at this https://example.com/article?id=42',
          ),
        ],
      );

      final preview = sharePreviewPresentationFor(payload);

      expect(preview.title, 'Shared link');
      expect(preview.subtitle, 'example.com');
    });

    test('shows a readable preview for plain shared text', () {
      final payload = IncomingSharePayload(
        id: 'share-3',
        items: const [
          IncomingShareItem(type: 'text', text: 'Hello from another app'),
        ],
      );

      final preview = sharePreviewPresentationFor(payload);

      expect(preview.title, 'Shared text');
      expect(preview.subtitle, 'Hello from another app');
    });

    test('shows attachment names instead of a chat message preview', () {
      final payload = IncomingSharePayload(
        id: 'share-4',
        items: const [
          IncomingShareItem(
            type: 'file',
            path: '/tmp/photo.png',
            name: 'photo.png',
            mimeType: 'image/png',
          ),
        ],
      );

      final preview = sharePreviewPresentationFor(payload);

      expect(preview.title, 'Photo');
      expect(preview.subtitle, 'photo.png');
      expect(preview.filePath, '/tmp/photo.png');
    });
  });
}
