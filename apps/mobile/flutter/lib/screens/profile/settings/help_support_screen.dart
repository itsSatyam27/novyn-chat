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
      Icons.menu_book_outlined,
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
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF19171F) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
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
              const SizedBox(height: 10),
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Theme.of(sheetContext).colorScheme.primary.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(entry.icon, color: Theme.of(sheetContext).colorScheme.primary, size: 21),
                  ),
                  const SizedBox(width: 10),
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
              const SizedBox(height: 12),
              Text(
                entry.title,
                style: TextStyle(
                  color: ink,
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.5,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                entry.detail,
                style: TextStyle(color: muted, fontSize: 12.5, height: 1.42),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('Got it', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _header(Color ink, Color surface) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Material(
            color: surface,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              onTap: () => Navigator.maybePop(context),
              borderRadius: BorderRadius.circular(20),
              child: SizedBox(
                width: 42,
                height: 42,
                child: Icon(Icons.arrow_back_rounded, color: ink, size: 22),
              ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Text(
              'Help & Support',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 20.5,
                fontWeight: FontWeight.w800,
                color: ink,
                letterSpacing: -.55,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _search(Color ink, Color muted, Color surface, Color border) {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: border.withValues(alpha: .35)),
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _query = value),
        textInputAction: TextInputAction.search,
        style: TextStyle(color: ink, fontSize: 14.5),
        decoration: InputDecoration(
          hintText: 'Search help topics',
          hintStyle: TextStyle(color: muted, fontSize: 14.5),
          prefixIcon: Icon(Icons.search_rounded, color: muted, size: 22),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                  icon: Icon(Icons.close_rounded, color: muted, size: 19),
                ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 13),
        ),
      ),
    );
  }

  Widget _actionCard({
    required String title,
    required IconData icon,
    required VoidCallback onTap,
    required Color accent,
    required Color ink,
    required Color surface,
  }) {
    return Expanded(
      child: Material(
        color: surface,
        borderRadius: BorderRadius.circular(26),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(26),
          child: SizedBox(
            height: 68,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: accent, size: 23),
                const SizedBox(height: 5),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: ink,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.15,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title, Color ink) {
    return Padding(
      padding: const EdgeInsets.only(left: 1, top: 15, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          color: ink,
          fontSize: 14.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -.2,
        ),
      ),
    );
  }

  Widget _topicCard(
    _HelpEntry entry, {
    required Color accent,
    required Color ink,
    required Color surface,
  }) {
    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(25),
      child: InkWell(
        onTap: () => _showEntry(entry),
        borderRadius: BorderRadius.circular(25),
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Icon(entry.icon, color: accent, size: 20),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 12.5,
                      height: 1.12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.15,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _voteButton(
    IconData icon,
    bool selected,
    VoidCallback onTap, {
    required Color accent,
    required Color surface,
  }) {
    return Material(
      color: selected ? accent.withValues(alpha: .18) : accent.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(
            icon,
            color: accent,
            size: 19,
          ),
        ),
      ),
    );
  }

  Widget _faqCard(
    _HelpEntry entry, {
    required Color accent,
    required Color ink,
    required Color muted,
    required Color surface,
  }) {
    final expanded = _expandedFaq == entry.title;
    final vote = _votes[entry.title];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: surface,
        borderRadius: BorderRadius.circular(23),
        child: InkWell(
          onTap: () => setState(
            () => _expandedFaq = expanded ? null : entry.title,
          ),
          borderRadius: BorderRadius.circular(27),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        entry.title,
                        style: TextStyle(
                          color: ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      expanded ? Icons.remove_rounded : Icons.add_rounded,
                      color: accent,
                      size: 21,
                    ),
                  ],
                ),
                if (expanded) ...[
                  const SizedBox(height: 8),
                  Text(
                    entry.detail,
                    style: TextStyle(
                      color: muted,
                      fontSize: 13.5,
                      height: 1.42,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Was this helpful?',
                          style: TextStyle(
                            color: muted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      _voteButton(
                        Icons.thumb_up_alt_outlined,
                        vote == true,
                        () => setState(() => _votes[entry.title] = true),
                        accent: accent,
                        surface: surface,
                      ),
                      const SizedBox(width: 8),
                      _voteButton(
                        Icons.thumb_down_alt_outlined,
                        vote == false,
                        () => setState(() => _votes[entry.title] = false),
                        accent: accent,
                        surface: surface,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _searchResults({
    required Color ink,
    required Color muted,
    required Color surface,
    required Color accent,
  }) {
    final results = _results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _section(results.length.toString() + ' results', ink),
        if (results.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Text(
              'No matching topics found. Try another search.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 13.5),
            ),
          )
        else
          ...results.map((entry) => Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Material(
              color: surface,
              borderRadius: BorderRadius.circular(22),
              child: ListTile(
                onTap: () => _showEntry(entry),
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: Icon(entry.icon, color: accent, size: 22),
                ),
                title: Text(entry.title, style: TextStyle(
                  color: ink, fontSize: 13.5, fontWeight: FontWeight.w700)),
                subtitle: Text(entry.kind, style: TextStyle(
                  color: muted, fontSize: 11.5)),
                trailing: Icon(Icons.chevron_right_rounded, color: muted),
              ),
            ),
          )),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final pageBg = dark ? NovynTheme.pageBg(context) : const Color(0xFFF3F1FC);
    final surface = dark ? const Color(0xFF252233) : Colors.white;
    final ink = dark ? const Color(0xFFF1EEFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);

    return Scaffold(
      backgroundColor: pageBg,
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 18),
          children: [
            _header(ink, surface),
            _search(ink, muted, surface, theme.colorScheme.outlineVariant),
            if (_query.isEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  _actionCard(
                    title: 'Contact',
                    icon: Icons.headset_mic_outlined,
                    onTap: () => _openIssues(),
                    accent: accent,
                    ink: ink,
                    surface: surface,
                  ),
                  const SizedBox(width: 8),
                  _actionCard(
                    title: 'Report bug',
                    icon: Icons.bug_report_outlined,
                    onTap: () => _openIssues(newBug: true),
                    accent: accent,
                    ink: ink,
                    surface: surface,
                  ),
                  const SizedBox(width: 8),
                  _actionCard(
                    title: 'Feedback',
                    icon: Icons.chat_bubble_outline_rounded,
                    onTap: _openFeedback,
                    accent: accent,
                    ink: ink,
                    surface: surface,
                  ),
                ],
              ),
              _section('Help topics', ink),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _topics.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 7,
                  mainAxisExtent: 52,
                ),
                itemBuilder: (context, index) => _topicCard(
                  _topics[index],
                  accent: accent,
                  ink: ink,
                  surface: surface,
                ),
              ),
              _section('Popular questions', ink),
              ..._faqs.map((entry) => _faqCard(
                entry,
                accent: accent,
                ink: ink,
                muted: muted,
                surface: surface,
              )),
            ] else ...[
              _searchResults(
                ink: ink,
                muted: muted,
                surface: surface,
                accent: accent,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
