import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../services/auth_service.dart';
import '../../services/discover_service.dart';
import '../../services/discover_feed_preferences.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/novyn_header_actions.dart';
import '../../widgets/novyn_main_tab_header.dart';
import 'discover_screen.dart' as people;
import 'discover_room_screen.dart';
import 'manage_feeds_screen.dart';
import 'package:novyn/widgets/novyn_icon.dart';

IconData _communityIconForCategory(String category) {
  switch (category.toLowerCase()) {
    case 'gaming':
      return Icons.sports_esports_outlined;
    case 'technology':
      return Icons.code_rounded;
    case 'anime':
      return Icons.movie_outlined;
    case 'music':
      return Icons.headphones_rounded;
    case 'students':
      return Icons.school_outlined;
    case 'photography':
      return Icons.photo_camera_outlined;
    default:
      return Icons.groups_outlined;
  }
}

class SocialDiscoverScreen extends StatefulWidget {
  const SocialDiscoverScreen({
    super.key,
    this.service,
    this.navigatorKey,
    this.onOpenSettings,
    this.onDiscoverSubpageChanged,
  });

  final DiscoverService? service;
  final GlobalKey<NavigatorState>? navigatorKey;
  final VoidCallback? onOpenSettings;
  final ValueChanged<bool>? onDiscoverSubpageChanged;

  @override
  State<SocialDiscoverScreen> createState() => _SocialDiscoverScreenState();
}

class _SocialDiscoverScreenState extends State<SocialDiscoverScreen> {
  static const _rooms = <_DiscoverRoomInfo>[
    _DiscoverRoomInfo(
      id: 'global',
      title: 'Global Lounge',
      subtitle: 'One room for the whole Novyn community.',
      icon: Icons.public_rounded,
      tag: 'WORLDWIDE',
    ),
    _DiscoverRoomInfo(
      id: 'gaming',
      title: 'Gaming Live',
      subtitle: 'Games, squads, wins and recommendations.',
      icon: Icons.sports_esports_rounded,
      tag: 'GAMING',
    ),
    _DiscoverRoomInfo(
      id: 'tech',
      title: 'Tech Talk',
      subtitle: 'Technology, programming and building things.',
      icon: Icons.code_rounded,
      tag: 'TECH',
    ),
    _DiscoverRoomInfo(
      id: 'casual',
      title: 'Casual Talks',
      subtitle: 'Meet people and talk about anything.',
      icon: Icons.forum_outlined,
      tag: 'ANYTHING',
    ),
  ];

  late final DiscoverService _service = widget.service ?? DiscoverService();
  late final GlobalKey<NavigatorState> _discoverNavigatorKey =
      widget.navigatorKey ?? GlobalKey<NavigatorState>();
  final TextEditingController _searchController = TextEditingController();

  List<Map<String, dynamic>> _posts = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _communities = <Map<String, dynamic>>[];
  bool _postsLoading = true;
  bool _communitiesLoading = true;
  Map<String, bool> _feedVisibility = {
    ...DiscoverFeedPreferences.defaults,
  };
  bool _creatingPost = false;
  bool _creatingCommunity = false;
  bool _searchExpanded = false;
  int _discoverSubpageDepth = 0;
  String? _postsError;
  String? _communitiesError;
  String _query = '';

  @override
  void initState() {
    super.initState();
    unawaited(_loadPosts());
    unawaited(_loadCommunities());
    unawaited(_loadFeedVisibility());
    DiscoverFeedPreferences.revision.addListener(_onFeedPreferencesChanged);
  }

  void _onFeedPreferencesChanged() {
    unawaited(_loadFeedVisibility());
  }

  Future<void> _loadFeedVisibility() async {
    try {
      final accountKey =
          context.read<AuthService?>()?.user?.username ?? 'guest';
      final values = await DiscoverFeedPreferences.loadForAccount(accountKey);
      if (mounted) setState(() => _feedVisibility = values);
    } catch (error) {
      debugPrint('[DiscoverFeeds] Could not load visibility settings: $error');
    }
  }

  bool _feedVisible(String id) => _feedVisibility[id] ?? true;

  bool get _hasVisibleGlobalRooms =>
      _feedVisible('global') ||
      _feedVisible('gaming') ||
      _feedVisible('tech') ||
      _feedVisible('casual');

  Future<void> _openManageFeeds() async {
    final accountKey =
        context.read<AuthService?>()?.user?.username ?? 'guest';
    await _pushDiscoverSubpage<void>(
      MaterialPageRoute<void>(
        builder: (_) => ManageFeedsScreen(accountKey: accountKey),
      ),
    );
    await _loadFeedVisibility();
  }

  @override
  void dispose() {
    DiscoverFeedPreferences.revision.removeListener(_onFeedPreferencesChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPosts() async {
    if (mounted) setState(() {
      _postsLoading = true;
      _postsError = null;
    });
    try {
      final posts = await _service.loadPosts();
      if (!mounted) return;
      setState(() {
        _posts = posts;
        _postsLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _postsLoading = false;
        _postsError = error.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _loadCommunities() async {
    if (mounted) setState(() {
      _communitiesLoading = true;
      _communitiesError = null;
    });
    try {
      final communities = await _service.loadCommunities(query: _query);
      if (!mounted) return;
      setState(() {
        _communities = communities;
        _communitiesLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _communitiesLoading = false;
        _communitiesError = error.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  void _onSearchChanged(String value) {
    setState(() => _query = value.trim());
    unawaited(_loadCommunities());
  }

  bool _matchesPost(Map<String, dynamic> post) {
    if (_query.isEmpty) return true;
    final author = post['author'] is Map ? Map<String, dynamic>.from(post['author']) : <String, dynamic>{};
    final searchable = [
      post['text']?.toString() ?? '',
      author['displayName']?.toString() ?? '',
      author['username']?.toString() ?? '',
    ].join(' ').toLowerCase();
    return searchable.contains(_query.toLowerCase());
  }

  Future<void> _showCreatePost() async {
    final draft = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CreatePostSheet(),
    );
    if (draft == null || !mounted) return;
    setState(() => _creatingPost = true);
    try {
      final post = await _service.createPost(
        type: draft['type']?.toString() ?? 'text',
        text: draft['text']?.toString() ?? '',
        options: (draft['options'] as List? ?? const <String>[])
            .map((item) => item.toString())
            .toList(),
      );
      if (!mounted) return;
      setState(() => _posts = [post, ..._posts]);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your post is live.')),
      );
      if (_discoverNavigatorKey.currentState?.canPop() != true) {
        _openFeedSection();
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _creatingPost = false);
    }
  }

  Future<void> _toggleLike(Map<String, dynamic> post) async {
    final id = post['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final index = _posts.indexWhere((item) => item['id'] == id);
    if (index < 0) return;
    final likedBefore = post['likedByMe'] == true;
    setState(() {
      _posts[index] = {
        ..._posts[index],
        'likedByMe': !likedBefore,
        'likeCount': ((post['likeCount'] as num?)?.toInt() ?? 0) + (likedBefore ? -1 : 1),
      };
    });
    try {
      final result = await _service.toggleLike(id);
      if (!mounted) return;
      setState(() {
        final current = _posts.indexWhere((item) => item['id'] == id);
        if (current >= 0) {
          _posts[current] = {
            ..._posts[current],
            'likedByMe': result['liked'] == true,
            'likeCount': result['likeCount'] ?? _posts[current]['likeCount'],
          };
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        final current = _posts.indexWhere((item) => item['id'] == id);
        if (current >= 0) _posts[current] = post;
      });
      _showError(error);
    }
  }

  Future<void> _vote(Map<String, dynamic> post, int optionIndex) async {
    final id = post['id']?.toString() ?? '';
    if (id.isEmpty) return;
    try {
      final updated = await _service.votePoll(id, optionIndex);
      if (!mounted) return;
      setState(() {
        final index = _posts.indexWhere((item) => item['id'] == id);
        if (index >= 0) _posts[index] = updated;
      });
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _openComments(Map<String, dynamic> post) async {
    final id = post['id']?.toString() ?? '';
    if (id.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CommentsSheet(service: _service, postId: id),
    );
    unawaited(_loadPosts());
  }

  Future<void> _reportPost(Map<String, dynamic> post) async {
    final reason = await _chooseReportReason();
    if (reason == null || !mounted) return;
    try {
      await _service.report(
        targetType: 'post',
        targetId: post['id']?.toString() ?? '',
        reason: reason,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Thanks. The post has been reported for review.')),
      );
    } catch (error) {
      _showError(error);
    }
  }

  Future<String?> _chooseReportReason() async {
    return showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _ReportReasonSheet(
        onSelect: (reason) => Navigator.of(sheetContext).pop(reason),
      ),
    );
  }

  Future<void> _createCommunity() async {
    final draft = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CreateCommunitySheet(),
    );
    if (draft == null || !mounted) return;
    setState(() => _creatingCommunity = true);
    try {
      final community = await _service.createCommunity(
        name: draft['name'].toString(),
        description: draft['description'].toString(),
        category: draft['category'].toString(),
        isPrivate: draft['isPrivate'] == true,
      );
      if (!mounted) return;
      await _loadCommunities();
      final inviteCode = community['inviteCode']?.toString();
      if (inviteCode != null && inviteCode.isNotEmpty) {
        await _showInviteCode(inviteCode);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Your community has been created.')),
        );
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _creatingCommunity = false);
    }
  }

  Future<void> _showInviteCode(String code) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Private community created'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Share this invite code with the people you want to let in.'),
            const SizedBox(height: 14),
            SelectableText(
              code,
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w900,
                letterSpacing: 2,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Done'),
          ),
          FilledButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              Navigator.pop(dialogContext);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Invite code copied.')),
              );
            },
            icon: const NovynIcon(Icons.copy_rounded, size: 17),
            label: const Text('Copy code'),
          ),
        ],
      ),
    );
  }

  Future<void> _joinPrivateCommunity() async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Join with invite code'),
        content: TextField(
          controller: controller,
          textCapitalization: TextCapitalization.characters,
          maxLength: 20,
          decoration: const InputDecoration(hintText: 'Enter invite code'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Join'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (code == null || code.trim().isEmpty || !mounted) return;
    try {
      await _service.joinPrivateCommunity(code);
      await _loadCommunities();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You joined the private community.')),
      );
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _joinCommunity(Map<String, dynamic> community) async {
    final id = community['id']?.toString() ?? '';
    if (id.isEmpty) return;
    try {
      await _service.joinCommunity(id);
      await _loadCommunities();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Joined ' + (community['name']?.toString() ?? 'community') + '.')),
      );
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _leaveCommunity(Map<String, dynamic> community) async {
    final id = community['id']?.toString() ?? '';
    if (id.isEmpty) return;
    try {
      await _service.leaveCommunity(id);
      await _loadCommunities();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _editCommunitySettings(Map<String, dynamic> community) async {
    final draft = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditCommunitySheet(community: community),
    );
    if (draft == null || !mounted) return;
    try {
      final updated = await _service.updateCommunity(
        communityId: community['id']?.toString() ?? '',
        name: draft['name'].toString(),
        description: draft['description'].toString(),
        category: draft['category'].toString(),
        isPrivate: draft['isPrivate'] == true,
      );
      await _loadCommunities();
      if (!mounted) return;
      final inviteCode = updated['inviteCode']?.toString();
      if (inviteCode != null && inviteCode.isNotEmpty) {
        await _showInviteCode(inviteCode);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Community settings saved.')),
        );
      }
    } catch (error) {
      _showError(error);
    }
  }

  Future<T?> _pushDiscoverSubpage<T>(Route<T> route) async {
    final navigator = _discoverNavigatorKey.currentState;
    if (navigator == null) return null;
    final wasOnLanding = _discoverSubpageDepth == 0;
    _discoverSubpageDepth++;
    if (wasOnLanding) widget.onDiscoverSubpageChanged?.call(true);
    try {
      return await navigator.push<T>(route);
    } finally {
      if (mounted) {
        _discoverSubpageDepth--;
        if (_discoverSubpageDepth <= 0) {
          _discoverSubpageDepth = 0;
          widget.onDiscoverSubpageChanged?.call(false);
        }
      }
    }
  }

  void _openCommunityChat(Map<String, dynamic> community) {
    final id = community['id']?.toString() ?? '';
    if (id.isEmpty) return;
    unawaited(_pushDiscoverSubpage<void>(
      MaterialPageRoute<void>(
        builder: (_) => DiscoverRoomScreen(
          roomId: 'community:' + id,
          title: community['name']?.toString() ?? 'Community',
          subtitle: 'Community chat',
          icon: _communityIconForCategory(community['category']?.toString() ?? ''),
        ),
      ),
    ));
  }

  void _openRoom(_DiscoverRoomInfo room) {
    unawaited(_pushDiscoverSubpage<void>(
      MaterialPageRoute<void>(
        builder: (_) => DiscoverRoomScreen(
          roomId: room.id,
          title: room.title,
          subtitle: room.subtitle,
          icon: room.icon,
        ),
      ),
    ));
  }

  void _openPeopleFinder() {
    unawaited(_pushDiscoverSubpage<void>(
      MaterialPageRoute<void>(
        builder: (_) => const people.DiscoverScreen(),
      ),
    ));
  }

  void _showError(Object error) {
    if (!mounted) return;
    final message = error.toString().replaceFirst('Bad state: ', '');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        textTheme: GoogleFonts.plusJakartaSansTextTheme(theme.textTheme),
      ),
      // The main tab host keeps inactive tabs mounted but disables their
      // tickers. Discover owns a nested Navigator, whose initial route must
      // finish its route animation even before Discover becomes the selected
      // tab; otherwise the opaque route can remain on its grey transition
      // backdrop when the user first opens Discover.
      child: TickerMode(
        enabled: true,
        child: Navigator(
          key: _discoverNavigatorKey,
        onGenerateRoute: (_) => PageRouteBuilder<void>(
          settings: const RouteSettings(name: 'discover-home'),
          // This is the nested Navigator's root tab, not a pushed subpage.
          // Avoid a second route animation underneath MainScreen's tab
          // transition, which can expose the default grey route backdrop.
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (routeContext, animation, secondaryAnimation) =>
              _buildDiscoverHome(routeContext),
        ),
        ),
      ),
    );
  }


  Color _accentShade(Color color, double lightnessOffset) {
    final hsl = HSLColor.fromColor(color);
    return hsl
        .withSaturation((hsl.saturation * 1.04).clamp(.25, 1.0).toDouble())
        .withLightness((hsl.lightness + lightnessOffset).clamp(.08, .94).toDouble())
        .toColor();
  }

  Color _accentSurface(Color surface, Color accent, double strength) =>
      Color.alphaBlend(accent.withValues(alpha: strength), surface);

  void _openDiscoverSection(String title, Widget child) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isGlobal = title == 'Global';
    final background = _accentSurface(
      scheme.surface,
      scheme.primary,
      theme.brightness == Brightness.dark ? .045 : .065,
    );
    unawaited(_pushDiscoverSubpage<void>(
      MaterialPageRoute<void>(
        builder: (pageContext) => Scaffold(
          backgroundColor: background,
          body: SafeArea(
            child: Column(
              children: [
                if (isGlobal)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(17, 12, 18, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              tooltip: 'Back to Discover',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 40,
                                minHeight: 42,
                              ),
                              onPressed: () =>
                                  Navigator.of(pageContext).maybePop(),
                              icon: const NovynIcon(Icons.arrow_back_rounded, size: 27),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                title,
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  fontSize: 31,
                                  height: 1.05,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -1.1,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        Text(
                          'Public rooms, open to everyone. Messages stay visible during your online session.',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontSize: 16,
                            height: 1.32,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 7, 18, 8),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Back to Discover',
                          onPressed: () => Navigator.of(pageContext).maybePop(),
                          icon: const NovynIcon(Icons.arrow_back_rounded),
                        ),
                        Expanded(
                          child: Text(
                            title,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  void _openFeedSection() {
    final user = context.read<AuthService?>()?.user;
    final displayName = user?.displayName.trim().isNotEmpty == true
        ? user!.displayName.trim()
        : (user?.username ?? 'there');
    _openDiscoverSection('For You', _buildFeedTab(displayName, user));
  }

  void _openCommunitiesSection() =>
      _openDiscoverSection('Communities', _buildCommunitiesTab());

  void _openGlobalSection() =>
      _openDiscoverSection('Global', _buildGlobalTab());

  Widget _landingIcon(IconData icon, Color background, Color foreground) {
    return Container(
      width: 50,
      height: 50,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: foreground.withValues(alpha: .12),
            blurRadius: 15,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: NovynIcon(icon, color: foreground, size: 25),
    );
  }

  Widget _heroAction(IconData icon, String label, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.onPrimary.withValues(alpha: .16),
      shape: StadiumBorder(
        side: BorderSide(color: scheme.onPrimary.withValues(alpha: .34)),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: SizedBox(
            height: 42,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                NovynIcon(icon, color: scheme.onPrimary, size: 21),
                const SizedBox(width: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildForYouLandingCard() {
    final scheme = Theme.of(context).colorScheme;
    final deepAccent = _accentShade(scheme.primary, -.19);
    return InkWell(
      onTap: _openFeedSection,
      borderRadius: BorderRadius.circular(30),
      child: Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primary, deepAccent],
        ),
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: deepAccent.withValues(alpha: .24),
            blurRadius: 22,
            offset: const Offset(0, 13),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(30),
        child: Stack(
          children: [
            Positioned(
              right: -38,
              top: -82,
              child: IgnorePointer(
                child: Container(
                  width: 300,
                  height: 300,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: scheme.onPrimary.withValues(alpha: .13), width: 2,
                    ),
                  ),
                  child: Center(
                    child: Container(
                      width: 220,
                      height: 220,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: scheme.onPrimary.withValues(alpha: .13), width: 2,
                        ),
                      ),
                      child: Center(
                        child: Container(
                          width: 130,
                          height: 130,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: scheme.onPrimary.withValues(alpha: .13), width: 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _landingIcon(
                        Icons.article_rounded,
                        scheme.onPrimary.withValues(alpha: .19),
                        scheme.onPrimary,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'FEED',
                              style: TextStyle(
                                color: scheme.onPrimary.withValues(alpha: .88),
                                fontSize: 13, fontWeight: FontWeight.w900,
                                letterSpacing: 2.1,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'For You',
                              style: TextStyle(
                                color: scheme.onPrimary, fontSize: 23,
                                height: 1.08, fontWeight: FontWeight.w900,
                                letterSpacing: -.9,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Latest updates and people from the community.',
                    style: TextStyle(
                      color: scheme.onPrimary.withValues(alpha: .96),
                      fontSize: 15, height: 1.35, fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _heroAction(Icons.edit_rounded, 'Share update', _showCreatePost),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _communityAction(IconData icon, String label, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      shape: StadiumBorder(
        side: BorderSide(color: scheme.primary.withValues(alpha: .42), width: 1.4),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              NovynIcon(icon, color: scheme.primary, size: 20),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: scheme.onSurface, fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCommunitiesLandingCard() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final joinedCount = _communities
        .where((item) => item['isMember'] == true).length;
    return InkWell(
      onTap: _openCommunitiesSection,
      borderRadius: BorderRadius.circular(30),
      child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: scheme.primary.withValues(alpha: .13)),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: .07),
            blurRadius: 20, offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -6,
            top: -4,
            child: IgnorePointer(
              child: Opacity(
                opacity: theme.brightness == Brightness.dark ? .11 : .09,
                child: NovynIcon(Icons.apps_rounded, size: 88, color: scheme.primary),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _landingIcon(Icons.groups_rounded, scheme.primary, scheme.onPrimary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GROUPS · ' + joinedCount.toString() + ' JOINED',
                          style: TextStyle(
                            color: scheme.primary, fontSize: 12.5,
                            fontWeight: FontWeight.w900, letterSpacing: 1.6,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Communities',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontSize: 22, height: 1.08,
                            fontWeight: FontWeight.w900, letterSpacing: -.9,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'Join public spaces or create a private one.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant, height: 1.35,
                  fontSize: 14.5, fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _communityAction(
                      Icons.key_rounded, 'Join code', _joinPrivateCommunity,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _communityAction(
                      Icons.add_circle_outline_rounded, 'Create', _createCommunity,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildGlobalLandingCard() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final globalSurface = _accentSurface(
      scheme.surface, scheme.primary,
      theme.brightness == Brightness.dark ? .30 : .31,
    );
    return InkWell(
      onTap: _openGlobalSection,
      borderRadius: BorderRadius.circular(30),
      child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: globalSurface,
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: .13),
            blurRadius: 20, offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -70,
            bottom: -95,
            child: IgnorePointer(
              child: Container(
                width: 185,
                height: 185,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: .12), width: 30,
                  ),
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _landingIcon(Icons.public_rounded, scheme.surface, scheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'WORLD CHAT',
                          style: TextStyle(
                            color: scheme.onSurface.withValues(alpha: .72),
                            fontSize: 12.5, fontWeight: FontWeight.w900,
                            letterSpacing: 1.8,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Global',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontSize: 24, height: 1.08,
                            fontWeight: FontWeight.w900, letterSpacing: -.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Choose a live room and meet people across Novyn.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurface, height: 1.35,
                  fontSize: 15.5, fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: ShapeDecoration(
                      color: scheme.surface,
                      shape: const StadiumBorder(),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NovynIcon(Icons.circle, size: 9, color: scheme.primary),
                        const SizedBox(width: 8),
                        Text(
                          'LIVE',
                          style: TextStyle(
                            color: scheme.primary,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.1,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  NovynIcon(
                    Icons.public_rounded,
                    color: scheme.onSurface.withValues(alpha: .72),
                    size: 21,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'World chat',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildNoVisibleFeedsCard() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .7)),
      ),
      child: Column(
        children: [
          NovynIcon(Icons.tune_rounded, color: scheme.primary, size: 28),
          const SizedBox(height: 8),
          Text(
            'Your feeds are hidden',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            'Choose which sections you want to see on Discover.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _openManageFeeds,
            icon: const NovynIcon(Icons.tune_rounded, size: 17),
            label: const Text('Manage feeds'),
          ),
        ],
      ),
    );
  }

  Widget _buildDiscoverHome(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final user = context.watch<AuthService?>()?.user;
    final pageBackground = _accentSurface(
      scheme.surface, scheme.primary,
      theme.brightness == Brightness.dark ? .045 : .075,
    );
    final searchSurface = _accentSurface(
      scheme.surface, scheme.primary,
      theme.brightness == Brightness.dark ? .16 : .11,
    );

    return Scaffold(
      backgroundColor: pageBackground,
      body: SafeArea(
        child: Column(
          children: [
            NovynMainTabHeader(
              title: 'Discover',
              actions: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: searchSurface,
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Search Discover',
                      onPressed: () {
                        final expand = !_searchExpanded;
                        setState(() {
                          _searchExpanded = expand;
                          if (!expand) {
                            _searchController.clear();
                            _query = '';
                          }
                        });
                        if (!expand) unawaited(_loadCommunities());
                      },
                      icon: NovynIcon(Icons.search_rounded,
                          color: scheme.primary, size: 16),
                    ),
                    Container(
                      width: 1,
                      height: 25,
                      color: scheme.primary.withValues(alpha: .25),
                    ),
                    IconButton(
                      tooltip: 'Find people',
                      onPressed: _openPeopleFinder,
                      icon: NovynIcon(Icons.person_search_rounded,
                          color: scheme.primary, size: 24),
                    ),
                    Container(
                      width: 1,
                      height: 25,
                      color: scheme.primary.withValues(alpha: .25),
                    ),
                    IconButton(
                      tooltip: 'Manage feeds',
                      onPressed: _openManageFeeds,
                      icon: NovynIcon(Icons.tune_rounded,
                          color: scheme.primary, size: 23),
                    ),
                  ],
                ),
              ),
              avatarAction: widget.onOpenSettings == null
                  ? null
                  : NovynHeaderAvatarAction(
                      name: user?.displayName ?? 'Settings',
                      photoUrl: user?.photoUrl ?? '',
                      onTap: widget.onOpenSettings!,
                    ),
              padding: const EdgeInsets.fromLTRB(20, 12, 14, 8),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: _searchExpanded
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 13),
                      child: Container(
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: .24),
                          ),
                        ),
                        child: TextField(
                          controller: _searchController,
                          autofocus: true,
                          onChanged: _onSearchChanged,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: 'Search posts and communities',
                            prefixIcon: NovynIcon(Icons.search_rounded, color: scheme.primary, size: 16),
                            suffixIcon: IconButton(
                              tooltip: 'Close search',
                              onPressed: () {
                                _searchController.clear();
                                _onSearchChanged('');
                                setState(() => _searchExpanded = false);
                              },
                              icon: const NovynIcon(Icons.close_rounded),
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            Expanded(
              child: ListView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(18, 2, 18, 120),
                children: [
                  if (_feedVisible('forYou')) ...[
                    _buildForYouLandingCard(),
                    const SizedBox(height: 14),
                  ],
                  if (_feedVisible('communities')) ...[
                    _buildCommunitiesLandingCard(),
                    const SizedBox(height: 16),
                  ],
                  if (_hasVisibleGlobalRooms) _buildGlobalLandingCard(),
                  if (!_feedVisible('forYou') &&
                      !_feedVisible('communities') &&
                      !_hasVisibleGlobalRooms)
                    _buildNoVisibleFeedsCard(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFeedTab(String name, NovynUser? user) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final filtered = _posts.where(_matchesPost).toList();
    return RefreshIndicator(
      onRefresh: _loadPosts,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        children: [
          Material(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(25),
            child: InkWell(
              onTap: _creatingPost ? null : _showCreatePost,
              borderRadius: BorderRadius.circular(25),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                child: Row(
                  children: [
                    UserAvatar(
                      name: name,
                      photoUrl: user?.avatarId ?? '',
                      radius: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Share an update with the community...',
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(19),
                      ),
                      child: NovynIcon(
                        Icons.add_rounded,
                        color: scheme.primary,
                        size: 26,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              NovynIcon(Icons.auto_awesome_rounded, color: scheme.primary, size: 18),
              const SizedBox(width: 8),
              Text(
                'Latest posts',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                ),
              ),
              const Spacer(),
              if (_creatingPost)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 11),
          if (_postsLoading && _posts.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_postsError != null && _posts.isEmpty)
            _DiscoverEmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Feed could not load',
              message: _postsError!,
              actionLabel: 'Try again',
              onAction: _loadPosts,
            )
          else if (filtered.isEmpty)
            _DiscoverEmptyState(
              icon: Icons.forum_rounded,
              title: _query.isEmpty ? 'Start the conversation' : 'No matching posts',
              message: _query.isEmpty
                  ? 'Share an idea, ask a question or start a quick poll.'
                  : 'Try another search, or create a new post.',
              actionLabel: 'Create post',
              onAction: _showCreatePost,
            )
          else
            ...filtered.map(
              (post) => Padding(
                padding: const EdgeInsets.only(bottom: 11),
                child: _DiscoverPostCard(
                  post: post,
                  onLike: () => _toggleLike(post),
                  onComment: () => _openComments(post),
                  onVote: (index) => _vote(post, index),
                  onReport: () => _reportPost(post),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Material(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(28),
            child: InkWell(
              onTap: _openPeopleFinder,
              borderRadius: BorderRadius.circular(28),
              child: SizedBox(
                height: 50,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    NovynIcon(Icons.person_search_rounded, color: scheme.primary, size: 21),
                    const SizedBox(width: 10),
                    Text(
                      'Discover people on Novyn',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCommunitiesTab() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final filtered = _communities.where((community) {
      if (_query.isEmpty) return true;
      final text = [
        community['name']?.toString() ?? '',
        community['description']?.toString() ?? '',
        community['category']?.toString() ?? '',
      ].join(' ').toLowerCase();
      return text.contains(_query.toLowerCase());
    }).toList();
    final yourCommunities = filtered
        .where((community) => community['isMember'] == true)
        .toList();
    final directory = filtered
        .where((community) => community['isMember'] != true)
        .toList();
    final loading = _communitiesLoading && _communities.isEmpty;

    return RefreshIndicator(
      onRefresh: _loadCommunities,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(25),
            ),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(19),
                  ),
                  child: NovynIcon(
                    Icons.groups_2_rounded,
                    color: scheme.primary,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Find your corner of Novyn',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Join public spaces or create a private one.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontSize: 13,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _creatingCommunity ? null : _joinPrivateCommunity,
                  icon: const NovynIcon(Icons.vpn_key_rounded, size: 18),
                  label: const Text('Join with code'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: scheme.primary,
                    backgroundColor: scheme.surface,
                    side: BorderSide.none,
                    minimumSize: const Size(0, 50),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _creatingCommunity ? null : _createCommunity,
                  icon: const NovynIcon(Icons.add_rounded, size: 20),
                  label: const Text('Create group'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 50),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 21),
          Row(
            children: [
              Text(
                'Your communities',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                ),
              ),
              const Spacer(),
              Text(
                yourCommunities.length.toString(),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          if (loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 25),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_communitiesError != null && _communities.isEmpty)
            _DiscoverEmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Your communities could not load',
              message: _communitiesError!,
              actionLabel: 'Try again',
              onAction: _loadCommunities,
            )
          else if (yourCommunities.isEmpty)
            _DiscoverEmptyState(
              icon: Icons.forum_outlined,
              title: _query.isEmpty ? 'No communities joined yet' : 'No matching communities',
              message: _query.isEmpty
                  ? 'Communities you join or create will appear here. Admin and member labels make ownership clear.'
                  : 'Try another search to find one of your communities.',
              actionLabel: _query.isEmpty ? 'Create community' : null,
              onAction: _query.isEmpty ? _createCommunity : null,
            )
          else
            ...yourCommunities.map(
              (community) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _DiscoverCommunityCard(
                  community: community,
                  onJoin: () => _joinCommunity(community),
                  onLeave: () => _leaveCommunity(community),
                  onOpen: () => _openCommunityChat(community),
                  onSettings: () => _editCommunitySettings(community),
                ),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                'Community directory',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                ),
              ),
              const Spacer(),
              Text(
                directory.length.toString(),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          if (loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 25),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_communitiesError != null && _communities.isEmpty)
            const SizedBox.shrink()
          else if (directory.isEmpty)
            _DiscoverEmptyState(
              icon: Icons.travel_explore_rounded,
              title: _query.isEmpty ? 'No other communities' : 'No communities found',
              message: _query.isEmpty
                  ? 'You are already part of every community in the directory.'
                  : 'Try another search or create a community of your own.',
              actionLabel: _query.isEmpty ? 'Create community' : null,
              onAction: _query.isEmpty ? _createCommunity : null,
            )
          else
            ...directory.map(
              (community) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _DiscoverCommunityCard(
                  community: community,
                  onJoin: () => _joinCommunity(community),
                  onLeave: () => _leaveCommunity(community),
                  onOpen: () => _openCommunityChat(community),
                  onSettings: () => _editCommunitySettings(community),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _globalTopicCard(_DiscoverRoomInfo room) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Expanded(
      child: Material(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(25),
        child: InkWell(
          onTap: () => _openRoom(room),
          borderRadius: BorderRadius.circular(25),
          child: SizedBox(
            height: 160,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: .13),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    alignment: Alignment.center,
                    child: NovynIcon(room.icon, color: scheme.primary, size: 25),
                  ),
                  const Spacer(),
                  Text(
                    room.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w900,
                      fontSize: 17,
                      letterSpacing: -.4,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    room.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontSize: 13.5,
                      height: 1.28,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGlobalTab() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final strongAccent = _accentShade(scheme.primary, -.12);
    final deepAccent = _accentShade(scheme.primary, -.27);
    final topicRooms = <_DiscoverRoomInfo>[
      if (_feedVisible('gaming')) _rooms[1],
      if (_feedVisible('tech')) _rooms[2],
      if (_feedVisible('casual')) _rooms[3],
    ];
    final topicRows = <Widget>[];
    for (var index = 0; index < topicRooms.length; index += 2) {
      topicRows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _globalTopicCard(topicRooms[index]),
            if (index + 1 < topicRooms.length) ...[
              const SizedBox(width: 12),
              _globalTopicCard(topicRooms[index + 1]),
            ] else
              const Spacer(),
          ],
        ),
      );
      if (index + 2 < topicRooms.length) {
        topicRows.add(const SizedBox(height: 10));
      }
    }
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(17, 3, 17, 15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_feedVisible('global')) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [strongAccent, deepAccent],
                      ),
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: [
                        BoxShadow(
                          color: deepAccent.withValues(alpha: .22),
                          blurRadius: 20,
                          offset: const Offset(0, 9),
                        ),
                      ],
                    ),
                    child: Stack(
                      children: [
                        Positioned(
                          top: -82,
                          right: -63,
                          child: IgnorePointer(
                            child: Container(
                              width: 190,
                              height: 190,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: scheme.onPrimary.withValues(alpha: .13),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 18, 18, 19),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 52,
                                    height: 52,
                                    decoration: BoxDecoration(
                                      color: scheme.onPrimary.withValues(alpha: .18),
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    alignment: Alignment.center,
                                    child: NovynIcon(
                                      Icons.public_rounded,
                                      color: scheme.onPrimary,
                                      size: 24,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Global Lounge',
                                          style: theme.textTheme.headlineSmall?.copyWith(
                                            color: scheme.onPrimary,
                                            fontSize: 25,
                                            height: 1.05,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: -.9,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'Open to everyone on Novyn',
                                          style: theme.textTheme.bodyMedium?.copyWith(
                                            color: scheme.onPrimary.withValues(alpha: .96),
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Drop into the shared chat and meet people in real time.',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: scheme.onPrimary,
                                  fontSize: 15.5,
                                  height: 1.32,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 13),
                              FilledButton.icon(
                                onPressed: () => _openRoom(_rooms.first),
                                icon: const NovynIcon(Icons.arrow_forward_rounded, size: 20),
                                label: const Text('Open Global Chat'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: scheme.surface,
                                  foregroundColor: deepAccent,
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(horizontal: 23),
                                  shape: const StadiumBorder(),
                                  textStyle: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 21),
                ],
                if (topicRooms.isNotEmpty) ...[
                  Text(
                    'Topic rooms',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: scheme.onSurface,
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -.45,
                    ),
                  ),
                  const SizedBox(height: 9),
                  ...topicRows,
                  const SizedBox(height: 10),
                  CustomPaint(
                    painter: _DashedRoundedRectPainter(
                      color: scheme.primary.withValues(alpha: .55),
                    ),
                    child: SizedBox(
                      height: 51,
                      width: double.infinity,
                      child: Row(
                        children: [
                          const SizedBox(width: 20),
                          NovynIcon(Icons.auto_awesome_rounded, color: scheme.primary, size: 21),
                          const SizedBox(width: 15),
                          Expanded(
                            child: Text(
                              'More rooms are on the way',
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(19, 9, 19, 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NovynIcon(Icons.shield_outlined, color: scheme.onSurfaceVariant, size: 21),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'Keep it kind. Spam, harassment and unsafe content can be reported.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13.5,
                    height: 1.38,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

}

class _DashedRoundedRectPainter extends CustomPainter {
  const _DashedRoundedRectPainter({
    required this.color,
    this.strokeWidth = 1.5,
    this.dashLength = 7,
    this.gapLength = 5,
    this.radius = const Radius.circular(22),
  });

  final Color color;
  final double strokeWidth;
  final double dashLength;
  final double gapLength;
  final Radius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect.deflate(strokeWidth / 2), radius));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + dashLength).clamp(0.0, metric.length).toDouble();
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashLength + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRoundedRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.dashLength != dashLength ||
      oldDelegate.gapLength != gapLength ||
      oldDelegate.radius != radius;
}

class _DiscoverRoomInfo {
  const _DiscoverRoomInfo({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tag,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final String tag;
}

class _DiscoverEmptyState extends StatelessWidget {
  const _DiscoverEmptyState({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 27, 22, 24),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(27),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: .12),
              shape: BoxShape.circle,
            ),
            child: NovynIcon(icon, size: 27, color: scheme.primary),
          ),
          const SizedBox(height: 15),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              fontSize: 17,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              fontSize: 14,
              height: 1.35,
            ),
          ),
          if (onAction != null && actionLabel != null) ...[
            const SizedBox(height: 17),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                minimumSize: const Size(174, 44),
                padding: const EdgeInsets.symmetric(horizontal: 24),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class _DiscoverPostCard extends StatelessWidget {
  const _DiscoverPostCard({
    required this.post,
    required this.onLike,
    required this.onComment,
    required this.onVote,
    required this.onReport,
  });

  final Map<String, dynamic> post;
  final VoidCallback onLike;
  final VoidCallback onComment;
  final ValueChanged<int> onVote;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final author = post['author'] is Map
        ? Map<String, dynamic>.from(post['author'])
        : <String, dynamic>{};
    final name = author['displayName']?.toString().trim().isNotEmpty == true
        ? author['displayName'].toString()
        : (author['username']?.toString() ?? 'Novyn user');
    final username = author['username']?.toString() ?? '';
    final avatar = author['avatarId']?.toString() ?? '';
    final comments = post['comments'] is List ? post['comments'] as List : const [];
    final options = post['options'] is List ? post['options'] as List : const [];
    final isPoll = post['type'] == 'poll';
    final hasVoted = post['hasVoted'] == true;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 11),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .72)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              UserAvatar(name: name, photoUrl: avatar, radius: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w800)),
                    Text(
                      (username.isNotEmpty ? '@' + username + ' · ' : '') + _relativeTime(post['createdAt']),
                      style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Post options',
                onSelected: (value) {
                  if (value == 'report') onReport();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'report', child: Text('Report post')),
                ],
                icon: NovynIcon(Icons.more_horiz_rounded, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            post['text']?.toString() ?? '',
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.45, fontSize: 13),
          ),
          if (isPoll && options.isNotEmpty) ...[
            const SizedBox(height: 13),
            ...List.generate(options.length, (index) {
              final option = options[index] is Map
                  ? Map<String, dynamic>.from(options[index] as Map)
                  : <String, dynamic>{};
              final percent = ((option['percent'] as num?)?.toDouble() ?? 0).clamp(0, 100).toDouble();
              final selected = option['selected'] == true;
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: InkWell(
                  onTap: hasVoted ? null : () => onVote(index),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: .7),
                        width: selected ? 1.4 : 1,
                      ),
                    ),
                    child: Stack(
                      children: [
                        if (hasVoted)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: percent / 100,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: .11),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                        Row(
                          children: [
                            Expanded(
                              child: Text(option['text']?.toString() ?? '',
                                style: theme.textTheme.bodySmall?.copyWith(fontWeight: selected ? FontWeight.w800 : FontWeight.w600)),
                            ),
                            if (hasVoted)
                              Text(
                                percent.round().toString() + '%',
                                style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w800),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
            Text(
              (post['totalVotes']?.toString() ?? '0') + ' votes',
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          if (comments.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...comments.take(2).map((commentValue) {
              final comment = commentValue is Map
                  ? Map<String, dynamic>.from(commentValue as Map)
                  : <String, dynamic>{};
              final commentAuthor = comment['author'] is Map
                  ? Map<String, dynamic>.from(comment['author'])
                  : <String, dynamic>{};
              return Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(
                  (commentAuthor['displayName']?.toString() ?? 'Someone') + ': ' + (comment['text']?.toString() ?? ''),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, fontSize: 11.5),
                ),
              );
            }),
          ],
          const Divider(height: 18),
          Row(
            children: [
              _PostAction(
                icon: post['likedByMe'] == true ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                label: (post['likeCount']?.toString() ?? '0'),
                active: post['likedByMe'] == true,
                onTap: onLike,
              ),
              const SizedBox(width: 19),
              _PostAction(
                icon: Icons.mode_comment_outlined,
                label: (post['commentCount']?.toString() ?? '0'),
                onTap: onComment,
              ),
              const Spacer(),
              TextButton(
                onPressed: onComment,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                ),
                child: const Text('Join discussion', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _relativeTime(Object? raw) {
    final milliseconds = (raw as num?)?.toInt() ?? 0;
    if (milliseconds <= 0) return 'just now';
    final difference = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(milliseconds));
    if (difference.inMinutes < 1) return 'just now';
    if (difference.inHours < 1) return difference.inMinutes.toString() + 'm ago';
    if (difference.inDays < 1) return difference.inHours.toString() + 'h ago';
    return difference.inDays.toString() + 'd ago';
  }
}

class _PostAction extends StatelessWidget {
  const _PostAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            NovynIcon(icon, size: 17, color: active ? scheme.primary : scheme.onSurfaceVariant),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 11.5, color: active ? scheme.primary : scheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

class _DiscoverCommunityCard extends StatelessWidget {
  const _DiscoverCommunityCard({
    required this.community,
    required this.onJoin,
    required this.onLeave,
    required this.onOpen,
    required this.onSettings,
  });

  final Map<String, dynamic> community;
  final VoidCallback onJoin;
  final VoidCallback onLeave;
  final VoidCallback onOpen;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isMember = community['isMember'] == true;
    final isOwner = community['isOwner'] == true;
    final isPrivate = community['isPrivate'] == true;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .72)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(14),
            ),
            child: NovynIcon(_communityIconForCategory(community['category']?.toString() ?? ''), color: scheme.primary, size: 22),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(community['name']?.toString() ?? 'Community', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w800)),
                    ),
                    if (isPrivate) ...[
                      const SizedBox(width: 5),
                      NovynIcon(Icons.lock_rounded, size: 12, color: scheme.onSurfaceVariant),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  community['description']?.toString() ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, fontSize: 11, height: 1.3),
                ),
                const SizedBox(height: 5),
                Text(
                  (isMember ? (isOwner ? 'Admin' : 'Member') + ' · ' : '') +
                      (community['memberCount']?.toString() ?? '0') +
                      ' members · ' +
                      (community['category']?.toString() ?? 'Community'),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isOwner ? scheme.primary : scheme.onSurfaceVariant,
                    fontSize: 9.5,
                    fontWeight: isOwner ? FontWeight.w800 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isMember)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 32,
                  child: FilledButton(
                    onPressed: onOpen,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NovynIcon(Icons.chat_bubble_outline_rounded, size: 14),
                        SizedBox(width: 5),
                        Text('Chat', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: isOwner ? 'Community settings' : 'Community options',
                  onSelected: (value) {
                    if (value == 'settings' && isOwner) onSettings();
                    if (value == 'leave' && !isOwner) onLeave();
                  },
                  itemBuilder: (_) => isOwner
                      ? const [
                          PopupMenuItem(
                            value: 'settings',
                            child: Row(
                              children: [
                                NovynIcon(Icons.settings_outlined, size: 18),
                                SizedBox(width: 9),
                                Text('Community settings'),
                              ],
                            ),
                          ),
                        ]
                      : const [
                          PopupMenuItem(
                            value: 'leave',
                            child: Row(
                              children: [
                                NovynIcon(Icons.logout_rounded, size: 18),
                                SizedBox(width: 9),
                                Text('Leave community'),
                              ],
                            ),
                          ),
                        ],
                  padding: EdgeInsets.zero,
                  iconSize: 19,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                ),
              ],
            )
          else if (!isPrivate)
            SizedBox(
              height: 34,
              child: OutlinedButton(
                onPressed: onJoin,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Join', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
              ),
            )
        ],
      ),
    );
  }
}

class _CreatePostSheet extends StatefulWidget {
  const _CreatePostSheet();

  @override
  State<_CreatePostSheet> createState() => _CreatePostSheetState();
}

class _CreatePostSheetState extends State<_CreatePostSheet> {
  final _text = TextEditingController();
  final List<TextEditingController> _options = [
    TextEditingController(),
    TextEditingController(),
  ];
  bool _isPoll = false;

  @override
  void dispose() {
    _text.dispose();
    for (final option in _options) {
      option.dispose();
    }
    super.dispose();
  }

  void _addOption() {
    if (_options.length >= 4) return;
    setState(() => _options.add(TextEditingController()));
  }

  void _removeOption(int index) {
    if (_options.length <= 2) return;
    setState(() {
      _options.removeAt(index).dispose();
    });
  }

  void _submit() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final options = _options.map((controller) => controller.text.trim()).where((value) => value.isNotEmpty).toList();
    if (_isPoll && options.length < 2) return;
    Navigator.of(context).pop(<String, dynamic>{
      'type': _isPoll ? 'poll' : 'text',
      'text': text,
      'options': options,
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(width: 38, height: 4, decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(4))),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: Text('Create something', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900))),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const NovynIcon(Icons.close_rounded)),
                ],
              ),
              const SizedBox(height: 10),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Post'), icon: NovynIcon(Icons.edit_note_rounded)),
                  ButtonSegment(value: true, label: Text('Poll'), icon: NovynIcon(Icons.poll_rounded)),
                ],
                selected: <bool>{_isPoll},
                onSelectionChanged: (value) => setState(() => _isPoll = value.first),
                showSelectedIcon: false,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                autofocus: true,
                minLines: 3,
                maxLines: 5,
                maxLength: _isPoll ? 220 : 1200,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: _isPoll ? 'Ask the community a question...' : 'What would you like to share?',
                  filled: true,
                  fillColor: scheme.surfaceContainerLow,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.outlineVariant)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.outlineVariant)),
                ),
              ),
              if (_isPoll) ...[
                const SizedBox(height: 5),
                Text('Poll options', style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                ...List.generate(_options.length, (index) => Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _options[index],
                          onChanged: (_) => setState(() {}),
                          maxLength: 70,
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: 'Option ' + (index + 1).toString(),
                            isDense: true,
                            filled: true,
                            fillColor: scheme.surfaceContainerLow,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: scheme.outlineVariant)),
                          ),
                        ),
                      ),
                      if (_options.length > 2)
                        IconButton(onPressed: () => _removeOption(index), icon: const NovynIcon(Icons.remove_circle_outline_rounded)),
                    ],
                  ),
                )),
                if (_options.length < 4)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(onPressed: _addOption, icon: const NovynIcon(Icons.add_rounded, size: 17), label: const Text('Add option')),
                  ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _text.text.trim().isEmpty ? null : _submit,
                  icon: const NovynIcon(Icons.send_rounded, size: 18),
                  label: const Text('Publish'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditCommunitySheet extends StatefulWidget {
  const _EditCommunitySheet({required this.community});

  final Map<String, dynamic> community;

  @override
  State<_EditCommunitySheet> createState() => _EditCommunitySheetState();
}

class _EditCommunitySheetState extends State<_EditCommunitySheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.community['name']?.toString() ?? '',
  );
  late final TextEditingController _description = TextEditingController(
    text: widget.community['description']?.toString() ?? '',
  );
  late String _category = widget.community['category']?.toString() ?? 'Casual';
  late bool _private = widget.community['isPrivate'] == true;
  bool _saving = false;

  static const categories = ['Gaming', 'Technology', 'Anime', 'Music', 'Students', 'Photography', 'Casual'];

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    if (_name.text.trim().length < 3 || _description.text.trim().isEmpty || _saving) return;
    Navigator.of(context).pop(<String, dynamic>{
      'name': _name.text.trim(),
      'description': _description.text.trim(),
      'category': _category,
      'isPrivate': _private,
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Community settings',
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close settings',
                      onPressed: () => Navigator.pop(context),
                      icon: const NovynIcon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _name,
                  maxLength: 36,
                  decoration: const InputDecoration(labelText: 'Community name'),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _description,
                  maxLength: 180,
                  minLines: 2,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: categories
                      .map((value) => DropdownMenuItem(value: value, child: Text(value)))
                      .toList(),
                  onChanged: (value) => setState(() => _category = value ?? 'Casual'),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _private,
                  onChanged: (value) => setState(() => _private = value),
                  title: const Text('Private community'),
                  subtitle: const Text('Only people with an invite code can join.'),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _name.text.trim().length < 3 || _description.text.trim().isEmpty
                        ? null
                        : _submit,
                    icon: const NovynIcon(Icons.check_rounded),
                    label: const Text('Save changes'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CreateCommunitySheet extends StatefulWidget {
  const _CreateCommunitySheet();

  @override
  State<_CreateCommunitySheet> createState() => _CreateCommunitySheetState();
}

class _CreateCommunitySheetState extends State<_CreateCommunitySheet> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  String _category = 'Casual';
  bool _private = false;

  static const categories = ['Gaming', 'Technology', 'Anime', 'Music', 'Students', 'Photography', 'Casual'];

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    if (_name.text.trim().length < 3 || _description.text.trim().isEmpty) return;
    Navigator.of(context).pop(<String, dynamic>{
      'name': _name.text.trim(),
      'description': _description.text.trim(),
      'category': _category,
      'isPrivate': _private,
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
        decoration: BoxDecoration(color: scheme.surface, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(4)))),
              const SizedBox(height: 14),
              Text('Create a community', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              TextField(controller: _name, maxLength: 36, decoration: const InputDecoration(labelText: 'Community name', hintText: 'e.g. Indie Game Builders')),
              const SizedBox(height: 8),
              TextField(controller: _description, maxLength: 180, minLines: 2, maxLines: 3, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Description', hintText: 'What will people find here?')),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: categories.map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(),
                onChanged: (value) => setState(() => _category = value ?? 'Casual'),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _private,
                onChanged: (value) => setState(() => _private = value),
                title: const Text('Private community'),
                subtitle: const Text('Only people with an invite code can join.'),
              ),
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: FilledButton.icon(
                onPressed: _name.text.trim().length < 3 || _description.text.trim().isEmpty ? null : _submit,
                icon: const NovynIcon(Icons.add_rounded),
                label: const Text('Create community'),
              )),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentsSheet extends StatefulWidget {
  const _CommentsSheet({required this.service, required this.postId});

  final DiscoverService service;
  final String postId;

  @override
  State<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<_CommentsSheet> {
  final _controller = TextEditingController();
  List<Map<String, dynamic>> _comments = <Map<String, dynamic>>[];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final comments = await widget.service.loadComments(widget.postId);
      if (!mounted) return;
      setState(() {
        _comments = comments;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final comment = await widget.service.addComment(widget.postId, text);
      if (!mounted) return;
      _controller.clear();
      setState(() => _comments.add(comment));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Bad state: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        height: MediaQuery.sizeOf(context).height * .72,
        decoration: BoxDecoration(color: scheme.surface, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 12, 8),
              child: Row(
                children: [
                  Expanded(child: Text('Discussion', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900))),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const NovynIcon(Icons.close_rounded)),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null && _comments.isEmpty
                      ? Center(child: Text(_error!, textAlign: TextAlign.center))
                      : _comments.isEmpty
                          ? Center(child: Text('No comments yet. Start the discussion.', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)))
                          : ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _comments.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 13),
                              itemBuilder: (context, index) {
                                final comment = _comments[index];
                                final author = comment['author'] is Map ? Map<String, dynamic>.from(comment['author']) : <String, dynamic>{};
                                final name = author['displayName']?.toString() ?? author['username']?.toString() ?? 'Novyn user';
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    UserAvatar(name: name, photoUrl: author['avatarId']?.toString() ?? '', radius: 15),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(name, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w800)),
                                          const SizedBox(height: 3),
                                          Text(comment['text']?.toString() ?? '', style: theme.textTheme.bodySmall?.copyWith(height: 1.4)),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      maxLength: 500,
                      minLines: 1,
                      maxLines: 3,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: 'Write a comment...',
                        filled: true,
                        fillColor: scheme.surfaceContainerLow,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
                        : const NovynIcon(Icons.send_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReportReasonSheet extends StatelessWidget {
  const _ReportReasonSheet({required this.onSelect});

  final ValueChanged<String> onSelect;

  static const reasons = [
    ('spam', 'Spam or misleading'),
    ('harassment', 'Harassment or bullying'),
    ('hate', 'Hateful content'),
    ('unsafe', 'Unsafe content'),
    ('other', 'Something else'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: Theme.of(context).colorScheme.outlineVariant, borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: 14),
            Text('Report this content', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            ...reasons.map((item) => ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(item.$2, style: theme.textTheme.bodyMedium),
              trailing: const NovynIcon(Icons.chevron_right_rounded),
              onTap: () => onSelect(item.$1),
            )),
          ],
        ),
      ),
    );
  }
}