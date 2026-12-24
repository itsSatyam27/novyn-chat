import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/user_avatar.dart';
import 'package:novyn/services/backend_contacts.dart';
import 'package:novyn/utils/presence_utils.dart';
import 'package:novyn/utils/presence_state.dart';
import 'package:novyn/models/user_model.dart';

void main() {
  testWidgets('avatar initials use distinct stable pastel colours',
      (tester) async {
    final initials = ['Sara', 'Pikachu', 'Abhiyansi', 'Miyouna'];
    final colors = <Color>[];

    for (final name in initials) {
      await tester.pumpWidget(MaterialApp(
        home: Center(child: UserAvatar(name: name, photoUrl: '', radius: 24)),
      ));
      final initialText = find.text(name[0].toUpperCase());
      final avatar = tester.widget<Container>(
        find.ancestor(of: initialText, matching: find.byType(Container)).first,
      );
      colors.add((avatar.decoration as BoxDecoration).color!);
    }

    expect(colors.toSet().length, initials.length);
  });

  testWidgets('avatar dot follows each status and disconnection',
      (tester) async {
    for (final entry in {
      'online': const Color(0xFF10B981),
      'away': const Color(0xFFF59E0B),
      'busy': const Color(0xFFEC4899),
      'invisible': const Color(0xFF64748B),
      'offline': const Color(0xFF64748B),
    }.entries) {
      await tester.pumpWidget(MaterialApp(
          home: Center(
              child: UserAvatar(
        name: 'Harsh',
        photoUrl: '',
        showOnlineIndicator: true,
        isOnline: entry.key != 'offline',
        presence: entry.key,
      ))));
      final dot = tester
          .widget<Container>(find.byKey(const ValueKey('avatar-presence')));
      expect((dot.decoration as BoxDecoration).color, entry.value);
    }
  });

  test('live presence events preserve full status in the contacts cache', () {
    final contacts = BackendContacts();
    contacts.applyEvent('friend_list_updated', {
      'friends': [
        {'username': 'harsh', 'online': true, 'presence': 'online'},
      ]
    });
    contacts.applyEvent('user_status',
        {'username': 'harsh', 'online': true, 'presence': 'busy'});
    expect(contacts.friends.single.status, 'busy');
    // The older boolean callback must not discard the richer status event.
    contacts.updateStatus('harsh', true);
    expect(contacts.friends.single.status, 'busy');
    contacts.applyEvent('user_status',
        {'username': 'harsh', 'online': false, 'presence': 'offline'});
    expect(contacts.friends.single.isOnline, false);
    expect(contacts.friends.single.status, 'offline');
    contacts.dispose();
  });

  group('chat presence event matching', () {
    test('matches previews whose legacy peer ID differs from username', () {
      expect(
        isPresenceEventForChatPeer(
          eventUsername: 'sushama',
          peerUid: 'firebase-user-123',
          peerUsername: 'sushama',
        ),
        true,
      );
    });

    test('still matches previews keyed by username and rejects other peers', () {
      expect(
        isPresenceEventForChatPeer(
          eventUsername: 'sushama',
          peerUid: 'sushama',
          peerUsername: 'sushama',
        ),
        true,
      );
      expect(
        isPresenceEventForChatPeer(
          eventUsername: 'sushama',
          peerUid: 'another-id',
          peerUsername: 'someone-else',
        ),
        false,
      );
    });
  });

  test('offline presence overrides stale online flags and clears hidden avatars', () {
    final contacts = BackendContacts();
    contacts.applyEvent('friend_list_updated', {
      'friends': [
        {
          'username': 'harsh',
          'online': true,
          'presence': 'online',
          'avatarId': '/uploads/avatar.png',
        },
      ],
    });
    expect(contacts.friends.single.isOnline, true);
    expect(contacts.friends.single.photoUrl, '/uploads/avatar.png');

    // A stale/contradictory online boolean must not override the explicit
    // offline status, and the server's empty privacy-filtered avatar must
    // clear the previous cached photo immediately.
    contacts.applyEvent('user_status', {
      'username': 'harsh',
      'online': true,
      'presence': 'offline',
      'avatarId': '',
    });
    expect(contacts.friends.single.isOnline, false);
    expect(contacts.friends.single.status, 'offline');
    expect(contacts.friends.single.photoUrl, '');

    expect(isPresenceOnline(true, 'invisible'), false);
    expect(isPresenceOnline(true, 'offline'), false);
    expect(isPresenceOnline(true, 'busy'), true);
    contacts.dispose();
  });

  test('Home cached peer uses current server Offline state', () {
    final cachedPeer = UserModel(
      uid: 'sushma',
      name: 'Sushma',
      username: 'sushma',
      email: '',
      bio: '',
      createdAt: DateTime.utc(2026, 1, 1),
      isOnline: true,
      status: 'online',
      photoUrl: '/uploads/old-avatar.png',
    );

    final merged = mergeServerPresenceIntoCachedUser(cachedPeer, {
      'username': 'sushma',
      'online': false,
      'presence': 'offline',
      'lastSeenAt': '2026-12-21T04:00:00.000Z',
      'avatarId': '',
    });

    expect(merged.isOnline, isFalse);
    expect(merged.status, 'offline');
    expect(merged.lastSeen, DateTime.parse('2026-12-21T04:00:00.000Z'));
    expect(merged.photoUrl, '');
  });

  test('cached-only Home row cannot remain Online without server presence', () {
    final cachedPeer = UserModel(
      uid: 'sushma',
      name: 'Sushma',
      username: 'sushma',
      email: '',
      bio: '',
      createdAt: DateTime.utc(2026, 1, 1),
      isOnline: true,
      status: 'online',
      photoUrl: '/uploads/old-avatar.png',
    );

    final merged = mergeServerPresenceIntoCachedUser(cachedPeer, null);

    expect(merged.isOnline, isFalse);
    expect(merged.status, 'offline');
    expect(merged.photoUrl, '');
  });

  group('presenceStatusColor', () {
    test('returns emerald for online', () {
      expect(presenceStatusColor('online'), const Color(0xFF10B981));
    });
    test('returns amber for away', () {
      expect(presenceStatusColor('away'), const Color(0xFFF59E0B));
    });
    test('returns rose for busy', () {
      expect(presenceStatusColor('busy'), const Color(0xFFEC4899));
    });
    test('returns violet for invisible', () {
      expect(presenceStatusColor('invisible'), const Color(0xFF8B5CF6));
    });
    test('returns slate for offline', () {
      expect(presenceStatusColor('offline'), const Color(0xFF94A3B8));
    });
    test('returns slate when isOnline is false regardless of status', () {
      expect(presenceStatusColor('online', isOnline: false),
          const Color(0xFF94A3B8));
    });
    test('defaults to online color for null status', () {
      expect(presenceStatusColor(null), const Color(0xFF10B981));
    });
  });

  testWidgets('PresenceIndicatorBar renders correctly for each status',
      (tester) async {
    for (final status in ['online', 'away', 'busy', 'invisible', 'offline']) {
      final isOnline = status != 'offline';
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: PresenceIndicatorBar(isOnline: isOnline, status: status),
        ),
      ));
      final bar = tester.widget<Container>(
          find.byKey(const ValueKey('presence-indicator-bar')));
      final decoration = bar.decoration as BoxDecoration;
      final expectedColor = presenceStatusColor(status, isOnline: isOnline);
      if (!isOnline || status == 'offline') {
        // Offline bars are faded
        expect(decoration.color, expectedColor.withValues(alpha: 0.38));
        expect(decoration.boxShadow, isNull);
      } else {
        expect(decoration.color, expectedColor);
        expect(decoration.boxShadow, isNotNull);
      }
    }
  });
}
