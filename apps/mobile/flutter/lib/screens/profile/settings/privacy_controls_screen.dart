import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../../services/settings_service.dart';
import '../../../services/socket_service.dart';
import '../../../widgets/novyn_alert.dart';
import 'package:novyn/services/haptic_service.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class PrivacyControlsScreen extends StatefulWidget {
  const PrivacyControlsScreen({super.key});

  @override
  State<PrivacyControlsScreen> createState() => _PrivacyControlsScreenState();
}

class _PrivacyControlsScreenState extends State<PrivacyControlsScreen> {
  static const Color _purple = Color(0xFF5B4BD8);

  final Map<String, String> _values = {
    'profilePhotoPrivacy': 'friends',
    'presencePrivacy': 'friends',
    'callPrivacy': 'friends',
    'messagePrivacy': 'friends',
    'groupInvitePrivacy': 'friends',
    'friendRequestPrivacy': 'mutuals',
  };

  bool _typingEnabled = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadAccountSettings();
  }

  String _normaliseValue(dynamic value, String fallback) {
    final result = value?.toString().trim().toLowerCase();
    if (result == 'contacts') return 'friends';
    const allowed = {'everyone', 'friends', 'mutuals', 'nobody'};
    return result != null && allowed.contains(result) ? result : fallback;
  }

  String _label(String value) => switch (value) {
        'everyone' => 'Everyone',
        'friends' || 'contacts' => 'Friends',
        'mutuals' => 'Mutuals',
        'nobody' => 'No one',
        _ => 'Friends',
      };

  Future<void> _loadAccountSettings() async {
    try {
      final socket = context.read<SocketService>();
      final settings = context.read<SettingsService>();
      final result = await socket.fetchAccountSettings();
      if (!mounted || result['ok'] != true || result['settings'] is! Map) {
        return;
      }

      final data = Map<String, dynamic>.from(result['settings'] as Map);
      const keys = [
        'profilePhotoPrivacy',
        'presencePrivacy',
        'callPrivacy',
        'messagePrivacy',
        'groupInvitePrivacy',
        'friendRequestPrivacy',
      ];
      final nextValues = <String, String>{};
      for (final key in keys) {
        nextValues[key] = _normaliseValue(data[key], _values[key] ?? 'friends');
      }

      setState(() {
        _values.addAll(nextValues);
        _typingEnabled = data['typingIndicatorsEnabled'] != false;
      });

      final presence = nextValues['presencePrivacy']!;
      final photo = nextValues['profilePhotoPrivacy']!;
      await settings.setLastSeenVisibility(
        presence == 'friends' ? 'contacts' : presence,
        recordPresenceOverride: false,
      );
      await settings.setProfilePhotoVisibility(
        photo == 'friends' ? 'contacts' : photo,
        recordPresenceOverride: false,
      );
      await settings.setReadReceipts(
        data['readReceiptsEnabled'] != false,
        recordPresenceOverride: false,
      );
    } catch (_) {
      // Keep the locally cached values visible when the server is unavailable.
    }
  }

  Future<void> _saveVisibility(String key, String value) async {
    if (_saving || _values[key] == value) return;
    final settings = context.read<SettingsService>();
    final previous = _values[key] ?? 'friends';
    setState(() {
      _saving = true;
      _values[key] = value;
    });

    try {
      final result = await context.read<SocketService>().updateAccountSettings({
        key: value,
      });
      if (result['ok'] != true) {
        throw StateError(
          result['message']?.toString() ?? 'Could not save this setting.',
        );
      }

      if (key == 'presencePrivacy') {
        await settings.setLastSeenVisibility(
          value == 'friends' ? 'contacts' : value,
          recordPresenceOverride: false,
        );
      } else if (key == 'profilePhotoPrivacy') {
        await settings.setProfilePhotoVisibility(
          value == 'friends' ? 'contacts' : value,
          recordPresenceOverride: false,
        );
      }
      await settings.saveSmartPresenceOverride(
        settings.activeSmartPresenceMode,
        key,
        value,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _values[key] = previous);
        NovynAlert.show(
          context,
          error.toString().replaceFirst('Bad state: ', ''),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveChatToggle(String key, bool value) async {
    if (_saving) return;
    final settings = context.read<SettingsService>();
    final previousTyping = _typingEnabled;

    if (key == 'typingIndicatorsEnabled') {
      setState(() => _typingEnabled = value);
    }
    setState(() => _saving = true);

    try {
      final result = await context.read<SocketService>().updateAccountSettings({
        key: value,
      });
      if (result['ok'] != true) {
        throw StateError(
          result['message']?.toString() ?? 'Could not save this setting.',
        );
      }

      if (key == 'readReceiptsEnabled') {
        await settings.setReadReceipts(value, recordPresenceOverride: false);
      }
      await settings.saveSmartPresenceOverride(
        settings.activeSmartPresenceMode,
        key,
        value,
      );
    } catch (error) {
      if (mounted) {
        if (key == 'typingIndicatorsEnabled') {
          setState(() => _typingEnabled = previousTyping);
        }
        NovynAlert.show(
          context,
          error.toString().replaceFirst('Bad state: ', ''),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _setStealthMode(bool enabled) async {
    final settings = context.read<SettingsService>();
    final socket = context.read<SocketService>();
    final previous = settings.stealthModeEnabled;
    try {
      await settings.setStealthMode(enabled);
      await socket.updateStealthMode(enabled);
    } catch (error) {
      await settings.setStealthMode(previous);
      if (mounted) {
        NovynAlert.show(
          context,
          'Could not sync Stealth mode: ' +
              error.toString().replaceFirst('Bad state: ', ''),
          isError: true,
        );
      }
    }
  }

  Future<void> _setDoNotDisturb(bool enabled) async {
    try {
      await context.read<SettingsService>().setDoNotDisturbEnabled(enabled);
    } catch (error) {
      if (mounted) {
        NovynAlert.show(
          context,
          error.toString().replaceFirst('Bad state: ', ''),
          isError: true,
        );
      }
    }
  }

  Future<void> _chooseVisibility(
    String key,
    String title,
    List<String> options,
  ) async {
    if (_saving) return;
    final current = _values[key] ?? 'friends';
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final dark = Theme.of(sheetContext).brightness == Brightness.dark;
        final surface = dark ? const Color(0xFF252233) : Colors.white;
        final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D3A);
        final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: muted.withValues(alpha: .35),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    style: TextStyle(
                      color: ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.3,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                for (final option in options)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    tileColor: option == current
                        ? _purple.withValues(alpha: .10)
                        : Colors.transparent,
                    leading: NovynIcon(
                      option == current
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      color: option == current ? _purple : muted,
                    ),
                    title: Text(
                      _label(option),
                      style: TextStyle(
                        color: option == current ? _purple : ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    trailing: option == current
                        ? const NovynIcon(Icons.check_rounded, color: _purple)
                        : null,
                    onTap: () => Navigator.pop(sheetContext, option),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (selected != null) {
      HapticService.vibrate(NovynHapticType.selection);
      await _saveVisibility(key, selected);
    }
  }

  Widget _sectionTitle(String title, Color muted) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 12),
      child: Text(
        title,
        style: TextStyle(
          color: muted,
          fontSize: 14,
          fontWeight: FontWeight.w700,
          letterSpacing: -.15,
        ),
      ),
    );
  }

  Widget _card(List<Widget> children, Color surface) {
    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(24),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Column(children: children),
    );
  }

  Widget _visibilityRow({
    required IconData icon,
    required String title,
    required String value,
    required VoidCallback onTap,
    required Color ink,
    required Color purple,
  }) {
    return SizedBox(
      height: 58,
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: NovynIcon(icon, color: purple, size: 22),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: ink,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -.3,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _saving ? null : onTap,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _label(value),
                      style: const TextStyle(
                        color: _purple,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.25,
                      ),
                    ),
                    const SizedBox(width: 3),
                    const NovynIcon(
                      Icons.keyboard_arrow_down_rounded,
                      color: _purple,
                      size: 19,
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

  Widget _chatSwitch(bool value, ValueChanged<bool> onChanged, bool dark) {
    return Transform.scale(
      scale: .94,
      child: Switch.adaptive(
        value: value,
        onChanged: _saving ? null : onChanged,
        activeColor: Colors.white,
        activeTrackColor: _purple,
        inactiveThumbColor: Colors.white,
        inactiveTrackColor:
            dark ? const Color(0xFF45415A) : const Color(0xFFDCD9ED),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }

  Widget _chatRow({
    required IconData icon,
    required String title,
    required Widget trailing,
    required Color ink,
    required Color purple,
  }) {
    return SizedBox(
      height: 58,
      child: Row(
        children: [
          SizedBox(width: 34, child: NovynIcon(icon, color: purple, size: 22)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -.3,
              ),
            ),
          ),
          trailing,
        ],
      ),
    );
  }

  Widget _modeCard({
    required BuildContext context,
    required bool selected,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    required Color surface,
    required Color ink,
    required Color muted,
  }) {
    final background = selected ? _purple : surface;
    final foreground = selected ? Colors.white : ink;
    final secondary = selected ? Colors.white.withValues(alpha: .9) : muted;
    return Expanded(
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(28),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(28),
          child: SizedBox(
            height: 105,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  NovynIcon(icon, color: foreground, size: 27),
                  const SizedBox(height: 7),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.3,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: secondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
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

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);
    final page = dark ? const Color(0xFF171522) : const Color(0xFFF3F1FC);
    final surface = dark ? const Color(0xFF252233) : Colors.white;
    const purple = _purple;

    final profilePhoto = _values['profilePhotoPrivacy'] ?? 'friends';
    final presence = _values['presencePrivacy'] ?? 'friends';
    final calls = _values['callPrivacy'] ?? 'friends';
    final messages = _values['messagePrivacy'] ?? 'friends';
    final groups = _values['groupInvitePrivacy'] ?? 'friends';
    final friendRequests = _values['friendRequestPrivacy'] ?? 'mutuals';

    return Scaffold(
      backgroundColor: page,
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 30),
          children: [
            Row(
              children: [
                Material(
                  color: surface,
                  borderRadius: BorderRadius.circular(17),
                  child: InkWell(
                    onTap: () {
                      HapticService.vibrate(NovynHapticType.light);
                      Navigator.maybePop(context);
                    },
                    borderRadius: BorderRadius.circular(17),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: NovynIcon(Icons.arrow_back_rounded, color: ink, size: 23),
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    'Privacy controls',
                    style: TextStyle(
                      color: ink,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.55,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _modeCard(
                  context: context,
                  selected: settings.stealthModeEnabled,
                  icon: LucideIcons.hatGlasses,
                  title: 'Stealth mode',
                  subtitle: 'Browse quietly',
                  onTap: () => _setStealthMode(!settings.stealthModeEnabled),
                  surface: surface,
                  ink: ink,
                  muted: muted,
                ),
                const SizedBox(width: 12),
                _modeCard(
                  context: context,
                  selected: settings.doNotDisturbEnabled,
                  icon: Icons.notifications_off_outlined,
                  title: 'Do not disturb',
                  subtitle: 'Mute notifications',
                  onTap: () => _setDoNotDisturb(!settings.doNotDisturbEnabled),
                  surface: surface,
                  ink: ink,
                  muted: muted,
                ),
              ],
            ),
            const SizedBox(height: 18),
            _sectionTitle('Who can see you', muted),
            _card([
              _visibilityRow(
                icon: Icons.account_circle_outlined,
                title: 'Profile photo',
                value: profilePhoto,
                onTap: () => _chooseVisibility(
                  'profilePhotoPrivacy',
                  'Profile photo visibility',
                  const ['everyone', 'friends', 'nobody'],
                ),
                ink: ink,
                purple: purple,
              ),
              _visibilityRow(
                icon: Icons.visibility_outlined,
                title: 'Online & last seen',
                value: presence,
                onTap: () => _chooseVisibility(
                  'presencePrivacy',
                  'Online & last seen visibility',
                  const ['everyone', 'friends', 'nobody'],
                ),
                ink: ink,
                purple: purple,
              ),
            ], surface),
            const SizedBox(height: 18),
            _sectionTitle('Who can reach you', muted),
            _card([
              _visibilityRow(
                icon: Icons.call_outlined,
                title: 'Calls',
                value: calls,
                onTap: () => _chooseVisibility(
                  'callPrivacy',
                  'Who can call you?',
                  const ['everyone', 'friends', 'nobody'],
                ),
                ink: ink,
                purple: purple,
              ),
              _visibilityRow(
                icon: Icons.chat_bubble_outline_rounded,
                title: 'Messages',
                value: messages,
                onTap: () => _chooseVisibility(
                  'messagePrivacy',
                  'Who can message you?',
                  const ['everyone', 'friends', 'nobody'],
                ),
                ink: ink,
                purple: purple,
              ),
              _visibilityRow(
                icon: Icons.groups_outlined,
                title: 'Group invites',
                value: groups,
                onTap: () => _chooseVisibility(
                  'groupInvitePrivacy',
                  'Who can add you to groups?',
                  const ['everyone', 'friends', 'nobody'],
                ),
                ink: ink,
                purple: purple,
              ),
              _visibilityRow(
                icon: Icons.person_add_alt_1_rounded,
                title: 'Friend requests',
                value: friendRequests,
                onTap: () => _chooseVisibility(
                  'friendRequestPrivacy',
                  'Who can send friend requests?',
                  const ['everyone', 'mutuals', 'nobody'],
                ),
                ink: ink,
                purple: purple,
              ),
            ], surface),
            const SizedBox(height: 18),
            _sectionTitle('In chats', muted),
            _card([
              _chatRow(
                icon: Icons.done_all_rounded,
                title: 'Read receipts',
                trailing: _chatSwitch(
                  settings.readReceipts,
                  (value) => _saveChatToggle('readReceiptsEnabled', value),
                  dark,
                ),
                ink: ink,
                purple: purple,
              ),
              _chatRow(
                icon: Icons.keyboard_outlined,
                title: 'Typing status',
                trailing: _chatSwitch(
                  _typingEnabled,
                  (value) => _saveChatToggle('typingIndicatorsEnabled', value),
                  dark,
                ),
                ink: ink,
                purple: purple,
              ),
            ], surface),
          ],
        ),
      ),
    );
  }
}
