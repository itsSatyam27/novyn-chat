import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/widgets/novyn_morph_header.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('renders Chats filters and forwards selection to the screen',
      (tester) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NovynMorphHeader(
            page: NovynMorphPage.chats,
            topInset: 24,
            onFilterChanged: (value) => selected = value,
          ),
        ),
      ),
    );

    expect(find.text('NOVYN'), findsAtLeastNWidgets(1));
    expect(
      tester.getSize(find.byType(NovynMorphHeader)).height,
      closeTo(336, .1),
    );
    expect(find.byTooltip('Search'), findsOneWidget);
    expect(find.byTooltip('More options'), findsOneWidget);
    final searchButton = tester.getRect(find.byTooltip('Search'));
    final moreButton = tester.getRect(find.byTooltip('More options'));
    expect(searchButton.center.dx, lessThan(moreButton.center.dx));
    expect(searchButton.width, closeTo(44, .1));
    expect(searchButton.height, closeTo(64, .1));
    expect(moreButton.width, closeTo(44, .1));
    expect(moreButton.height, closeTo(64, .1));
    final wordmark = tester.getRect(find.text('NOVYN').first);
    expect(wordmark.center.dx, closeTo(tester.view.physicalSize.width / tester.view.devicePixelRatio / 2, 1));
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Unread'), findsOneWidget);
    expect(find.text('Groups'), findsOneWidget);

    await tester.tap(find.text('Unread'));
    expect(selected, 'unread');
  });

  testWidgets('morphs through Games, Calls, Profile and Settings',
      (tester) async {
    final searchController = TextEditingController();
    var quickCallTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NovynMorphHeader(
            page: NovynMorphPage.games,
            topInset: 24,
            wins: '5',
            winRate: '28%',
            bestStreak: '4',
          ),
        ),
      ),
    );
    expect(find.text('GAMES'), findsOneWidget);
    expect(
      tester.getSize(find.byType(NovynMorphHeader)).height,
      closeTo(256, .1),
    );
    expect(find.text('Wins'), findsOneWidget);
    expect(find.byTooltip('Search'), findsOneWidget);
    expect(find.byTooltip('More options'), findsOneWidget);
    final gamesSearch = tester.getRect(find.byTooltip('Search'));
    final gamesMore = tester.getRect(find.byTooltip('More options'));
    expect(gamesSearch.center.dx, lessThan(gamesMore.center.dx));
    expect(gamesSearch.width, closeTo(44, .1));
    expect(gamesSearch.height, closeTo(64, .1));
    final gamesTitle = tester.getRect(find.text('GAMES'));
    expect(
      gamesTitle.center.dx,
      closeTo(
        tester.view.physicalSize.width / tester.view.devicePixelRatio / 2,
        1,
      ),
    );
    expect(gamesTitle.center.dy, closeTo(gamesSearch.center.dy, 1));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NovynMorphHeader(
            page: NovynMorphPage.calls,
            topInset: 24,
            quickCallCount: 2,
            onQuickCall: () => quickCallTapped = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('CALLS'), findsOneWidget);
    expect(
      tester.getSize(find.byType(NovynMorphHeader)).height,
      closeTo(256, .1),
    );
    expect(find.textContaining('Quick call'), findsOneWidget);
    expect(find.byTooltip('Search'), findsOneWidget);
    expect(find.byTooltip('More options'), findsOneWidget);
    expect(find.byTooltip('Add quick call contact'), findsOneWidget);
    final callsSearch = tester.getRect(find.byTooltip('Search'));
    final callsMore = tester.getRect(find.byTooltip('More options'));
    expect(callsSearch.center.dx, lessThan(callsMore.center.dx));
    final callsTitle = tester.getRect(find.text('CALLS'));
    expect(
      callsTitle.center.dx,
      closeTo(
        tester.view.physicalSize.width / tester.view.devicePixelRatio / 2,
        1,
      ),
    );
    expect(callsTitle.center.dy, closeTo(callsSearch.center.dy, 1));
    await tester.tap(find.byTooltip('Add quick call contact'));
    expect(quickCallTapped, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NovynMorphHeader(
            page: NovynMorphPage.profile,
            topInset: 24,
            profileName: 'Harsh',
            profileUsername: 'harsh',
            profileAvatar: const ColoredBox(color: Colors.deepPurple),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PROFILE'), findsOneWidget);
    expect(
      tester.getSize(find.byType(NovynMorphHeader)).height,
      closeTo(256, .1),
    );
    expect(find.byTooltip('Edit profile'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsOneWidget);
    final profileEdit = tester.getRect(find.byTooltip('Edit profile'));
    final profileSettings = tester.getRect(find.byTooltip('Settings'));
    expect(profileEdit.center.dx, lessThan(profileSettings.center.dx));
    expect(profileEdit.width, closeTo(44, .1));
    expect(profileEdit.height, closeTo(64, .1));
    expect(profileEdit.center.dy, closeTo(profileSettings.center.dy, 1));
    final profileTitle = tester.getRect(find.text('PROFILE'));
    expect(profileTitle.center.dy, closeTo(profileEdit.center.dy, 1));
    expect(
      profileTitle.center.dx,
      closeTo(
        tester.view.physicalSize.width / tester.view.devicePixelRatio / 2,
        1,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NovynMorphHeader(
            page: NovynMorphPage.settings,
            topInset: 24,
            settingsSearchController: searchController,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('SETTINGS'), findsOneWidget);
    expect(
      tester.getSize(find.byType(NovynMorphHeader)).height,
      closeTo(256, .1),
    );
    expect(find.byType(TextField), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    searchController.dispose();
  });

  testWidgets('collapsed Profile keeps a tap target for its avatar',
      (tester) async {
    var tapped = false;
    var qrTapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NovynMorphHeader(
            page: NovynMorphPage.profile,
            topInset: 24,
            collapseProgress: 1,
            profileName: 'Harsh',
            profileUsername: 'harsh',
            profileAvatar: const ColoredBox(color: Colors.deepPurple),
            onProfileAvatarTap: () => tapped = true,
            onProfileQr: () => qrTapped = true,
          ),
        ),
      ),
    );

    await tester.tapAt(const Offset(42, 70));
    expect(tapped, isTrue);
    await tester.tap(find.byTooltip('My QR code'));
    expect(qrTapped, isTrue);
  });

  testWidgets('compact devices scale the shared header without clipping',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 600),
            padding: EdgeInsets.only(top: 24),
            disableAnimations: true,
          ),
          child: const Scaffold(
            body: NovynMorphHeader(
              key: ValueKey('compact-morph-header'),
              page: NovynMorphPage.chats,
              topInset: 24,
              verticalScale: .78,
            ),
          ),
        ),
      ),
    );

    expect(find.text('All'), findsOneWidget);
    expect(find.text('Unread'), findsOneWidget);
    expect(find.text('Groups'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced-motion mode renders without animation work',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            disableAnimations: true,
          ),
          child: const Scaffold(
            body: NovynMorphHeader(
              page: NovynMorphPage.settings,
              topInset: 24,
            ),
          ),
        ),
      ),
    );

    expect(find.text('SETTINGS'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
