import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../services/auth_service.dart';
import '../../services/friend_service.dart';

class PublicProfileScreen extends StatefulWidget {
  const PublicProfileScreen({
    super.key,
    required this.username,
    this.initialProfile,
    this.isInvite = false,
    this.invitedAt,
  });

  final String username;
  final Map<String, dynamic>? initialProfile;
  final bool isInvite;
  final DateTime? invitedAt;

  @override
  State<PublicProfileScreen> createState() => _PublicProfileScreenState();
}

class _PublicProfileScreenState extends State<PublicProfileScreen> {
  late Future<Map<String, dynamic>?> _profileFuture;
  final TextEditingController _noteController = TextEditingController();
  bool _sendingRequest = false;
  bool _requestSent = false;
  String? _requestMessage;

  @override
  void initState() {
    super.initState();
    _profileFuture = widget.initialProfile != null
        ? Future.value(widget.initialProfile)
        : ApiService.getPublicProfile(widget.username);
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _acceptRequest() async {
    final myUsername = context.read<AuthService>().user?.username ?? '';
    if (myUsername.isEmpty || _sendingRequest) return;
    setState(() {
      _sendingRequest = true;
      _requestMessage = null;
    });
    try {
      await context.read<FriendService>().acceptRequest(
        widget.username,
        myUsername,
        widget.username,
      );
      if (!mounted) return;
      setState(() {
        _requestMessage = 'Friend request accepted';
        _profileFuture = ApiService.getPublicProfile(widget.username);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _requestMessage = error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _sendingRequest = false);
    }
  }

  Future<void> _sendRequest() async {
    final myUsername = context.read<AuthService>().user?.username ?? '';
    if (myUsername.isEmpty || myUsername.toLowerCase() == widget.username.toLowerCase()) return;

    setState(() {
      _sendingRequest = true;
      _requestMessage = null;
    });

    try {
      await context.read<FriendService>().sendRequest(
        myUsername,
        widget.username,
        note: _noteController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _requestSent = true;
        _requestMessage = 'Friend request sent';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _requestMessage = error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _sendingRequest = false);
    }
  }

  void _setQuickNote(String value) {
    _noteController.text = value;
    _noteController.selection = TextSelection.collapsed(offset: value.length);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final page = dark ? scheme.surface : const Color(0xFFF5F1FC);
    final card = dark ? scheme.surfaceContainerLow : Colors.white;
    final currentUsername = context.watch<AuthService>().user?.username ?? '';
    final isSelf = currentUsername.toLowerCase() == widget.username.toLowerCase();

    return Scaffold(
      backgroundColor: page,
      appBar: AppBar(
        backgroundColor: page,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        toolbarHeight: 68,
        centerTitle: false,
        leading: IconButton(
          tooltip: 'Back',
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Novyn profile', style: TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w700, fontSize: 18)),
            Text('@' + widget.username, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
      body: FutureBuilder<Map<String, dynamic>?>(
        future: _profileFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Center(child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 60, height: 60, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .09), shape: BoxShape.circle), child: CircularProgressIndicator(strokeWidth: 2.6, color: scheme.primary)),
                const SizedBox(height: 14),
                Text('Loading profile...', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
              ],
            ));
          }
          if (snapshot.hasError) {
            return _ProfileMessage(
              icon: Icons.wifi_off_rounded,
              title: 'Could not load profile',
              message: 'Check your connection and try again.',
              onRetry: () => setState(() => _profileFuture = ApiService.getPublicProfile(widget.username)),
            );
          }
          final profile = snapshot.data;
          if (profile == null) {
            return const _ProfileMessage(
              icon: Icons.person_off_rounded,
              title: 'Profile not found',
              message: 'This Novyn username may have changed or the account may no longer exist.',
            );
          }

          final name = (profile['displayName'] ?? profile['username'] ?? widget.username).toString();
          final username = (profile['username'] ?? widget.username).toString();
          final bio = (profile['bio'] ?? '').toString();
          final avatarUrl = (profile['avatarUrl'] ?? '').toString();
          final canReceiveRequests = profile['canReceiveRequests'] == true;
          final isFriend = profile['isFriend'] == true;
          final hasIncomingRequest = profile['hasIncomingRequest'] == true;
          final hasOutgoingRequest = profile['hasOutgoingRequest'] == true;
          final mutualCount = (profile['mutualFriends'] as num?)?.toInt() ?? 0;
          final mutualNames = profile['mutualFriendNames'] is List
              ? (profile['mutualFriendNames'] as List).map((item) => item.toString()).take(3).toList()
              : <String>[];
          final joined = DateTime.tryParse(profile['createdAt']?.toString() ?? '');

          return ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            children: [
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: .07), blurRadius: 22, offset: const Offset(0, 9))],
                  border: Border.all(color: scheme.outlineVariant.withValues(alpha: dark ? .35 : .20)),
                ),
                child: Column(children: [
                  SizedBox(
                    height: 150,
                    child: Stack(clipBehavior: Clip.none, children: [
                      Positioned(
                        top: 0, left: 0, right: 0,
                        child: Container(
                          height: 100,
                          clipBehavior: Clip.hardEdge,
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFE9E3FA), Color(0xFFDCD2F5)]),
                            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
                          ),
                          child: CustomPaint(painter: _PublicProfileCoverPainter(color: scheme.primary.withValues(alpha: dark ? .18 : .18))),
                        ),
                      ),
                      Positioned(
                        top: 43, left: 0, right: 0,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: card,
                              border: Border.all(color: scheme.surface.withValues(alpha: .95), width: 2),
                              boxShadow: [BoxShadow(color: scheme.shadow.withValues(alpha: .15), blurRadius: 17, offset: const Offset(0, 6))],
                            ),
                            child: CircleAvatar(
                              radius: 44,
                              backgroundColor: scheme.primaryContainer,
                              backgroundImage: avatarUrl.isNotEmpty ? NetworkImage(avatarUrl) : null,
                              child: avatarUrl.isEmpty ? Text(
                                _initials(name),
                                style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 30, fontWeight: FontWeight.w800, color: scheme.onPrimaryContainer),
                              ) : null,
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(17, 0, 17, 18),
                    child: Column(children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 23, letterSpacing: -.45, fontWeight: FontWeight.w800, color: scheme.onSurface)),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .08), borderRadius: BorderRadius.circular(24), border: Border.all(color: scheme.primary.withValues(alpha: .12))),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.alternate_email_rounded, size: 16, color: scheme.primary),
                          const SizedBox(width: 5),
                          Text(username, style: TextStyle(fontFamily: 'PlusJakartaSans', color: scheme.primary, fontSize: 13, fontWeight: FontWeight.w700)),
                        ]),
                      ),
                      if (widget.isInvite) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                          decoration: BoxDecoration(color: const Color(0xFFFFE9A8), borderRadius: BorderRadius.circular(24)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.mail_outline_rounded, size: 17, color: Color(0xFF8B5A00)),
                            const SizedBox(width: 7),
                            Text('Invited you to Novyn · ' + _invitationAge(widget.invitedAt), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF754B00))),
                          ]),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Text(
                        bio.trim().isEmpty ? 'This person has not added a bio yet.' : bio,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 13.5, height: 1.4, fontStyle: bio.trim().isEmpty ? FontStyle.italic : FontStyle.normal, color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 13),
                      if (mutualCount > 0) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .08), borderRadius: BorderRadius.circular(24)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            SizedBox(
                              width: mutualNames.isEmpty ? 0 : 42,
                              height: 27,
                              child: Stack(children: [
                                for (var index = 0; index < mutualNames.length.clamp(0, 2); index++)
                                  Positioned(left: index * 18, child: CircleAvatar(radius: 13, backgroundColor: index.isEven ? const Color(0xFFD8EBFF) : const Color(0xFFD9F5E6), child: Text(_initials(mutualNames[index]), style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF28638E))))),
                              ]),
                            ),
                            const SizedBox(width: 7),
                            Text(mutualCount.toString() + ' mutual friends', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                          ]),
                        ),
                        const SizedBox(height: 9),
                      ],
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                        decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .06), borderRadius: BorderRadius.circular(24)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.calendar_month_outlined, size: 16, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 7),
                          Text('On Novyn since ' + _joinedDate(joined), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                        ]),
                      ),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 16),
              if (!isSelf && !isFriend && !hasIncomingRequest && !hasOutgoingRequest && canReceiveRequests && !_requestSent) ...[
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
                  decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(24), boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: .045), blurRadius: 18, offset: const Offset(0, 6))]),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(Icons.edit_outlined, size: 20, color: scheme.onSurface),
                      const SizedBox(width: 9),
                      Text('Add a note with your request', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: scheme.onSurface)),
                    ]),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _noteController,
                      minLines: 2,
                      maxLines: 3,
                      maxLength: 240,
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(fontSize: 13.5, color: scheme.onSurface),
                      decoration: InputDecoration(
                        hintText: 'Say something to ' + name + ' (optional)',
                        counterText: '',
                        filled: true,
                        fillColor: scheme.primary.withValues(alpha: .045),
                        contentPadding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: scheme.primary.withValues(alpha: .12))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: scheme.primary.withValues(alpha: .14))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: scheme.primary.withValues(alpha: .55), width: 1.4)),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      _QuickNoteChip(label: 'Thanks for the invite', onTap: () => _setQuickNote('Thanks for the invite')),
                      _QuickNoteChip(label: "Hey, it's me", onTap: () => _setQuickNote("Hey, it's me")),
                      _QuickNoteChip(label: "Let's chat here", onTap: () => _setQuickNote("Let's chat here")),
                    ]),
                  ]),
                ),
                const SizedBox(height: 16),
              ],
              Container(
                padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
                decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(24), boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: .04), blurRadius: 18, offset: const Offset(0, 6))]),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(width: 46, height: 46, decoration: BoxDecoration(color: const Color(0xFFFCE3EE), borderRadius: BorderRadius.circular(15)), child: const Icon(Icons.favorite_border_rounded, color: Color(0xFFC12B6F), size: 25)),
                    const SizedBox(width: 11),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(isFriend ? 'Your buddy bond' : 'Start your buddy bond', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: scheme.onSurface)),
                      Text(
                        isFriend
                            ? 'You and ' + name + ' are connected'
                            : hasIncomingRequest
                                ? 'Accept the request to start your bond'
                                : 'Unlocks once ' + name + ' accepts',
                        style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                      ),
                    ])),
                  ]),
                  const SizedBox(height: 16),
                  Row(children: [
                    _LockedBuddyMilestone(icon: Icons.local_fire_department_outlined, label: 'Streaks'),
                    _LockedBuddyMilestone(icon: Icons.star_outline_rounded, label: 'Milestones'),
                    _LockedBuddyMilestone(icon: Icons.favorite_border_rounded, label: 'Buddy level'),
                  ]),
                ]),
              ),
              if (_requestMessage != null) ...[
                const SizedBox(height: 10),
                Text(_requestMessage!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _requestSent ? scheme.primary : scheme.error)),
              ],
              if (!isSelf && !canReceiveRequests) ...[
                const SizedBox(height: 14),
                Text('This person is not accepting friend requests right now.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ],
          );
        },
      ),
      bottomNavigationBar: FutureBuilder<Map<String, dynamic>?>(
        future: _profileFuture,
        builder: (context, snapshot) {
          final profile = snapshot.data;
          final footerName = (profile?['displayName'] ?? profile?['username'] ?? widget.username).toString();
          final canRequest = currentUsername.trim().isNotEmpty && profile?['canReceiveRequests'] == true;
          final isFriend = profile?['isFriend'] == true;
          final hasIncomingRequest = profile?['hasIncomingRequest'] == true;
          final hasOutgoingRequest = profile?['hasOutgoingRequest'] == true;
          final isSelfProfile = currentUsername.toLowerCase() == widget.username.toLowerCase();
          return SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(color: dark ? scheme.surface : Colors.white, border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .28)))),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: FilledButton.icon(
                    onPressed: isSelfProfile || isFriend || hasOutgoingRequest || _requestSent || _sendingRequest || (!hasIncomingRequest && !canRequest)
                        ? null
                        : hasIncomingRequest ? _acceptRequest : _sendRequest,
                    style: FilledButton.styleFrom(
                      backgroundColor: scheme.primary,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: scheme.primary.withValues(alpha: .22),
                      shape: const StadiumBorder(),
                      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    icon: _sendingRequest
                        ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Icon(
                            isFriend || hasOutgoingRequest || _requestSent
                                ? Icons.check_rounded
                                : hasIncomingRequest
                                    ? Icons.person_add_alt_1_rounded
                                    : Icons.person_add_alt_1_rounded,
                            size: 20,
                          ),
                    label: Text(
                      _sendingRequest
                          ? (hasIncomingRequest ? 'Accepting request...' : 'Sending request...')
                          : isFriend
                              ? 'Already friends'
                              : hasIncomingRequest
                                  ? 'Accept friend request'
                                  : (hasOutgoingRequest || _requestSent)
                                      ? 'Request sent'
                                      : 'Send friend request',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.shield_outlined, size: 15, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Flexible(child: Text(
                    isFriend
                        ? 'You are connected on Novyn'
                        : hasIncomingRequest
                            ? 'This person has already sent you a friend request'
                            : hasOutgoingRequest || _requestSent
                                ? 'Your friend request is waiting for a response'
                                : footerName + ' only sees your name and @handle until you connect',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
                  )),
                ]),
              ]),
            ),
          );
        },
      ),
    );
  }

  static String _initials(String value) {
    final words = value.trim().split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();
    if (words.isEmpty) return 'N';
    if (words.length > 1) return (words.first[0] + words.last[0]).toUpperCase();
    return words.first[0].toUpperCase();
  }

  static String _joinedDate(DateTime? date) {
    if (date == null) return 'Nov 2026';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return date.day.toString() + ' ' + months[date.month - 1];
  }

  static String _invitationAge(DateTime? invitedAt) {
    if (invitedAt == null) return 'recently';
    final elapsed = DateTime.now().difference(invitedAt);
    if (elapsed.inMinutes < 1) return 'just now';
    if (elapsed.inHours < 1) return elapsed.inMinutes.toString() + ' min ago';
    if (elapsed.inDays < 1) return elapsed.inHours.toString() + ' hr ago';
    if (elapsed.inDays < 30) return elapsed.inDays.toString() + ' days ago';
    return 'a while ago';
  }
}

class _QuickNoteChip extends StatelessWidget {
  const _QuickNoteChip({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        side: BorderSide(color: scheme.primary.withValues(alpha: .28)),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        minimumSize: const Size(0, 38),
        shape: const StadiumBorder(),
      ),
      child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

class _LockedBuddyMilestone extends StatelessWidget {
  const _LockedBuddyMilestone({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(child: Column(children: [
      Container(
        width: 48, height: 48,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: .07),
          shape: BoxShape.circle,
          border: Border.all(color: scheme.onSurfaceVariant.withValues(alpha: .35), width: 1.5),
        ),
        child: Icon(icon, color: scheme.onSurfaceVariant, size: 21),
      ),
      const SizedBox(height: 6),
      Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
    ]));
  }
}

class _ProfileMessage extends StatelessWidget {
  const _ProfileMessage({required this.icon, required this.title, required this.message, this.onRetry});
  final IconData icon;
  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(child: Padding(
      padding: const EdgeInsets.all(28),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
        decoration: BoxDecoration(color: Theme.of(context).brightness == Brightness.dark ? scheme.surfaceContainerLow : Colors.white, borderRadius: BorderRadius.circular(24), border: Border.all(color: scheme.outlineVariant.withValues(alpha: .45))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 62, height: 62, decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .09), shape: BoxShape.circle), child: Icon(icon, size: 30, color: scheme.primary)),
          const SizedBox(height: 15),
          Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: scheme.onSurface)),
          const SizedBox(height: 7),
          Text(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, height: 1.4, color: scheme.onSurfaceVariant)),
          if (onRetry != null) ...[
            const SizedBox(height: 17),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ]),
      ),
    ));
  }
}

class _PublicProfileCoverPainter extends CustomPainter {
  const _PublicProfileCoverPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * .18);
    final paint = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 1.5;
    final maxRadius = size.width * .56;
    for (var index = 1; index <= 5; index++) {
      canvas.drawCircle(center, maxRadius * index / 5, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PublicProfileCoverPainter oldDelegate) => oldDelegate.color != color;
}
