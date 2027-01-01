import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import '../../../theme/novyn_theme.dart';
import 'feedback_screen.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class _HelpEntry {
  const _HelpEntry(this.title, this.subtitle, this.detail, this.icon, this.kind);
  final String title;
  final String subtitle;
  final String detail;
  final IconData icon;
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
  String? _expandedFaq;
  final Map<String, bool> _votes = {};

  static const _topics = <_HelpEntry>[
    _HelpEntry('Getting started', 'Chats, contacts and settings',
      'Start conversations from Chats, find people in Friends, and personalize Novyn from your profile settings.',
      Icons.auto_awesome_rounded, 'Help topic'),
    _HelpEntry('Account & privacy', 'Privacy controls and security',
      'Review your account details, app lock, blocked contacts, presence and privacy controls from Settings.',
      Icons.lock_outline_rounded, 'Help topic'),
    _HelpEntry('Chat backup', 'Create and restore a chat backup',
      'Open Settings → Chat Settings → Chat backup. Create a backup before changing devices, then use Restore when setting up Novyn again.',
      Icons.cloud_upload_outlined, 'Help topic'),
    _HelpEntry('Friends & requests', 'Add people by username',
      'Open Friends, search for a person by their Novyn username, and send a friend request. You can review incoming requests in the same area.',
      Icons.people_outline_rounded, 'Help topic'),
    _HelpEntry('Calls & video', 'Audio and video calling',
      'Open a conversation and use its call controls to start an audio or video call. Check microphone and camera permissions if a call cannot start.',
      Icons.call_outlined, 'Help topic'),
    _HelpEntry('Notifications', 'Alerts, sounds and Do Not Disturb',
      'Open Settings → Notifications to manage message previews, sounds, vibration and Do Not Disturb preferences.',
      Icons.notifications_none_rounded, 'Help topic'),
  ];

  static const _faqs = <_HelpEntry>[
    _HelpEntry('How do I back up my chats?', 'Popular question',
      'Open Settings → Chat Settings and choose Chat backup. Backups are encrypted, and you can restore them when you set up Novyn again.',
      Icons.cloud_upload_outlined, 'Popular question'),
    _HelpEntry('How do I stop screenshots in chats?', 'Popular question',
      'Open the conversation settings and review the privacy controls available for that chat. Availability can depend on the current app build and device.',
      Icons.lock_outline_rounded, 'Popular question'),
    _HelpEntry('Who can see when I am online?', 'Popular question',
      'Your presence is shown according to your current presence and privacy settings. Review the privacy controls in Settings for the options available in your build.',
      Icons.visibility_outlined, 'Popular question'),
    _HelpEntry('How do I block someone?', 'Popular question',
      'Open the person’s profile or conversation menu and choose Block, when available. You can review blocked accounts from Settings → Privacy.',
      Icons.person_off_outlined, 'Popular question'),
    _HelpEntry('Why are my calls not connecting?', 'Popular question',
      'Check your internet connection and make sure Novyn has microphone and camera permissions. Ask the other person to check their connection too.',
      Icons.call_outlined, 'Popular question'),
  ];

  List<_HelpEntry> get _results {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return <_HelpEntry>[..._topics, ..._faqs]
        .where((entry) => entry.title.toLowerCase().contains(query) ||
            entry.subtitle.toLowerCase().contains(query) ||
            entry.detail.toLowerCase().contains(query))
        .take(8).toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openSupport() async {
    final uri = Uri.parse('https://chat-novyn.web.app/support.html');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      context.showNovynAlert(
        const SnackBar(content: Text('Could not open the support page.')));
    }
  }

  Future<void> _openBugReport() async {
    final uri = Uri.https('github.com', '/itsSatyam27/novyn-chat/issues/new',
        {'title': 'Novyn app bug report'});
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      context.showNovynAlert(
        const SnackBar(content: Text('Could not open the bug report page.')));
    }
  }

  void _openFeedback() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const FeedbackScreen()));
  }

  void _showEntry(_HelpEntry entry) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF1EEFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);
    final surface = dark ? const Color(0xFF252233) : Colors.white;
    final accent = Theme.of(context).colorScheme.primary;

    showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        decoration: BoxDecoration(color: surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
        child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 42, height: 5,
            decoration: BoxDecoration(color: muted.withValues(alpha: .35),
              borderRadius: BorderRadius.circular(8)))),
          const SizedBox(height: 18),
          Row(children: [
            Container(width: 44, height: 44,
              decoration: BoxDecoration(color: accent.withValues(alpha: .10),
                borderRadius: BorderRadius.circular(15)),
              child: NovynIcon(entry.icon, color: accent, size: 22)),
            const SizedBox(width: 12),
            Expanded(child: Text(entry.kind.toUpperCase(),
              style: TextStyle(color: muted, fontSize: 11,
                fontWeight: FontWeight.w800, letterSpacing: 1))),
            IconButton(tooltip: 'Close',
              onPressed: () => Navigator.pop(sheetContext),
              icon: NovynIcon(Icons.close_rounded, color: ink)),
          ]),
          const SizedBox(height: 12),
          Text(entry.title, style: TextStyle(color: ink, fontSize: 19,
            fontWeight: FontWeight.w800, letterSpacing: -.4)),
          const SizedBox(height: 10),
          Text(entry.detail, style: TextStyle(color: muted,
            fontSize: 14, height: 1.5)),
          const SizedBox(height: 20),
          SizedBox(width: double.infinity, height: 52,
            child: FilledButton(
              onPressed: () => Navigator.pop(sheetContext),
              style: FilledButton.styleFrom(backgroundColor: accent,
                foregroundColor: Colors.white, shape: const StadiumBorder()),
              child: const Text('Got it',
                style: TextStyle(fontWeight: FontWeight.w800)))),
        ]),
      ),
    );
  }

  Widget _header(Color ink, Color surface) => Row(children: [
    Material(color: surface, borderRadius: BorderRadius.circular(20),
      child: InkWell(onTap: () => Navigator.maybePop(context),
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(width: 44, height: 44,
          child: NovynIcon(Icons.arrow_back_rounded, color: ink, size: 22)))),
    const SizedBox(width: 13),
    Text('Help & Support', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800,
      color: ink, letterSpacing: -.5)),
  ]);

  Widget _search(Color ink, Color muted, Color surface) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(height: 52,
      decoration: BoxDecoration(color: surface,
        borderRadius: BorderRadius.circular(30)),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _query = value),
        textInputAction: TextInputAction.search,
        style: TextStyle(color: ink, fontSize: 14.5),
        decoration: InputDecoration(
          hintText: 'Hi! What do you need help with?',
          hintStyle: TextStyle(color: muted, fontSize: 14.5),
          prefixIcon: NovynIcon(Icons.search_rounded, color: muted, size: 16),
          suffixIcon: _query.isEmpty ? null : IconButton(
            tooltip: 'Clear search',
            onPressed: () { _searchController.clear(); setState(() => _query = ''); },
            icon: NovynIcon(Icons.close_rounded, color: accent, size: 19)),
          border: InputBorder.none, enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none, filled: false,
          contentPadding: const EdgeInsets.symmetric(vertical: 15),
        ),
      ),
    );
  }

  Widget _mascot() {
    Widget eye() => Container(width: 12, height: 17,
      decoration: const BoxDecoration(color: Colors.white,
        borderRadius: BorderRadius.all(Radius.elliptical(12, 16))),
      child: Align(alignment: const Alignment(.3, .15),
        child: Container(width: 6, height: 8,
          decoration: const BoxDecoration(color: Color(0xFF211D3A),
            shape: BoxShape.circle))));

    return SizedBox(width: 72, height: 66,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned(left: 7, right: 7, top: 0, bottom: 0,
          child: Container(decoration: const BoxDecoration(
            color: Color(0xFF8B79F2),
            borderRadius: BorderRadius.vertical(top: Radius.circular(34),
              bottom: Radius.circular(13))))),
        Positioned(top: 17, left: 19, child: eye()),
        Positioned(top: 17, right: 19, child: eye()),
        Positioned(top: 36, left: 13, child: Container(width: 9, height: 7,
          decoration: const BoxDecoration(color: Color(0xFFFFA0C0),
            shape: BoxShape.circle))),
        Positioned(top: 36, right: 13, child: Container(width: 9, height: 7,
          decoration: const BoxDecoration(color: Color(0xFFFFA0C0),
            shape: BoxShape.circle))),
        const Positioned(top: 36, left: 28,
          child: CustomPaint(size: Size(17, 10), painter: _MascotSmilePainter())),
      ]),
    );
  }

  Widget _searchHero(Color ink, Color muted, Color surface) => SizedBox(
    height: 94,
    child: Stack(clipBehavior: Clip.none, children: [
      Positioned(top: 0, right: 6, child: _mascot()),
      Positioned(left: 0, right: 0, bottom: 0,
        child: _search(ink, muted, surface)),
    ]),
  );

  Widget _shortcutTile({
    required String title, required IconData icon,
    required VoidCallback onTap, required Color accent,
    required Color ink, required Color surface,
  }) => Material(color: surface, borderRadius: BorderRadius.circular(25),
    child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(25),
      child: SizedBox(height: 84,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(width: 36, height: 36,
            decoration: BoxDecoration(color: accent.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(14)),
            child: NovynIcon(icon, color: accent, size: 22)),
          const SizedBox(height: 6),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(color: ink, fontSize: 11.5,
              fontWeight: FontWeight.w800, letterSpacing: -.2)),
        ]),
      ),
    ),
  );

  Widget _faqPanel({
    required Color accent, required Color ink,
    required Color muted, required Color surface,
  }) => Container(
    padding: const EdgeInsets.fromLTRB(16, 15, 14, 13),
    decoration: BoxDecoration(color: surface,
      borderRadius: BorderRadius.circular(26)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(left: 1, bottom: 8),
        child: Text('Popular questions',
          style: TextStyle(color: ink, fontSize: 15.5,
            fontWeight: FontWeight.w800, letterSpacing: -.25))),
      ..._faqs.map((entry) {
        final expanded = _expandedFaq == entry.title;
        final vote = _votes[entry.title];
        return Column(children: [
          InkWell(
            onTap: () => setState(
              () => _expandedFaq = expanded ? null : entry.title),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(children: [
                Expanded(child: Text(entry.title,
                  style: TextStyle(color: ink, fontSize: 13.2,
                    fontWeight: FontWeight.w600, letterSpacing: -.2))),
                const SizedBox(width: 8),
                NovynIcon(Icons.chevron_right_rounded, color: accent, size: 24),
              ]),
            ),
          ),
          if (expanded) ...[
            Align(alignment: Alignment.centerLeft,
              child: Padding(padding: const EdgeInsets.only(bottom: 10, right: 8),
                child: Text(entry.detail, style: TextStyle(color: muted,
                  fontSize: 13, height: 1.45)))),
            Row(children: [
              Expanded(child: Text('Was this helpful?',
                style: TextStyle(color: muted, fontSize: 11.5))),
              IconButton(visualDensity: VisualDensity.compact,
                tooltip: 'Helpful',
                onPressed: () => setState(() => _votes[entry.title] = true),
                icon: NovynIcon(Icons.thumb_up_alt_outlined, size: 18,
                  color: vote == true ? accent : muted)),
              IconButton(visualDensity: VisualDensity.compact,
                tooltip: 'Not helpful',
                onPressed: () => setState(() => _votes[entry.title] = false),
                icon: NovynIcon(Icons.thumb_down_alt_outlined, size: 18,
                  color: vote == false ? accent : muted)),
            ]),
          ],
        ]);
      }),
    ]),
  );

  Widget _searchResults({
    required Color accent, required Color ink,
    required Color muted, required Color surface,
  }) {
    final results = _results;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 9),
        child: Text('${results.length} results',
          style: TextStyle(color: ink, fontSize: 14.5,
            fontWeight: FontWeight.w800))),
      if (results.isEmpty)
        Container(width: double.infinity, padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(color: surface,
            borderRadius: BorderRadius.circular(24)),
          child: Text('No matching topics found. Try another search.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 13.5)))
      else
        Container(decoration: BoxDecoration(color: surface,
          borderRadius: BorderRadius.circular(24)),
          child: Column(children: results.map((entry) => ListTile(
            onTap: () => _showEntry(entry),
            leading: Container(width: 38, height: 38,
              decoration: BoxDecoration(color: accent.withValues(alpha: .10),
                borderRadius: BorderRadius.circular(13)),
              alignment: Alignment.center,
              child: NovynIcon(entry.icon, color: accent, size: 20)),
            title: Text(entry.title, style: TextStyle(color: ink,
              fontSize: 13, fontWeight: FontWeight.w700)),
            subtitle: Text(entry.kind,
              style: TextStyle(color: muted, fontSize: 11)),
            trailing: NovynIcon(Icons.chevron_right_rounded, color: accent),
          )).toList())),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final pageBg = dark ? NovynTheme.pageBg(context) : const Color(0xFFF3F2FC);
    final surface = dark ? const Color(0xFF252233) : Colors.white;
    final ink = dark ? const Color(0xFFF1EEFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF77738E);

    final shortcuts = <({String title, IconData icon, VoidCallback onTap})>[
      (title: 'Start', icon: Icons.play_circle_filled_rounded,
        onTap: () => _showEntry(_topics[0])),
      (title: 'Privacy', icon: Icons.lock_outline_rounded,
        onTap: () => _showEntry(_topics[1])),
      (title: 'Backup', icon: Icons.cloud_upload_outlined,
        onTap: () => _showEntry(_topics[2])),
      (title: 'Friends', icon: Icons.groups_2_outlined,
        onTap: () => _showEntry(_topics[3])),
      (title: 'Calls', icon: Icons.call_outlined,
        onTap: () => _showEntry(_topics[4])),
      (title: 'Alerts', icon: Icons.notifications_none_rounded,
        onTap: () => _showEntry(_topics[5])),
      (title: 'Bug', icon: Icons.bug_report_outlined, onTap: _openBugReport),
      (title: 'Feedback', icon: Icons.chat_bubble_outline_rounded,
        onTap: _openFeedback),
    ];

    return Scaffold(
      backgroundColor: pageBg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(child: Column(children: [
        Expanded(child: ListView(
          physics: const BouncingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          children: [
            _header(ink, surface),
            const SizedBox(height: 10),
            _searchHero(ink, muted, surface),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: shortcuts.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4, crossAxisSpacing: 6,
                mainAxisSpacing: 8, mainAxisExtent: 84),
              itemBuilder: (context, index) {
                final shortcut = shortcuts[index];
                return _shortcutTile(title: shortcut.title,
                  icon: shortcut.icon, onTap: shortcut.onTap,
                  accent: accent, ink: ink, surface: surface);
              },
            ),
            const SizedBox(height: 14),
            if (_query.isEmpty)
              _faqPanel(accent: accent, ink: ink, muted: muted, surface: surface)
            else
              _searchResults(accent: accent, ink: ink, muted: muted, surface: surface),
          ],
        )),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: SizedBox(width: double.infinity, height: 52,
            child: FilledButton(
              onPressed: _openSupport,
              style: FilledButton.styleFrom(backgroundColor: accent,
                foregroundColor: theme.colorScheme.onPrimary,
                shape: const StadiumBorder(), elevation: 0),
              child: const Text('Contact support',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800,
                  letterSpacing: -.15)),
            ),
          ),
        ),
      ])),
    );
  }
}

class _MascotSmilePainter extends CustomPainter {
  const _MascotSmilePainter();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF211D3A)
      ..style = PaintingStyle.stroke..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    final path = Path()..moveTo(1, 1)
      ..quadraticBezierTo(size.width / 2, size.height + 2, size.width - 1, 1);
    canvas.drawPath(path, paint);
  }
  @override
  bool shouldRepaint(covariant _MascotSmilePainter oldDelegate) => false;
}
