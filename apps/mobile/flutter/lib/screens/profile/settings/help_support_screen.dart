import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import '../../../theme/novyn_theme.dart';
import 'feedback_screen.dart';

class _HelpEntry {
  const _HelpEntry(this.title, this.subtitle, this.detail, this.icon,
      this.accent, this.kind);
  final String title;
  final String subtitle;
  final String detail;
  final IconData icon;
  final Color accent;
  final String kind;
}

class HelpSupportScreen extends StatefulWidget {
  const HelpSupportScreen({super.key});
  @override
  State<HelpSupportScreen> createState() => _HelpSupportScreenState();
}

class _HelpSupportScreenState extends State<HelpSupportScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  String? _expandedFaq = 'How do I back up my chats?';
  final Map<String, bool> _votes = {};

  static const _topics = <_HelpEntry>[
    _HelpEntry(
      'Getting started',
      'Chats, contacts, calls and settings',
      'Start conversations from Chats, find people in Friends, and personalize Novyn from your profile settings.',
      Icons.menu_book_rounded,
      Color(0xFF7257F4),
      'Help topic',
    ),
    _HelpEntry(
      'Account & privacy',
      'Privacy controls and security',
      'Review your account details, app lock, blocked contacts, presence and privacy controls from Settings.',
      Icons.lock_outline_rounded,
      Color(0xFF289868),
      'Help topic',
    ),
    _HelpEntry(
      'Chat backup',
      'Create and restore a chat backup',
      'Open Settings → Chat Settings → Chat backup. Create a backup before changing devices, then use Restore when setting up Novyn again.',
      Icons.cloud_upload_outlined,
      Color(0xFF3888E9),
      'Help topic',
    ),
    _HelpEntry(
      'Friends & requests',
      'Add people by username',
      'Open Friends, search for a person by their Novyn username, and send a friend request. You can review incoming requests in the same area.',
      Icons.people_outline_rounded,
      Color(0xFFD34F88),
      'Help topic',
    ),
    _HelpEntry(
      'Calls & video',
      'Audio and video calling',
      'Open a conversation and use its call controls to start an audio or video call. Check microphone and camera permissions if a call cannot start.',
      Icons.call_outlined,
      Color(0xFF2A9D8F),
      'Help topic',
    ),
    _HelpEntry(
      'Notifications',
      'Alerts, sounds and Do Not Disturb',
      'Open Settings → Notifications to manage message previews, sounds, vibration and Do Not Disturb preferences.',
      Icons.notifications_none_rounded,
      Color(0xFFD69836),
      'Help topic',
    ),
  ];

  static const _faqs = <_HelpEntry>[
    _HelpEntry(
      'How do I back up my chats?',
      'Popular question',
      'Open Settings → Chat Settings and choose Chat backup. Backups are encrypted, and you can restore them when you set up Novyn again.',
      Icons.description_outlined,
      Color(0xFF7257F4),
      'Popular question',
    ),
    _HelpEntry(
      'How do I stop screenshots in chats?',
      'Popular question',
      'Open the conversation settings and review the privacy controls available for that chat. Availability can depend on the current app build and device.',
      Icons.description_outlined,
      Color(0xFF7257F4),
      'Popular question',
    ),
    _HelpEntry(
      'Who can see when I am online?',
      'Popular question',
      'Your presence is shown according to your current presence and privacy settings. Review the privacy controls in Settings for the options available in your build.',
      Icons.description_outlined,
      Color(0xFF7257F4),
      'Popular question',
    ),
    _HelpEntry(
      'How do I add a friend?',
      'Popular question',
      'Open Friends, search by the person’s Novyn username, and send a friend request.',
      Icons.description_outlined,
      Color(0xFF7257F4),
      'Popular question',
    ),
  ];

  static const _articles = <_HelpEntry>[
    _HelpEntry(
      'Restore a backup on a new phone',
      'Article',
      'Install Novyn on your new phone, sign in to the same account, open Settings → Chat Settings → Chat backup, and follow the restore flow for your saved backup.',
      Icons.article_outlined,
      Color(0xFF7257F4),
      'Article',
    ),
  ];

  List<_HelpEntry> get _results {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return <_HelpEntry>[..._topics, ..._faqs, ..._articles]
        .where((e) =>
            e.title.toLowerCase().contains(q) ||
            e.subtitle.toLowerCase().contains(q) ||
            e.detail.toLowerCase().contains(q))
        .take(8)
        .toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openIssues({bool newBug = false}) async {
    final uri = newBug
        ? Uri.https('github.com', '/itsSatyam27/novyn-chat/issues/new',
            {'title': 'Novyn app bug report'})
        : Uri.parse('https://chat-novyn.web.app/support.html');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      context.showNovynAlert(
          const SnackBar(content: Text('Could not open the support page.')));
    }
  }

  void _openFeedback() => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const FeedbackScreen()));

  void _showEntry(_HelpEntry entry) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final ink = dark ? Colors.white : const Color(0xFF211728);
        final muted = dark ? Colors.white70 : const Color(0xFF77717B);
        return Container(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF19171F) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 48,
                  height: 5,
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF5A5561) : const Color(0xFFD9D0C6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF33324A) : const Color(0xFFDCE7FF),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(entry.icon, color: dark ? Colors.white : const Color(0xFF211728), size: 23),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      entry.kind.toUpperCase(),
                      style: TextStyle(
                        color: muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.transparent,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => Navigator.pop(sheetContext),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: muted.withValues(alpha: .25)),
                        ),
                        child: Icon(Icons.close_rounded, color: ink, size: 21),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                entry.title,
                style: TextStyle(
                  color: ink,
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.5,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                entry.detail,
                style: TextStyle(color: muted, fontSize: 15, height: 1.5),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF211728),
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('Got it', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _header(Color ink, Color border) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 16),
    child: Row(
      children: [
        Material(
          color: Colors.white,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => Navigator.maybePop(context),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: border.withValues(alpha: .6)),
              ),
              child: Icon(Icons.arrow_back_ios_new_rounded, color: ink, size: 17),
            ),
          ),
        ),
        const SizedBox(width: 13),
        Text(
          'Help & Support',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: ink,
            letterSpacing: -.45,
          ),
        ),
      ],
    ),
  );

  Widget _search(Color ink, Color muted, Color surface, Color border) => Container(
        height: 52,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: border.withValues(alpha: 0.5)),
        ),
        child: TextField(
          controller: _searchController,
          onChanged: (v) => setState(() => _query = v),
          textInputAction: TextInputAction.search,
          style: TextStyle(color: ink, fontSize: 14.5),
          decoration: InputDecoration(
            hintText: 'Search help topics',
            hintStyle: TextStyle(color: muted, fontSize: 14.5),
            prefixIcon: const Icon(Icons.search_rounded,
                color: Color(0xFF211728), size: 22),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                    icon: Icon(Icons.close_rounded, color: muted, size: 20),
                  ),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 15),
          ),
        ),
      );

  Widget _actionCard({
    required String title,
    required IconData icon,
    required Color iconColor,
    required Color cardColor,
    required VoidCallback onTap,
    bool external = false,
    required Color ink,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: Material(
        color: dark ? const Color(0xFF211F2A) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: dark ? const Color(0xFF3B374C) : const Color(0xFFE8E3F1),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(22),
          child: SizedBox(
            height: 82,
            child: Stack(
              children: [
                if (external)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Icon(Icons.open_in_new_rounded,
                        color: ink.withValues(alpha: .55), size: 12),
                  ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 42,
                        height: 34,
                        decoration: BoxDecoration(
                          color: dark ? cardColor.withValues(alpha: .2) : cardColor,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(icon, color: iconColor, size: 20),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: TextStyle(
                          color: ink,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          height: 1.05,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(left: 2, top: 20, bottom: 10),
    child: Text(
      title.toUpperCase(),
      style: const TextStyle(
        color: Color(0xFF77717B),
        fontSize: 11.5,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.45,
      ),
    ),
  );

  Widget _topicItem(_HelpEntry entry, Color ink) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tile = dark
        ? const Color(0xFF302D40)
        : switch (entry.title) {
            'Getting started' => const Color(0xFFE4DFFF),
            'Account & privacy' => const Color(0xFFD4F2E7),
            'Chat backup' => const Color(0xFFD9E6FF),
            'Friends & requests' => const Color(0xFFF8DDE9),
            'Calls & video' => const Color(0xFFD9E6FF),
            _ => const Color(0xFFFFEFB9),
          };
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _showEntry(entry),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 34,
                decoration: BoxDecoration(
                  color: tile,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(entry.icon,
                    color: dark ? Colors.white : const Color(0xFF252039),
                    size: 18),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Text(entry.title, style: TextStyle(
                  color: ink, fontSize: 14, fontWeight: FontWeight.w700,
                  letterSpacing: -.1,
                )),
              ),
              Icon(Icons.chevron_right_rounded,
                  color: dark ? Colors.white60 : const Color(0xFF77718F),
                  size: 22),
            ],
          ),
        ),
      ),
    );
  }

  Widget _faqList(Color ink, Color muted, Color surface, Color border) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: border.withValues(alpha: .65)),
      ),
      child: Column(
        children: List.generate(_faqs.length, (index) {
          final entry = _faqs[index];
          final expanded = _expandedFaq == entry.title;
          final vote = _votes[entry.title];
          return Column(
            children: [
              InkWell(
                onTap: () => setState(() => _expandedFaq = expanded ? null : entry.title),
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.title,
                          style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w800),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: expanded ? const Color(0xFF211728) : const Color(0xFFF2EAE2),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          expanded ? Icons.remove_rounded : Icons.add_rounded,
                          color: expanded ? Colors.white : const Color(0xFF211728),
                          size: 19,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (expanded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.detail, style: TextStyle(color: muted, fontSize: 13, height: 1.45)),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Was this helpful?',
                              style: TextStyle(color: muted, fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                          _voteButton(Icons.thumb_up_alt_outlined, vote == true, () {
                            setState(() => _votes[entry.title] = true);
                          }, dark: dark),
                          const SizedBox(width: 8),
                          _voteButton(Icons.thumb_down_alt_outlined, vote == false, () {
                            setState(() => _votes[entry.title] = false);
                          }, dark: dark),
                        ],
                      ),
                    ],
                  ),
                ),
              if (index != _faqs.length - 1)
                Divider(height: 1, color: border.withValues(alpha: .45), indent: 16, endIndent: 16),
            ],
          );
        }),
      ),
    );
  }

  Widget _voteButton(
    IconData icon,
    bool selected,
    VoidCallback onTap, {
    required bool dark,
  }) {
    return Material(
      color: selected
          ? const Color(0xFFE8E0D8)
          : dark
              ? const Color(0xFF34303E)
              : const Color(0xFFF2EAE2),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 42,
          height: 30,
          child: Icon(icon, color: dark ? Colors.white70 : const Color(0xFF5C5660), size: 16),
        ),
      ),
    );
  }

  Widget _searchResults(Color ink, Color muted, Color surface, Color border) {
    final results = _results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10),
          child: Text(
            '${results.length} RESULTS',
            style: const TextStyle(
              color: Color(0xFF77717B),
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
        ),
        if (results.isEmpty)
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: border),
            ),
            child: Center(
              child: Text(
                'No matching topics found. Try another search.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted, fontSize: 13.5),
              ),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: border),
            ),
            child: Column(
              children: List.generate(results.length, (index) {
                final entry = results[index];
                return Column(
                  children: [
                    ListTile(
                      onTap: () => _showEntry(entry),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: entry.accent.withValues(alpha: .13),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(entry.icon, color: entry.accent, size: 19),
                      ),
                      title: Text(
                        entry.title,
                        style: TextStyle(color: ink, fontSize: 13.5, fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(entry.kind, style: TextStyle(color: muted, fontSize: 11.5)),
                      trailing: Icon(Icons.chevron_right_rounded, color: muted),
                    ),
                    if (index != results.length - 1)
                      Divider(height: 1, color: border.withValues(alpha: .5), indent: 68, endIndent: 16),
                  ],
                );
              }),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = dark ? NovynTheme.pageBg(context) : const Color(0xFFF8F6FF);
    final surface = dark ? const Color(0xFF19171F) : Colors.white;
    final ink = dark ? Colors.white : const Color(0xFF211D35);
    final muted = dark ? Colors.white70 : const Color(0xFF77718F);
    final border = dark ? const Color(0xFF514B5A) : const Color(0xFFE6E0F3);

    return Scaffold(
      backgroundColor: pageBg,
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 26),
          children: [
            _header(ink, border),
            _search(ink, muted, surface, border),
            const SizedBox(height: 14),
            if (_query.isEmpty) ...[
              Row(
                children: [
                  _actionCard(
                    title: 'Contact support',
                    icon: Icons.headset_mic_rounded,
                    iconColor: const Color(0xFF211D35),
                    cardColor: dark ? const Color(0xFF353047) : const Color(0xFFE4DFFF),
                    onTap: () => _openIssues(), external: true, ink: ink,
                  ),
                  const SizedBox(width: 10),
                  _actionCard(
                    title: 'Report a bug',
                    icon: Icons.bug_report_rounded,
                    iconColor: const Color(0xFF211D35),
                    cardColor: dark ? const Color(0xFF453137) : const Color(0xFFF8DDE9),
                    onTap: () => _openIssues(newBug: true), external: true, ink: ink,
                  ),
                  const SizedBox(width: 10),
                  _actionCard(
                    title: 'Send feedback',
                    icon: Icons.chat_bubble_outline_rounded,
                    iconColor: const Color(0xFF211D35),
                    cardColor: dark ? const Color(0xFF4C422E) : const Color(0xFFFFEFB9),
                    onTap: _openFeedback, ink: ink,
                  ),
                ],
              ),
              _section('Help topics'),
              Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: border.withValues(alpha: .75)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < _topics.length; i++) ...[
                      _topicItem(_topics[i], ink),
                      if (i != _topics.length - 1)
                        Divider(height: 1, color: border.withValues(alpha: .42),
                            indent: 66, endIndent: 16),
                    ],
                  ],
                ),
              ),
              _section('Popular questions'),
              _faqList(ink, muted, surface, border),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: () => _openIssues(),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('Open support page',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF211728),
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ] else ...[
              _searchResults(ink, muted, surface, border),
            ],
            const SizedBox(height: 18),
            Center(
              child: Text('NOVYN · YOUR SPACE, YOUR PEOPLE',
                style: TextStyle(color: muted.withValues(alpha: .72),
                  fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 1.5)),
            ),
          ],
        ),
      ),
    );
  }


}
