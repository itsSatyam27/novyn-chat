import 'package:flutter/material.dart';
import '../../../widgets/novyn_alert.dart';
import 'package:provider/provider.dart';
import '../../../services/socket_service.dart';
import '../../../theme/novyn_theme.dart';
import 'package:novyn/services/haptic_service.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class BlockedUsersScreen extends StatefulWidget {
  const BlockedUsersScreen({super.key});
  @override
  State<BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends State<BlockedUsersScreen> {
  final TextEditingController _usernameController = TextEditingController();
  bool _adding = false;
  String _query = '';

  @override
  void dispose() {
    _usernameController.dispose();
    super.dispose();
  }

  Future<void> _addBlockedUser(SocketService socket) async {
    final username = _usernameController.text.trim().replaceFirst(RegExp(r'^@+'), '');
    if (username.isEmpty || _adding) return;
    FocusScope.of(context).unfocus();
    setState(() => _adding = true);
    HapticService.vibrate(NovynHapticType.selection);
    try {
      final result = await socket.setBlockedUser(username, blocked: true);
      if (!mounted) return;
      if (result['ok'] == true) {
        _usernameController.clear();
        setState(() => _query = '');
        NovynAlert.showEvent(context, NovynAlertEvent.userBlocked('@$username'));
      } else {
        NovynAlert.show(context, result['message']?.toString() ?? 'Could not block this user.', isError: true);
      }
    } catch (error) {
      if (!mounted) return;
      NovynAlert.show(context, error.toString().replaceFirst('Bad state: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _unblock(SocketService socket, String username) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Unblock this user?'),
        content: Text('@$username will be able to contact you again, subject to your privacy settings.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep blocked')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Unblock')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    HapticService.vibrate(NovynHapticType.medium);
    try {
      final result = await socket.setBlockedUser(username, blocked: false);
      if (!mounted) return;
      if (result['ok'] == true) {
        NovynAlert.showEvent(context, NovynAlertEvent.userUnblocked('@$username'));
      } else {
        NovynAlert.show(context, result['message']?.toString() ?? 'Could not unblock this user.', isError: true);
      }
    } catch (error) {
      if (!mounted) return;
      NovynAlert.show(context, error.toString().replaceFirst('Bad state: ', ''), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final socket = context.read<SocketService>();
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xFF211B36);
    final muted = dark ? Colors.white70 : const Color(0xFF71698B);
    final surface = dark ? const Color(0xFF201D2A) : Colors.white;
    final border = dark ? const Color(0xFF39344B) : const Color(0xFFE4DDF4);

    return Scaffold(
      backgroundColor: dark ? const Color(0xFF111019) : const Color(0xFFFBF9FF),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: socket,
          builder: (context, _) {
            final allUsers = socket.blockedUsers;
            final query = _query.trim().toLowerCase().replaceFirst(RegExp(r'^@+'), '');
            final visibleUsers = allUsers.where((name) => name.toLowerCase().contains(query)).toList()
              ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Row(children: [
                  Material(
                    color: surface,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => Navigator.maybePop(context),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: border)),
                        child: NovynIcon(Icons.arrow_back_rounded, color: ink, size: 25),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: Text('Blocked users',
                    style: TextStyle(color: ink, fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -.35))),
                  Container(
                    constraints: const BoxConstraints(minWidth: 46, minHeight: 36),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(24), border: Border.all(color: border)),
                    child: Text('${allUsers.length}',
                      style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w900)),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Container(
                  height: 54,
                  padding: const EdgeInsets.fromLTRB(14, 4, 5, 4),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(40),
                    border: Border.all(color: const Color(0xFFDAD2F0), width: 1.6),
                  ),
                  child: Row(children: [
                    NovynIcon(Icons.alternate_email_rounded, color: muted, size: 25),
                    const SizedBox(width: 13),
                    Expanded(child: TextField(
                      controller: _usernameController,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (value) => setState(() => _query = value),
                      onSubmitted: (_) => _addBlockedUser(socket),
                      style: TextStyle(color: ink, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Block by username',
                        hintStyle: TextStyle(color: muted, fontSize: 14),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    )),
                    const SizedBox(width: 8),
                    Material(
                      color: const Color(0xFF211B2F),
                      shape: const CircleBorder(),
                      child: InkWell(
                        onTap: _adding ? null : () => _addBlockedUser(socket),
                        customBorder: const CircleBorder(),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: _adding
                                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : const NovynIcon(Icons.block_rounded, color: Colors.white, size: 23),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: allUsers.isEmpty
                    ? const _BlockedEmptyState()
                    : visibleUsers.isEmpty
                        ? _BlockedSearchEmptyState(query: _query)
                        : ListView.separated(
                            physics: const BouncingScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                            itemCount: visibleUsers.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final username = visibleUsers[index];
                              return _BlockedUserTile(
                                username: username,
                                onUnblock: () => _unblock(socket, username),
                              );
                            },
                          ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  NovynIcon(Icons.info_outline_rounded, color: muted, size: 19),
                  const SizedBox(width: 9),
                  Flexible(child: Text('Blocking someone doesn’t notify them.',
                    style: TextStyle(color: muted, fontSize: 12.5))),
                ]),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _BlockedUserTile extends StatelessWidget {
  const _BlockedUserTile({required this.username, required this.onUnblock});
  final String username;
  final VoidCallback onUnblock;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
      decoration: BoxDecoration(color: NovynTheme.cardBg(context),
        borderRadius: BorderRadius.circular(19), border: Border.all(color: colors.outlineVariant)),
      child: Row(children: [
        Container(width: 46, height: 46,
          decoration: BoxDecoration(color: const Color(0xFFEF5350).withValues(alpha: .11),
            borderRadius: BorderRadius.circular(15)),
          child: const NovynIcon(Icons.person_off_rounded, color: Color(0xFFE05252), size: 23)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('@$username', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 3),
          Text('Blocked contact', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
        ])),
        const SizedBox(width: 8),
        OutlinedButton(
          onPressed: onUnblock,
          style: OutlinedButton.styleFrom(foregroundColor: colors.onSurface,
            side: BorderSide(color: colors.outlineVariant),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
          child: const Text('Remove', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12))),
      ]),
    );
  }
}

class _BlockedEmptyState extends StatelessWidget {
  const _BlockedEmptyState();

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Theme.of(context).colorScheme.onSurface;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            width: 150,
            height: 150,
            child: Stack(alignment: Alignment.center, children: [
              Container(
                width: 140,
                height: 140,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [Color(0xFFECE7FF), Color(0x00ECE7FF)]),
                ),
              ),
              Positioned(top: 18, right: 25,
                child: Container(width: 15, height: 15, decoration: const BoxDecoration(color: Color(0xFFFFE9A5), shape: BoxShape.circle))),
              Positioned(left: 13, top: 70,
                child: Container(width: 11, height: 11, decoration: const BoxDecoration(color: Color(0xFFC8F0E3), shape: BoxShape.circle))),
              Positioned(left: 28, bottom: 34,
                child: Container(width: 15, height: 15, decoration: const BoxDecoration(color: Color(0xFFFFD6E5), shape: BoxShape.circle))),
              Container(
                width: 90,
                height: 90,
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF29243D) : Colors.white,
                  borderRadius: BorderRadius.circular(40),
                  boxShadow: const [BoxShadow(color: Color(0x225B4BDD), blurRadius: 28, offset: Offset(0, 12))],
                ),
                child: NovynIcon(Icons.verified_user_outlined, color: dark ? const Color(0xFFDCD3FF) : const Color(0xFF5142D4), size: 61),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          Text('Your block list is clear',
            textAlign: TextAlign.center,
            style: TextStyle(color: ink, fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -.35)),
          const SizedBox(height: 8),
          Text('People you block will appear here.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 14, height: 1.35)),
        ]),
      ),
    );
  }
}

class _BlockedSearchEmptyState extends StatelessWidget {
  const _BlockedSearchEmptyState({required this.query});
  final String query;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 26),
      child: Center(child: Text('No blocked user matches "$query".',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))),
    );
  }
}
