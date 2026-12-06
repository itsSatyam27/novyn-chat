import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../services/auth_service.dart';
import '../../../services/backup_automation_service.dart';
import '../../../services/backup_progress.dart';
import '../../../services/backup_password_service.dart';
import '../../../services/chat_backup_service.dart';
import '../../../services/google_drive_backup_service.dart';
import '../../../services/message_encryption_service.dart';
import '../../../services/socket_service.dart';

class BackupRestoreScreen extends StatefulWidget {
  const BackupRestoreScreen({super.key});

  @override
  State<BackupRestoreScreen> createState() => _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends State<BackupRestoreScreen> {
  bool _working = false;
  bool _dailyEnabled = false;
  String _networkPreference = BackupAutomationService.wifiOnly;
  DateTime? _lastAutomaticBackup;
  String? _activeAction;
  BackupProgress? _backupProgress;
  ChatBackupSelection _selection = const ChatBackupSelection();
  bool _selectionLoaded = false;
  String? _driveAccountEmail;
  bool _driveAccountLoading = true;

  @override
  void initState() {
    super.initState();
    _backupProgress = BackupAutomationService.progress.value;
    BackupAutomationService.progress.addListener(_onBackupProgressChanged);
    _loadAutomaticBackupStatus();
    _loadDriveAccount();
  }

  @override
  void dispose() {
    BackupAutomationService.progress.removeListener(_onBackupProgressChanged);
    super.dispose();
  }

  void _onBackupProgressChanged() {
    if (!mounted) return;
    setState(() => _backupProgress = BackupAutomationService.progress.value);
  }

  Future<void> _loadAutomaticBackupStatus() async {
    final username = context.read<AuthService>().user?.username ?? '';
    final enabled = await BackupAutomationService.isEnabled(username: username);
    final last = await BackupAutomationService.lastSuccessfulBackup(username: username);
    final network = await BackupAutomationService.networkPreference();
    final selection = username.isEmpty
        ? const ChatBackupSelection()
        : await ChatBackupService.loadSelection(username);
    if (!mounted) return;
    setState(() {
      _dailyEnabled = enabled;
      _lastAutomaticBackup = last;
      _networkPreference = network;
      _selection = selection;
      _selectionLoaded = true;
    });
  }

  Future<void> _loadDriveAccount() async {
    try {
      final email = await GoogleDriveBackupService.accountEmail();
      if (!mounted) return;
      setState(() { _driveAccountEmail = email; _driveAccountLoading = false; });
    } catch (_) {
      if (!mounted) return;
      setState(() => _driveAccountLoading = false);
    }
  }

  Future<void> _switchDriveAccount() async {
    if (_working) return;
    setState(() => _driveAccountLoading = true);
    try {
      final email = await GoogleDriveBackupService.switchAccount();
      if (!mounted) return;
      setState(() { _driveAccountEmail = email; _driveAccountLoading = false; });
      _show(email == null ? 'Google Drive account was not connected.' : 'Google Drive backup account switched.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _driveAccountLoading = false);
      _show('Could not switch Google Drive account: $error');
    }
  }

  Future<void> _showBackupSelectionSheet() async {
    if (!_selectionLoaded || _working) return;
    var draft = _selection;
    final selected = await showModalBottomSheet<ChatBackupSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, refresh) {
          final dark = Theme.of(sheetContext).brightness == Brightness.dark;
          final ink = dark ? Colors.white : const Color(0xFF2B1B15);
          final muted = dark ? Colors.white70 : const Color(0xFF76635A);
          const accent = Color(0xFFEF570D);
          final card = dark ? const Color(0xFF29232B) : const Color(0xFFFFF2E9);
          final border = dark ? const Color(0xFF5B4D4A) : const Color(0xFFE9DCD2);
          final count = 1 + [
            draft.contacts, draft.callHistory, draft.photos,
            draft.videos, draft.audio, draft.documents,
          ].where((value) => value).length;

          Widget choice({
            required IconData icon, required String title, required String subtitle,
            required bool value, required ChatBackupSelection Function(bool) update,
            bool locked = false,
          }) {
            return InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: locked ? null : () => refresh(() => draft = update(!value)),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.fromLTRB(13, 12, 12, 12),
                decoration: BoxDecoration(
                  color: value ? card : (dark ? const Color(0xFF211F27) : Colors.white),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: value ? accent : border, width: value ? 1.7 : 1.2),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(width: 42, height: 42,
                      decoration: BoxDecoration(color: dark ? const Color(0xFF42302A) : const Color(0xFFFFE8D9), borderRadius: BorderRadius.circular(15)),
                      child: Icon(icon, color: accent, size: 22)),
                    const Spacer(),
                    if (locked)
                      Icon(Icons.lock_outline_rounded, color: accent, size: 20)
                    else
                      Container(width: 24, height: 24,
                        decoration: BoxDecoration(color: value ? accent : Colors.transparent, shape: BoxShape.circle,
                          border: value ? null : Border.all(color: border, width: 1.5)),
                        child: value ? const Icon(Icons.check_rounded, color: Colors.white, size: 17) : null),
                  ]),
                  const Spacer(),
                  Text(title, style: TextStyle(color: ink, fontSize: 14.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted, fontSize: 11.5)),
                ]),
              ),
            );
          }

          return Container(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetContext).size.height * .88),
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF19171F) : const Color(0xFFFFF8F2),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 18 + MediaQuery.of(sheetContext).viewInsets.bottom),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Center(child: Container(width: 42, height: 5,
                    decoration: BoxDecoration(color: dark ? const Color(0xFF5C5352) : const Color(0xFFD9CBBF), borderRadius: BorderRadius.circular(20)))),
                  const SizedBox(height: 18),
                  Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('What to include', style: TextStyle(color: ink, fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                      const SizedBox(height: 3),
                      Text('Applies to manual and automatic backups', style: TextStyle(color: muted, fontSize: 13)),
                    ])),
                    OutlinedButton(
                      onPressed: () => refresh(() => draft = const ChatBackupSelection(
                        contacts: true, callHistory: true, photos: true, videos: true, audio: true, documents: true)),
                      style: OutlinedButton.styleFrom(foregroundColor: accent, side: BorderSide(color: border, width: 1.4), shape: const StadiumBorder()),
                      child: const Text('Select all'),
                    ),
                  ]),
                  const SizedBox(height: 18),
                  GridView.count(
                    crossAxisCount: 2, crossAxisSpacing: 10, mainAxisSpacing: 10,
                    childAspectRatio: 1.42, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                    children: [
                      choice(icon: Icons.chat_bubble_outline_rounded, title: 'Messages', subtitle: 'Always included', value: true, locked: true, update: (_) => draft),
                      choice(icon: Icons.people_outline_rounded, title: 'Contacts', subtitle: 'Profile cache', value: draft.contacts, update: (v) => draft.copyWith(contacts: v)),
                      choice(icon: Icons.call_outlined, title: 'Calls', subtitle: 'Recent log', value: draft.callHistory, update: (v) => draft.copyWith(callHistory: v)),
                      choice(icon: Icons.image_outlined, title: 'Photos', subtitle: 'Images', value: draft.photos, update: (v) => draft.copyWith(photos: v)),
                      choice(icon: Icons.videocam_outlined, title: 'Videos', subtitle: 'Large files', value: draft.videos, update: (v) => draft.copyWith(videos: v)),
                      choice(icon: Icons.graphic_eq_rounded, title: 'Voice notes', subtitle: 'Audio', value: draft.audio, update: (v) => draft.copyWith(audio: v)),
                      choice(icon: Icons.description_outlined, title: 'Documents', subtitle: 'PDFs, files', value: draft.documents, update: (v) => draft.copyWith(documents: v)),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(width: double.infinity, padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(20)),
                    child: Row(children: [
                      const Icon(Icons.info_outline_rounded, color: accent, size: 22),
                      const SizedBox(width: 10),
                      Expanded(child: Text(
                        '$count of 7 selected · limit 100 MB, up to 45 MB media. Videos are the biggest.',
                        style: TextStyle(color: dark ? Colors.white : const Color(0xFF80340D), fontSize: 12.5, height: 1.35, fontWeight: FontWeight.w600))),
                    ])),
                  const SizedBox(height: 16),
                  SizedBox(width: double.infinity, child: FilledButton(
                    onPressed: () => Navigator.pop(sheetContext, draft),
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF211728), foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 17), shape: const StadiumBorder()),
                    child: const Text('Done', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
                ]),
              ),
            ),
          );
        },
      ),
    );
    if (selected != null && mounted) await _saveBackupSelection(selected);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xFF1D1933);
    final muted = dark ? Colors.white70 : const Color(0xFF625D85);
    final account = context.watch<AuthService>().user;
    final lastBackupLabel = _lastAutomaticBackup == null
        ? 'No successful backup yet'
        : 'Last backup · ${DateFormat('dd MMM yyyy, HH:mm').format(_lastAutomaticBackup!.toLocal())}';

    return Scaffold(
      backgroundColor: dark ? const Color(0xFF111019) : const Color(0xFFFFF6EF),
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Row(
              children: [
                Material(
                  color: dark ? const Color(0xFF211E32) : Colors.white,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.maybePop(context),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(Icons.arrow_back_rounded, color: ink, size: 22),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Backup & restore',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: ink,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.65,
                      fontSize: 22,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF292342) : const Color(0xFFE6DDFB),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  Icon(Icons.verified_user_outlined, color: dark ? const Color(0xFFEDE7FA) : const Color(0xFF35253F), size: 22),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      'AES-256 encrypted · password required to restore',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: dark ? const Color(0xFFEDE7FA) : const Color(0xFF35253F),
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _backupContentsCard(
              context,
              username: account?.username ?? '',
              displayName: account?.displayName ?? '',
              driveEmail: _driveAccountEmail,
              driveAccountLoading: _driveAccountLoading,
            ),
            const SizedBox(height: 22),
            _heading(context, 'Automatic backup'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF263754) : const Color(0xFFC9DDFF),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _backupIcon(
                        Icons.calendar_month_rounded,
                        dark ? const Color(0xFFECE6F8) : const Color(0xFF35253F),
                        dark ? const Color(0xFF3B4F70) : Colors.white,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Daily Google Drive backup',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: ink,
                                fontWeight: FontWeight.w800,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Runs once a day when Novyn opens or reconnects',
                              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                            ),
                          ],
                        ),
                      ),
                      Switch.adaptive(
                        value: _dailyEnabled,
                        activeTrackColor: const Color(0xFFE77D52),
                        activeThumbColor: Colors.white,
                        onChanged: _working ? null : _setDailyBackup,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Back up using',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF3C4D6B) : const Color(0xFFF0F2FA),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _networkOption(
                            value: BackupAutomationService.wifiOnly,
                            label: 'Wi-Fi',
                            icon: Icons.wifi_rounded,
                          ),
                        ),
                        Expanded(
                          child: _networkOption(
                            value: BackupAutomationService.mobileDataOnly,
                            label: 'Mobile data',
                            icon: Icons.signal_cellular_alt_rounded,
                          ),
                        ),
                        Expanded(
                          child: _networkOption(
                            value: BackupAutomationService.wifiAndMobileData,
                            label: 'Both',
                            icon: Icons.swap_vert_rounded,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF344561) : const Color(0xFFF2F5FF),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.access_time_rounded, color: muted, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            lastBackupLabel,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: dark ? Colors.white : const Color(0xFF3D3868),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_backupProgress != null && !_backupProgress!.completed) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: dark ? const Color(0xFF344561) : const Color(0xFFF2F5FF),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _backupProgress!.stage,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: ink,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _backupProgress!.completed
                                    ? (_backupProgress!.cancelled ? 'Cancelled' : _backupProgress!.failed ? 'Failed' : 'Done')
                                    : '${_backupProgress!.percent}%',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: muted,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          LinearProgressIndicator(
                            value: _backupProgress!.percent / 100,
                            backgroundColor: dark ? const Color(0xFF56627A) : Colors.white,
                            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFE77D52)),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _working || (_backupProgress != null && !_backupProgress!.completed)
                              ? null
                              : _backupNow,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF211728),
                            disabledBackgroundColor: const Color(0xFFA6A9C1),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                          label: const Text('Backup now'),
                        ),
                      ),
                      if (_backupProgress != null && !_backupProgress!.completed) ...[
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          onPressed: _cancelBackup,
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF211728),
                            side: const BorderSide(color: Color(0xFF211728), width: 1.3),
                            padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.close_rounded, size: 18),
                          label: const Text('Cancel'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _heading(context, 'Back up'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _backupGridTile(
                    context,
                    icon: Icons.cloud_upload_outlined,
                    title: 'Google Drive',
                    background: dark ? const Color(0xFF28483F) : const Color(0xFFC5EFDE),
                    onTap: () => _drive(restore: false),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _backupGridTile(
                    context,
                    icon: Icons.upload_rounded,
                    title: 'Backup file',
                    background: dark ? const Color(0xFF28483F) : const Color(0xFFC5EFDE),
                    onTap: () => _file(restore: false),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _heading(context, 'Restore'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _backupGridTile(
                    context,
                    icon: Icons.cloud_download_outlined,
                    title: 'Google Drive',
                    background: dark ? const Color(0xFF583A32) : const Color(0xFFF7CBB9),
                    onTap: () => _drive(restore: true),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _backupGridTile(
                    context,
                    icon: Icons.download_rounded,
                    title: 'Backup file',
                    background: dark ? const Color(0xFF583A32) : const Color(0xFFF7CBB9),
                    onTap: () => _file(restore: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _heading(context, 'Encryption identity'),
            const SizedBox(height: 12),
            _actionCard(
              context,
              [
                _ActionItem(Icons.cloud_upload_outlined, 'Protect', () => _identity(restore: false)),
                _ActionItem(Icons.key_rounded, 'Restore', () => _identity(restore: true)),
              ],
              background: dark ? const Color(0xFF594A25) : const Color(0xFFFFE69A),
            ),
            if (_working && (_backupProgress == null || _backupProgress!.completed)) ...[
              const SizedBox(height: 20),
              LinearProgressIndicator(borderRadius: BorderRadius.circular(8)),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  _activeAction ?? 'Working…',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ),
            ],
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF3A2027) : const Color(0xFFFDE8E8),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Color(0xFFC52E2E), size: 23),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Keep your backup password safe. Novyn stores it securely on this device to reuse it for future backups. It is never uploaded in plaintext, and it cannot unlock backups on a new device.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: dark ? const Color(0xFFFFB8B8) : const Color(0xFF9F2525),
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }


  Future<void> _saveBackupSelection(ChatBackupSelection next) async {
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username.isEmpty) {
      _show('Sign in to choose backup contents.');
      return;
    }
    setState(() => _selection = next);
    try {
      await ChatBackupService.saveSelection(username, next);
    } catch (error) {
      final persisted = await ChatBackupService.loadSelection(username);
      if (mounted) {
        setState(() => _selection = persisted);
        _show('Could not save backup choices: $error');
      }
    }
  }

  Widget _backupContentsCard(
    BuildContext context, {
    required String username,
    required String displayName,
    required String? driveEmail,
    required bool driveAccountLoading,
  }) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xFF211728);
    final muted = dark ? Colors.white70 : const Color(0xFF76665D);
    final border = dark ? const Color(0xFF4A414B) : const Color(0xFFF0E2D8);
    final panel = dark ? const Color(0xFF292331) : const Color(0xFFF6F1FF);
    final count = 1 + [
      _selection.contacts, _selection.callHistory, _selection.photos,
      _selection.videos, _selection.audio, _selection.documents,
    ].where((value) => value).length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF211E27) : Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 52, height: 52, decoration: const BoxDecoration(color: Color(0xFFFFE8D9), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Text((displayName.isNotEmpty ? displayName : username).isEmpty ? '?' : (displayName.isNotEmpty ? displayName : username)[0].toUpperCase(),
              style: const TextStyle(color: Color(0xFFC9430A), fontSize: 22, fontWeight: FontWeight.w800))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('BACKUP ACCOUNT', style: TextStyle(color: muted, fontSize: 11.5, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 3),
            Text(username.isEmpty ? 'No Novyn account signed in' : '${displayName.isEmpty ? username : displayName} · @$username',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w800)),
          ])),
        ]),
        const SizedBox(height: 14),
        Divider(color: border, height: 1),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(20)),
          child: Row(children: [
            Container(width: 46, height: 46,
              decoration: BoxDecoration(color: dark ? const Color(0xFF373047) : Colors.white, borderRadius: BorderRadius.circular(15)),
              child: Icon(Icons.mail_outline_rounded, color: dark ? Colors.white : const Color(0xFF49389A), size: 23)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Google Drive · backing up to', style: TextStyle(color: muted, fontSize: 11.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(driveAccountLoading ? 'Checking Google account…' : (driveEmail ?? 'Not connected'),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 13.5, fontWeight: FontWeight.w800)),
            ])),
            const SizedBox(width: 6),
            OutlinedButton.icon(
              onPressed: _working || driveAccountLoading ? null : _switchDriveAccount,
              icon: const Icon(Icons.swap_horiz_rounded, size: 16),
              label: Text(driveEmail == null ? 'Connect' : 'Switch'),
              style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF49389A),
                side: const BorderSide(color: Color(0xFFCFC5F2), width: 1.3),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), shape: const StadiumBorder(), visualDensity: VisualDensity.compact),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        Text('Restore only works after signing in to this same Novyn account.',
          style: theme.textTheme.bodySmall?.copyWith(color: muted, height: 1.4)),
        const SizedBox(height: 16),
        InkWell(
          onTap: _selectionLoaded && !_working ? _showBackupSelectionSheet : null,
          borderRadius: BorderRadius.circular(22),
          child: Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(border: Border.all(color: border), borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              Container(width: 46, height: 46,
                decoration: const BoxDecoration(color: Color(0xFFFFE8D9), borderRadius: BorderRadius.all(Radius.circular(15))),
                child: const Icon(Icons.layers_outlined, color: Color(0xFFC9430A), size: 23)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Choose what to back up', style: TextStyle(color: ink, fontSize: 14.5, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text(!_selectionLoaded ? 'Loading backup choices…' : 'Videos ${_selection.videos ? "included" : "excluded"} · limit 100 MB',
                  style: TextStyle(color: muted, fontSize: 12)),
              ])),
              Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: const Color(0xFFFFE8D9), borderRadius: BorderRadius.circular(30)),
                child: Text('$count of 7', style: const TextStyle(color: Color(0xFF8B3A12), fontSize: 11.5, fontWeight: FontWeight.w900))),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: muted, size: 23),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _networkOption({
    required String value,
    required String label,
    required IconData icon,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selected = _networkPreference == value;
    final unselected = dark ? Colors.white70 : const Color(0xFF5B5664);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: _working ? null : () => _setNetworkPreference(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF211728) : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: selected ? Colors.white : unselected),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: TextStyle(
                    color: selected ? Colors.white : unselected,
                    fontSize: 11.5,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(left: 2),
    child: Text(
      text.toUpperCase(),
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 11.5,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.45,
      ),
    ),
  );

  Widget _backupGridTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required Color background,
    required VoidCallback onTap,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF5F0FA) : const Color(0xFF211728);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _working ? null : onTap,
        borderRadius: BorderRadius.circular(28),
        child: Container(
          height: 74,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF322E3B) : Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: ink, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ink,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _backupIcon(IconData icon, Color foreground, Color background) => Container(
    width: 52,
    height: 52,
    decoration: BoxDecoration(color: background, shape: BoxShape.circle),
    child: Icon(icon, color: foreground, size: 24),
  );

  Widget _actionCard(
    BuildContext context,
    List<_ActionItem> items, {
    required Color background,
  }) => Row(
    children: [
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0) const SizedBox(width: 12),
        Expanded(child: _actionRow(context, items[i], background: background)),
      ],
    ],
  );

  Widget _actionRow(
    BuildContext context,
    _ActionItem item, {
    required Color background,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFFFF7E7) : const Color(0xFF211728);
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: _working ? null : item.onTap,
        child: Container(
          height: 74,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF3F382C) : Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Icon(item.icon, color: ink, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ink,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<String?> _passwordForNewBackup(String username) async {
    final remembered = await BackupPasswordService.read(username);
    if (remembered != null) return remembered;
    return _passwordDialog(restore: false);
  }

  Future<String?> _askRestorePassword({bool identity = false}) async {
    if (mounted && _working) {
      setState(() {
        _working = false;
        _activeAction = null;
      });
    }
    final password = await _passwordDialog(restore: true, identity: identity);
    if (mounted && password != null) {
      setState(() {
        _working = true;
        _activeAction = 'Verifying backup password…';
      });
    }
    return password;
  }

  Future<void> _file({required bool restore}) async {
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username.isEmpty) return _show('Sign in to your Novyn account first.');
    final encryption = context.read<SocketService>().encryption;

    if (restore) {
      await _busy('Restoring encrypted backup file…', () async {
        final bytes = await ChatBackupService.pickBackupFileBytes();
        if (bytes == null) return 'Backup selection was cancelled.';
        return _restoreBackupBytes(bytes, username, encryption);
      });
      return;
    }

    final password = await _passwordForNewBackup(username);
    if (password == null || !mounted) return;
    await _busy('Creating encrypted backup file…', () async {
      final saved = await ChatBackupService.exportBackup(
        username: username,
        password: password,
        encryption: encryption,
      );
      if (saved) {
        await BackupPasswordService.save(username, password);
        return 'Encrypted backup file saved. Your backup password is remembered securely on this device.';
      }
      return 'Backup selection was cancelled.';
    });
  }

  Future<void> _backupNow() async {
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username.isEmpty) return _show('Sign in to your Novyn account first.');
    final password = await _passwordForNewBackup(username);
    if (password == null || !mounted) return;
    await _busy('Starting encrypted Drive backup…', () async {
      final savedAt = await BackupAutomationService.backupNow(
        username: username,
        password: password,
        encryption: context.read<SocketService>().encryption,
      );
      if (mounted) setState(() => _lastAutomaticBackup = savedAt);
      return 'Encrypted backup saved to your Google Drive.';
    });
  }

  void _cancelBackup() {
    BackupAutomationService.cancelActiveBackup();
    _show('Cancelling backup…');
  }

  Future<void> _drive({required bool restore}) async {
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username.isEmpty) return _show('Sign in to your Novyn account first.');
    final encryption = context.read<SocketService>().encryption;

    if (restore) {
      await _busy('Restoring from Google Drive…', () async {
        final bytes = await GoogleDriveBackupService.restore();
        if (bytes == null) return 'No Novyn backup was found in that Google Drive account.';
        return _restoreBackupBytes(bytes, username, encryption);
      });
      return;
    }

    final password = await _passwordForNewBackup(username);
    if (password == null || !mounted) return;
    await _busy('Saving encrypted backup to Drive…', () async {
      final bytes = await ChatBackupService.createEncryptedBackup(
        username: username,
        password: password,
        encryption: encryption,
      );
      await GoogleDriveBackupService.save(bytes);
      await BackupPasswordService.save(username, password);
      return 'Encrypted backup saved to your Google Drive app folder. Your backup password is remembered securely on this device.';
    });
  }

  Future<String> _restoreBackupBytes(
    Uint8List bytes,
    String username,
    MessageEncryptionService encryption,
  ) async {
    final remembered = await BackupPasswordService.read(username);
    if (remembered != null) {
      try {
        final counts = await ChatBackupService.restoreBackupBytes(
          bytes: bytes, username: username, password: remembered, encryption: encryption,
        );
        return _restoreSummary(counts);
      } on FormatException catch (error) {
        if (!error.message.toLowerCase().contains('incorrect backup password')) rethrow;
      }
    }
    final entered = await _askRestorePassword();
    if (entered == null || !mounted) return 'Restore was cancelled.';
    final counts = await ChatBackupService.restoreBackupBytes(
      bytes: bytes, username: username, password: entered, encryption: encryption,
    );
    await BackupPasswordService.save(username, entered);
    return _restoreSummary(counts);
  }

  String _restoreSummary(Map<String, int> counts) =>
      'Restored ${counts['messages'] ?? 0} messages, ${counts['chats'] ?? 0} chats, ${counts['contacts'] ?? 0} contacts, ${counts['callLogs'] ?? 0} call logs, ${counts['encryptionKeys'] ?? 0} conversation keys and ${counts['mediaFiles'] ?? 0} media files. Reopen Chats to refresh.';

  Future<void> _identity({required bool restore}) async {
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username.isEmpty) return _show('Sign in to your Novyn account first.');
    var password = await BackupPasswordService.read(username, identity: true);
    password ??= await _passwordDialog(restore: restore, identity: true);
    if (password == null || !mounted) return;
    var activePassword = password;

    await _busy(
      restore ? 'Restoring encryption identity…' : 'Saving encryption identity…',
      () async {
        final socket = context.read<SocketService>();
        if (restore) {
          try {
            await socket.restoreE2eeIdentityBackup(activePassword);
          } on FormatException {
            final replacement = await _askRestorePassword(identity: true);
            if (replacement == null || !mounted) return 'Identity restore was cancelled.';
            await socket.restoreE2eeIdentityBackup(replacement);
            activePassword = replacement;
          }
          await BackupPasswordService.save(username, activePassword, identity: true);
          return 'Encryption identity restored. Reopen chats to decrypt messages.';
        }
        await socket.saveE2eeIdentityBackup(activePassword);
        await BackupPasswordService.save(username, activePassword, identity: true);
        return 'Encrypted identity recovery backup saved. Its recovery password is remembered securely on this device.';
      },
    );
  }

  Future<void> _setNetworkPreference(String preference) async {
    try {
      await BackupAutomationService.setNetworkPreference(preference);
      if (!mounted) return;
      setState(() => _networkPreference = preference);
      final username = context.read<AuthService>().user?.username.trim() ?? '';
      if (_dailyEnabled && username.isNotEmpty) {
        unawaited(BackupAutomationService.runIfDue(
          username: username,
          encryption: context.read<SocketService>().encryption,
        ));
      }
      final label = switch (preference) {
        BackupAutomationService.mobileDataOnly => 'Mobile data',
        BackupAutomationService.wifiAndMobileData => 'Wi-Fi and mobile data',
        _ => 'Wi-Fi',
      };
      _show('Automatic backups will use $label.');
    } catch (error) {
      if (mounted) _show('Could not update the network preference: $error');
    }
  }

  Future<void> _setDailyBackup(bool enabled) async {
    if (!enabled) {
      try {
        await BackupAutomationService.disableDaily(
          username: context.read<AuthService>().user?.username,
        );
        if (!mounted) return;
        setState(() => _dailyEnabled = false);
        _show('Daily automatic backup turned off. Your saved backup password is kept for future restores.');
      } catch (error) {
        if (mounted) _show('Could not update the backup setting: $error');
      }
      return;
    }
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username.isEmpty) {
      _show('Sign in to your Novyn account first.');
      return;
    }
    var password = await BackupPasswordService.read(username);
    password ??= await _passwordDialog(restore: false);
    if (password == null || !mounted) return;
    final selectedPassword = password;
    await _busy('Creating first encrypted Drive backup…', () async {
      final savedAt = await BackupAutomationService.enableDaily(
        username: username,
        password: selectedPassword,
        encryption: context.read<SocketService>().encryption,
      );
      if (mounted) {
        setState(() {
          _dailyEnabled = true;
          _lastAutomaticBackup = savedAt;
        });
      }
      return 'Daily backup enabled. Your first encrypted Drive backup is saved.';
    });
  }

  Future<void> _busy(String label, Future<String> Function() action) async {
    setState(() { _working = true; _activeAction = label; });
    try {
      final message = await action();
      if (mounted) _show(message);
    } catch (error) {
      if (mounted) {
        _show(error is BackupCancelledException
            ? 'Backup cancelled.'
            : error.toString().replaceFirst('FormatException: ', '').replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() { _working = false; _activeAction = null; });
    }
  }

  Future<String?> _passwordDialog({required bool restore, bool identity = false}) async {
    final controller = TextEditingController();
    final confirm = TextEditingController();
    var obscure = true;
    String? validationError;
    final minLength = identity ? 12 : 8;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, refresh) {
          final dark = Theme.of(sheetContext).brightness == Brightness.dark;
          final ink = dark ? Colors.white : const Color(0xFF211728);
          final muted = dark ? Colors.white70 : const Color(0xFF77717B);
          final fieldFill = dark ? const Color(0xFF24212B) : const Color(0xFFFFFCF8);
          final borderColor = dark ? const Color(0xFF514B5A) : const Color(0xFFE4D9CE);
          final title = identity
              ? (restore ? 'Restore encryption identity' : 'Protect encryption identity')
              : (restore ? 'Restore your backup' : 'Protect your backup');
          final description = restore
              ? 'Enter the password used to protect this backup.'
              : 'Create a password with at least $minLength characters. You will need it to restore this backup.';

          InputDecoration passwordDecoration({
            required String label,
            Widget? suffix,
          }) {
            return InputDecoration(
              labelText: label.toUpperCase(),
              labelStyle: TextStyle(
                color: muted,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: .8,
              ),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              hintText: '••••••••',
              hintStyle: TextStyle(color: muted.withValues(alpha: .7), letterSpacing: 2),
              filled: true,
              fillColor: fieldFill,
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 19),
              suffixIcon: suffix,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: BorderSide(color: borderColor, width: 1.6),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: const BorderSide(color: Color(0xFF8C7BB8), width: 1.8),
              ),
            );
          }

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF19171F) : Colors.white,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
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
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: dark ? const Color(0xFF33324A) : const Color(0xFFDCE7FF),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Icon(
                            identity ? Icons.key_rounded : Icons.shield_outlined,
                            color: dark ? const Color(0xFFE5E1FA) : const Color(0xFF30233E),
                            size: 25,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              color: ink,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.45,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      description,
                      style: TextStyle(
                        color: dark ? Colors.white70 : const Color(0xFF625D68),
                        fontSize: 15,
                        height: 1.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 22),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      obscureText: obscure,
                      textInputAction: restore ? TextInputAction.done : TextInputAction.next,
                      style: TextStyle(color: ink, fontWeight: FontWeight.w600),
                      decoration: passwordDecoration(
                        label: identity ? 'Recovery password' : 'Backup password',
                        suffix: IconButton(
                          onPressed: () => refresh(() => obscure = !obscure),
                          icon: Icon(
                            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                            color: muted,
                          ),
                        ),
                      ),
                    ),
                    if (!restore) ...[
                      const SizedBox(height: 14),
                      TextField(
                        controller: confirm,
                        obscureText: obscure,
                        textInputAction: TextInputAction.done,
                        style: TextStyle(color: ink, fontWeight: FontWeight.w600),
                        decoration: passwordDecoration(label: 'Confirm password'),
                      ),
                    ],
                    if (validationError != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        validationError!,
                        style: const TextStyle(
                          color: Color(0xFFC33F3F),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: ink,
                              side: BorderSide(
                                color: dark ? const Color(0xFF77717F) : const Color(0xFF322D37),
                                width: 1.4,
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: const StadiumBorder(),
                            ),
                            child: const Text(
                              'Cancel',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              if (controller.text.trim().length < minLength) {
                                validationError = 'Use at least $minLength characters.';
                                refresh(() {});
                                return;
                              }
                              if (!restore && controller.text != confirm.text) {
                                validationError = 'The passwords do not match.';
                                refresh(() {});
                                return;
                              }
                              Navigator.pop(sheetContext, controller.text);
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF211728),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              restore ? 'Continue' : 'Create backup',
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    controller.dispose();
    confirm.dispose();
    return result;
  }

  void _show(String message) {
    ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(
      content: Text(message), behavior: SnackBarBehavior.floating));
  }
}

class _ActionItem {
  const _ActionItem(this.icon, this.title, this.onTap);
  final IconData icon;
  final String title;
  final VoidCallback onTap;
}
