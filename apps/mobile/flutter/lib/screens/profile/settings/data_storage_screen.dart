import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:novyn/services/haptic_service.dart';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/settings_service.dart';
import '../../../services/auth_service.dart';
import '../../../services/media_storage_service.dart';
import '../../../theme/novyn_theme.dart';
import '../../../widgets/novyn_page_route.dart';

class DataStorageScreen extends StatefulWidget {
  const DataStorageScreen({super.key});

  @override
  State<DataStorageScreen> createState() => _DataStorageScreenState();
}

class _DataStorageScreenState extends State<DataStorageScreen> {
  int _usageRefreshKey = 0;
  bool _clearingCache = false;
  int _mediaExpiryDays = 0;
  bool _savingMediaExpiry = false;

  @override
  void initState() {
    super.initState();
    _loadMediaExpiry();
  }

  Future<void> _loadMediaExpiry() async {
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username.isEmpty) return;
    final days = await MediaStorageService.getMediaExpiryDays(username);
    if (mounted) setState(() => _mediaExpiryDays = days);
  }

  String _mediaExpiryLabel(int days) => switch (days) {
        1 => '24 hours',
        7 => '7 days',
        30 => '30 days',
        90 => '90 days',
        _ => 'Never',
      };

  String _sizeLabel(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<void> _showMediaExpiryChoice() async {
    if (_savingMediaExpiry) return;
    final selected = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final colors = theme.colorScheme;
        final current = _mediaExpiryDays;
        const options = [
          {'days': 0, 'title': 'Never', 'detail': 'Keep Novyn’s private local media until you delete it or log out.'},
          {'days': 1, 'title': '24 hours', 'detail': 'Remove local copies older than 24 hours.'},
          {'days': 7, 'title': '7 days', 'detail': 'Remove local copies older than 7 days.'},
          {'days': 30, 'title': '30 days', 'detail': 'Remove local copies older than 30 days.'},
          {'days': 90, 'title': '90 days', 'detail': 'Remove local copies older than 90 days.'},
        ];
        return Container(
          decoration: BoxDecoration(
            color: NovynTheme.cardBg(sheetContext),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 44,
                      height: 5,
                      decoration: BoxDecoration(
                        color: colors.outlineVariant,
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Media auto-delete',
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Choose how long Novyn keeps private media copies on this device.',
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  for (final option in options)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        (option['days'] as int) == current
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        color: (option['days'] as int) == current
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                      title: Text(option['title'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text(option['detail'] as String),
                      onTap: () => Navigator.pop(sheetContext, option['days'] as int),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    'Only Novyn’s private copies are affected. Gallery/Files exports and Google Drive backups are never auto-deleted.',
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (selected == null || !mounted || selected == _mediaExpiryDays) return;
    final username = context.read<AuthService>().user?.username.trim() ?? '';
    if (username.isEmpty) {
      context.showNovynAlert(const SnackBar(content: Text('Sign in to change media retention.')));
      return;
    }

    setState(() => _savingMediaExpiry = true);
    try {
      final deletedBytes = await MediaStorageService.setMediaExpiryDays(username, selected);
      if (!mounted) return;
      setState(() {
        _mediaExpiryDays = selected;
        _usageRefreshKey++;
      });
      final message = selected == 0
          ? 'Media auto-delete turned off.'
          : 'Media retention set to ${_mediaExpiryLabel(selected)}. '
              '${deletedBytes > 0 ? 'Removed ${_sizeLabel(deletedBytes)} of expired private media.' : 'No expired media needed removal.'}';
      context.showNovynAlert(SnackBar(content: Text(message)));
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(content: Text('Could not update media retention: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingMediaExpiry = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final colors = Theme.of(context).colorScheme;
    final surface = colors.surface;
    final border = colors.outlineVariant;

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      body: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
          children: [
            _ScreenHeader(
              title: 'Data & storage',
              onBack: () => Navigator.maybePop(context),
              onRefresh: () {
                HapticService.vibrate(NovynHapticType.light);
                setState(() => _usageRefreshKey++);
              },
            ),
            const SizedBox(height: 8),
            _DeviceStorageCard(
              usageKey: _usageRefreshKey,
              clearingCache: _clearingCache,
              onClearCache: _confirmClearCache,
            ),
            const SizedBox(height: 25),

            _sectionHeader('AUTOMATIC DOWNLOADS'),
            _settingsGroup(
              surface: surface,
              border: border,
              children: [
                _storageSettingRow(
                  title: 'Wi-Fi networks',
                  icon: Icons.wifi_rounded,
                  tint: const Color(0xFFCDF1E5),
                  trailing: _whiteValuePill(
                    _downloadLabel(settings.autoDownloadWifi, photosLabel: 'Photos only'),
                    context,
                  ),
                  onTap: () => _showDownloadChoice(settings, isWifi: true),
                ),
                _storageSettingRow(
                  title: 'Mobile data',
                  icon: Icons.smartphone_rounded,
                  tint: const Color(0xFFFFDDCF),
                  trailing: _whiteValuePill(
                    _downloadLabel(settings.autoDownloadMobile, photosLabel: 'Photos only'),
                    context,
                  ),
                  onTap: () => _showDownloadChoice(settings, isWifi: false),
                ),
              ],
            ),
            const SizedBox(height: 25),

            _sectionHeader('MEDIA'),
            _settingsGroup(
              surface: surface,
              border: border,
              children: [
                _storageSettingRow(
                  title: 'Media quality',
                  icon: LucideIcons.image,
                  tint: const Color(0xFFD7E4FF),
                  trailing: _whiteValuePill(_qualityLabel(settings.photoQuality), context),
                  onTap: () => _showQualityChoice(settings),
                ),
                _storageSettingRow(
                  title: 'Media auto-delete',
                  icon: Icons.auto_delete_outlined,
                  tint: const Color(0xFFFFE1CE),
                  trailing: _whiteValuePill(
                    _savingMediaExpiry ? 'Updating…' : _mediaExpiryLabel(_mediaExpiryDays),
                    context,
                  ),
                  onTap: _showMediaExpiryChoice,
                ),
              ],
            ),
            const SizedBox(height: 25),

            _sectionHeader('DOWNLOADS'),
            _settingsGroup(
              surface: surface,
              border: border,
              children: [
                _storageSettingRow(
                  title: 'Your downloads',
                  icon: Icons.download_rounded,
                  tint: const Color(0xFFE6DCFF),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: colors.onSurfaceVariant,
                    size: 23,
                  ),
                  onTap: () => Navigator.push(
                    context,
                    NovynPageRoute<void>(
                      child: const YourDownloadsScreen(),
                      settingsPage: true,
                    ),
                  ).then((_) {
                    if (mounted) setState(() => _usageRefreshKey++);
                  }),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _settingsGroup({
    required Color surface,
    required Color border,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: border.withValues(alpha: .72)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 5),
            children[i],
          ],
        ],
      ),
    );
  }

  Widget _storageSettingRow({
    required String title,
    required IconData icon,
    required Color tint,
    required Widget trailing,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          HapticService.vibrate(NovynHapticType.light);
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: dark ? Color.lerp(tint, colors.surface, .72) : tint,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  icon,
                  color: dark ? colors.onSurface : const Color(0xFF27213D),
                  size: 19,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.2,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              trailing,
            ],
          ),
        ),
      ),
    );
  }

  Widget _whiteValuePill(String value, BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(maxWidth: 154),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.primary,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 3),
          Icon(Icons.keyboard_arrow_down_rounded, color: colors.primary, size: 18),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.05,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  String _downloadLabel(String value, {required String photosLabel}) {
    switch (value) {
      case 'all':
        return 'All media';
      case 'photos':
        return photosLabel;
      case 'none':
        return 'Deactivated';
      default:
        return 'Not set';
    }
  }

  String _qualityLabel(String value) {
    switch (value) {
      case 'high':
        return 'Ultra quality';
      case 'medium':
        return 'Balanced';
      case 'low':
        return 'Data saver';
      default:
        return 'Not set';
    }
  }

  Future<void> _showDownloadChoice(SettingsService settings, {required bool isWifi}) async {
    final current = isWifi ? settings.autoDownloadWifi : settings.autoDownloadMobile;
    final selected = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: NovynTheme.cardBg(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isWifi ? 'Wi-Fi downloads' : 'Mobile data downloads',
                style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text('New incoming attachments are downloaded automatically when Novyn is connected and the selected network policy allows it.'),
              const SizedBox(height: 12),
              for (final option in ['all', 'photos', 'none'])
                RadioListTile<String>(
                  value: option,
                  groupValue: current,
                  title: Text(option == 'all' ? 'All media' : option == 'photos' ? 'Photos only' : 'Off'),
                  activeColor: Theme.of(context).colorScheme.primary,
                  onChanged: (value) => Navigator.pop(sheetContext, value),
                  contentPadding: EdgeInsets.zero,
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null) return;
    if (isWifi) {
      await settings.setAutoDownloadWifi(selected);
    } else {
      await settings.setAutoDownloadMobile(selected);
    }
  }

  Future<void> _showQualityChoice(SettingsService settings) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: NovynTheme.cardBg(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Media quality',
                style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              for (final option in ['high', 'medium', 'low'])
                RadioListTile<String>(
                  value: option,
                  groupValue: settings.photoQuality,
                  title: Text(option == 'high' ? 'High quality' : option == 'medium' ? 'Balanced' : 'Data saver'),
                  subtitle: Text(option == 'high' ? 'Best detail, larger files' : option == 'medium' ? 'Balanced size and clarity' : 'Smaller files, saves data'),
                  activeColor: Theme.of(context).colorScheme.primary,
                  onChanged: (value) => Navigator.pop(sheetContext, value),
                  contentPadding: EdgeInsets.zero,
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null) await settings.setPhotoQuality(selected);
  }

  Future<void> _confirmClearCache() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.48),
      builder: (dialogContext) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: AlertDialog(
          backgroundColor: Theme.of(dialogContext).colorScheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(26),
            side: BorderSide(
              color: Theme.of(dialogContext).colorScheme.outlineVariant,
            ),
          ),
          title: const Text('Clear temporary cache?'),
          content: const Text(
            'This removes files from Novyn’s temporary folder and clears cached images. Your chats, account and saved settings will not be deleted.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.primary,
                foregroundColor: Theme.of(dialogContext).colorScheme.onPrimary,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Clear cache'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _clearingCache = true);
    HapticService.vibrate(NovynHapticType.medium);

    try {
      if (Platform.isAndroid) {
        await _DeviceStorageCard._storageChannel.invokeMethod<void>('clearStorageCache');
      } else {
        final temporaryDirectory = await getTemporaryDirectory();
        if (await temporaryDirectory.exists()) {
          await for (final entity in temporaryDirectory.list(followLinks: false)) {
            try {
              await entity.delete(recursive: true);
            } on FileSystemException {
              // Skip files held by OS
            }
          }
        }
      }

      final attachmentCacheBytes =
          await MediaStorageService.clearAttachmentCache();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();

      if (!mounted) return;
      setState(() {
        _clearingCache = false;
        _usageRefreshKey++;
      });
      context.showNovynAlert(
        SnackBar(
          content: Text(attachmentCacheBytes > 0
              ? 'Temporary and attachment cache cleared (${_sizeLabel(attachmentCacheBytes)}). Your chats are safe.'
              : 'Temporary cache cleared. Your chats are safe.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _clearingCache = false);
      context.showNovynAlert(
        SnackBar(
          content: Text('Could not clear cache: $error'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

class _ScreenHeader extends StatelessWidget {
  final String title;
  final VoidCallback onBack;
  final VoidCallback onRefresh;

  const _ScreenHeader({
    required this.title,
    required this.onBack,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 5, bottom: 12),
      child: Row(
        children: [
          _HeaderCircleButton(
            icon: Icons.arrow_back_rounded,
            onTap: onBack,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: colors.onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -.55,
              ),
            ),
          ),
          _HeaderCircleButton(
            icon: Icons.refresh_rounded,
            onTap: onRefresh,
            foreground: colors.primary,
          ),
        ],
      ),
    );
  }
}

class _HeaderCircleButton extends StatelessWidget {
  const _HeaderCircleButton({
    required this.icon,
    required this.onTap,
    this.foreground,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: colors.outlineVariant.withValues(alpha: .75)),
          ),
          child: Icon(icon, color: foreground ?? colors.onSurface, size: 22),
        ),
      ),
    );
  }
}



class _DeviceStorageCard extends StatelessWidget {
  static const MethodChannel _storageChannel = MethodChannel('com.example.novyn/storage');

  final int usageKey;
  final bool clearingCache;
  final VoidCallback onClearCache;

  const _DeviceStorageCard({
    required this.usageKey,
    required this.clearingCache,
    required this.onClearCache,
  });

  Future<int> _directoryBytes(Directory directory) async {
    if (!await directory.exists()) return 0;
    var total = 0;
    await for (final entity in directory.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } on FileSystemException {
          // ignore
        }
      }
    }
    return total;
  }

  Future<Map<String, int>> _scanPersistentUsage() async {
    final documents = await getApplicationDocumentsDirectory();
    final support = await getApplicationSupportDirectory();
    final candidates = [documents, support];
    final resolved = <String>[];
    for (final directory in candidates) {
      try {
        resolved.add((await directory.resolveSymbolicLinks()).replaceAll('\\', '/'));
      } catch (_) {
        resolved.add(directory.path.replaceAll('\\', '/'));
      }
    }

    // Scan the wider root only once when one provider directory is nested in
    // the other, preventing the same SQLite/Hive/media files being counted twice.
    final roots = <Directory>[];
    for (var i = 0; i < candidates.length; i++) {
      final path = resolved[i];
      final isNested = resolved.asMap().entries.any((entry) {
        if (entry.key == i || path == entry.value) return false;
        final parent = entry.value.endsWith('/')
            ? entry.value
            : '${entry.value}/';
        return path.startsWith(parent);
      });
      if (!isNested && !roots.any((root) => root.path == candidates[i].path)) {
        roots.add(candidates[i]);
      }
    }

    final usage = <String, int>{
      'chats': 0,
      'photos': 0,
      'videos': 0,
      'audio': 0,
      'documents': 0,
      'backups': 0,
      'mediaCache': 0,
      'other': 0,
    };
    const photoExtensions = {
      'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic', 'heif', 'bmp', 'avif',
    };
    const videoExtensions = {
      'mp4', 'mov', 'm4v', 'mkv', 'webm', 'avi', '3gp', 'mpeg', 'mpg',
    };
    const audioExtensions = {
      'mp3', 'm4a', 'wav', 'aac', 'ogg', 'opus', 'flac', 'amr', '3gp',
    };
    const databaseExtensions = {
      'db', 'sqlite', 'sqlite3', 'hive', 'lock', 'db-wal', 'db-shm',
    };

    for (final root in roots) {
      if (!await root.exists()) continue;
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        try {
          final bytes = await entity.length();
          if (bytes <= 0) continue;
          final normalized = entity.path.replaceAll('\\', '/').toLowerCase();
          final name = normalized.split('/').last;
          final extension = name.contains('.') ? name.split('.').last : '';

          if (normalized.contains('/novyn downloads/.attachment_cache/') ||
              normalized.contains('/.attachment_cache/')) {
            usage['mediaCache'] = usage['mediaCache']! + bytes;
          } else if (normalized.contains('/novyn backups/')) {
            usage['backups'] = usage['backups']! + bytes;
          } else if (normalized.contains('/novyn downloads/')) {
            final bucket = photoExtensions.contains(extension)
                ? 'photos'
                : videoExtensions.contains(extension)
                    ? 'videos'
                    : audioExtensions.contains(extension)
                        ? 'audio'
                        : 'documents';
            usage[bucket] = usage[bucket]! + bytes;
          } else if (databaseExtensions.contains(extension) ||
              name.startsWith('novyn_fast') ||
              (name.startsWith('messages_') ||
                  name.startsWith('chats_') ||
                  name.startsWith('users_') ||
                  name.startsWith('metadata_')) &&
                  (name.endsWith('.hive') || name.endsWith('.lock'))) {
            usage['chats'] = usage['chats']! + bytes;
          } else {
            usage['other'] = usage['other']! + bytes;
          }
        } on FileSystemException {
          // A file can disappear while the user clears cache or downloads.
        }
      }
    }
    usage['scannedTotal'] = usage.values.fold<int>(0, (sum, value) => sum + value);
    return usage;
  }

  Future<Map<String, int>> _loadUsage() async {
    var installed = 0;
    int? nativeAppData;
    int? nativeCache;
    if (Platform.isAndroid) {
      try {
        final nativeUsage = await _storageChannel.invokeMapMethod<String, dynamic>('getStorageUsage');
        if (nativeUsage != null) {
          installed = (nativeUsage['installed'] as num?)?.toInt() ?? 0;
          nativeAppData = (nativeUsage['appData'] as num?)?.toInt();
          nativeCache = (nativeUsage['cache'] as num?)?.toInt();
        }
      } on PlatformException {
        // Fall back to files accessible through path_provider.
      } on MissingPluginException {
        // Older or non-standard builds use the accessible-directory fallback.
      }
    }

    final usage = await _scanPersistentUsage();
    final scannedTotal = usage['scannedTotal'] ?? 0;
    final appData = nativeAppData != null && nativeAppData > scannedTotal
        ? nativeAppData
        : scannedTotal;
    usage['other'] = (usage['other'] ?? 0) + (appData - scannedTotal);

    final temporary = nativeCache ?? await _directoryBytes(await getTemporaryDirectory());
    return {
      'installed': installed,
      'app': appData,
      'chats': usage['chats'] ?? 0,
      'photos': usage['photos'] ?? 0,
      'videos': usage['videos'] ?? 0,
      'audio': usage['audio'] ?? 0,
      'documents': usage['documents'] ?? 0,
      'backups': usage['backups'] ?? 0,
      'mediaCache': usage['mediaCache'] ?? 0,
      'other': usage['other'] ?? 0,
      'temporary': temporary,
    };
  }

  Widget _storageLegendRow({
    required Color color,
    required String label,
    required String value,
    required Color ink,
  }) {
    return Row(
      children: [
        Container(
          width: 11,
          height: 11,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: ink),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: ink),
        ),
      ],
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final ink = colors.onSurface;
    const categoryColors = <Color>[
      Color(0xFFF15A0A),
      Color(0xFF7049E7),
      Color(0xFF0D9F8D),
      Color(0xFFE02F70),
    ];

    return FutureBuilder<Map<String, int>>(
      key: ValueKey(usageKey),
      future: _loadUsage(),
      builder: (context, snapshot) {
        final values = snapshot.data ?? const <String, int>{};
        final installedBytes = values['installed'] ?? 0;
        final temporaryBytes = values['temporary'] ?? 0;
        final chatBytes = values['chats'] ?? 0;
        final mediaCacheBytes = values['mediaCache'] ?? 0;
        final mediaBreakdownBytes = (values['photos'] ?? 0) +
            (values['videos'] ?? 0) +
            (values['audio'] ?? 0) +
            (values['documents'] ?? 0) +
            (values['backups'] ?? 0) +
            mediaCacheBytes;
        final appBytes = (values['chats'] ?? 0) +
            (values['photos'] ?? 0) +
            (values['videos'] ?? 0) +
            (values['audio'] ?? 0) +
            (values['documents'] ?? 0) +
            (values['backups'] ?? 0) +
            mediaCacheBytes +
            (values['other'] ?? 0);
        final otherBytes = (appBytes - chatBytes).clamp(0, appBytes).toInt();
        final cacheBytes = temporaryBytes + mediaCacheBytes;
        final chartValues = <int>[
          installedBytes,
          otherBytes,
          chatBytes,
          temporaryBytes,
        ];
        final total = chartValues.fold<int>(0, (sum, value) => sum + value);
        final isReady = snapshot.connectionState == ConnectionState.done && snapshot.hasData;
        final totalLabel = isReady ? _formatBytes(total).split(' ') : <String>['…', ''];
        final totalNumber = totalLabel.first;
        final totalUnit = totalLabel.length > 1 ? totalLabel.last : '';

        final labels = <String>[
          'Installed app (APK)',
          'Other app data',
          'Chats & local database',
          'Temporary files & cache',
        ];

        return Column(
          children: [
            SizedBox(
              width: 194,
              height: 194,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size.square(194),
                    painter: _StorageDonutPainter(
                      values: chartValues,
                      colors: categoryColors,
                      trackColor: colors.outlineVariant.withValues(alpha: .45),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            isReady ? totalNumber : '…',
                            style: TextStyle(
                              color: ink,
                              fontSize: 37,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -1.4,
                            ),
                          ),
                          if (totalUnit.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            Text(
                              totalUnit,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'on this device',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  if (!isReady && snapshot.connectionState == ConnectionState.waiting)
                    const Positioned(
                      bottom: 10,
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.6),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            for (var i = 0; i < labels.length; i++) ...[
              _storageLegendRow(
                color: categoryColors[i],
                label: labels[i],
                value: isReady ? _formatBytes(chartValues[i]) : '—',
                ink: ink,
              ),
              if (i != labels.length - 1) const SizedBox(height: 13),
            ],
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: dark ? .14 : .055),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: isReady ? _formatBytes(mediaBreakdownBytes) : '—',
                      style: TextStyle(
                        color: ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    TextSpan(
                      text: ' · Photos, Videos, Audio, Documents, Backups, Attachment cache',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12.5,
                        height: 1.45,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: Material(
                color: dark ? colors.primary : const Color(0xFF211A2E),
                borderRadius: BorderRadius.circular(28),
                child: InkWell(
                  borderRadius: BorderRadius.circular(28),
                  onTap: clearingCache ? null : onClearCache,
                  child: Center(
                    child: clearingCache
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.cleaning_services_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                cacheBytes > 0
                                    ? 'Clear ${_formatBytes(cacheBytes)} cache'
                                    : 'Clear cache',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

}

class _StorageDonutPainter extends CustomPainter {
  const _StorageDonutPainter({
    required this.values,
    required this.colors,
    required this.trackColor,
  });

  final List<int> values;
  final List<Color> colors;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 21.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    final total = values.fold<int>(0, (sum, value) => sum + value);
    if (total <= 0) return;

    var startAngle = -math.pi / 2;
    for (var index = 0; index < values.length; index++) {
      final value = values[index];
      if (value <= 0) continue;
      final sweep = (value / total) * math.pi * 2;
      final gap = math.min(.035, sweep * .18);
      final paint = Paint()
        ..color = colors[index]
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;
      if (sweep > gap) {
        canvas.drawArc(rect, startAngle + gap / 2, sweep - gap, false, paint);
      }
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _StorageDonutPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.colors != colors ||
      oldDelegate.trackColor != trackColor;
}

class YourDownloadsScreen extends StatefulWidget {
  const YourDownloadsScreen({super.key});

  @override
  State<YourDownloadsScreen> createState() => _YourDownloadsScreenState();
}

class _YourDownloadsScreenState extends State<YourDownloadsScreen> {
  int _refreshKey = 0;

  Future<List<File>> _load() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/Novyn Downloads');
    if (!await dir.exists()) return [];
    final files = <File>[];
    await for (final item in dir.list(followLinks: false)) {
      if (item is File) files.add(item);
    }
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return files;
  }

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<void> _open(File file) async {
    try {
      final opened = await launchUrl(
        Uri.file(file.path),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        context.showNovynAlert(
          const SnackBar(content: Text('No app can open this file type.')),
        );
      }
    } catch (_) {
      if (mounted) {
        context.showNovynAlert(
          const SnackBar(content: Text('Could not open this file.')),
        );
      }
    }
  }

  Future<void> _delete(File file) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete downloaded file?'),
        content: Text(file.uri.pathSegments.last),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await file.delete();
      if (mounted) {
        setState(() => _refreshKey++);
        context.showNovynAlert(
          const SnackBar(content: Text('Download deleted.')),
        );
      }
    } catch (_) {
      if (mounted) {
        context.showNovynAlert(
          const SnackBar(content: Text('Could not delete this file.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      appBar: AppBar(
        title: const Text('Your downloads'),
        backgroundColor: NovynTheme.pageBg(context),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: FutureBuilder<List<File>>(
        key: ValueKey(_refreshKey),
        future: _load(),
        builder: (context, snapshot) {
          final files = snapshot.data ?? [];
          final totalBytes = files.fold<int>(0, (sum, file) {
            try { return sum + file.lengthSync(); } catch (_) { return sum; }
          });
          return RefreshIndicator(
            onRefresh: () async => setState(() => _refreshKey++),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        colors.primary.withValues(alpha: .16),
                        colors.primary.withValues(alpha: .06),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: .13),
                          borderRadius: BorderRadius.circular(17),
                        ),
                        child: Icon(Icons.folder_rounded,
                            color: colors.primary, size: 28),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Saved on this device',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w900,
                                )),
                            const SizedBox(height: 4),
                            Text(
                              snapshot.connectionState == ConnectionState.waiting
                                  ? 'Loading your files…'
                                  : '${files.length} files  ·  ${_size(totalBytes)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh downloads',
                        onPressed: () => setState(() => _refreshKey++),
                        icon: Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const Padding(
                    padding: EdgeInsets.all(36),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (snapshot.hasError)
                  _CardShell(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Could not load downloaded files. Please try again.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  )
                else if (files.isEmpty)
                  _CardShell(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 34),
                      child: Column(
                        children: [
                          Icon(Icons.download_for_offline_outlined,
                              size: 48, color: colors.onSurfaceVariant),
                          const SizedBox(height: 14),
                          Text('No downloads yet',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w900,
                              )),
                          const SizedBox(height: 6),
                          Text(
                            'Files you download from chat attachments will appear here.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  _CardShell(
                    child: Column(
                      children: [
                        for (var i = 0; i < files.length; i++) ...[
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 5),
                            leading: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: .10),
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: Icon(Icons.insert_drive_file_outlined,
                                  color: colors.primary),
                            ),
                            title: Text(
                              files[i].uri.pathSegments.last,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            subtitle: FutureBuilder<int>(
                              future: files[i].length(),
                              builder: (_, size) => Text(
                                size.hasData
                                    ? _size(size.data!)
                                    : 'Calculating size…',
                              ),
                            ),
                            trailing: PopupMenuButton<String>(
                              tooltip: 'File actions',
                              onSelected: (action) {
                                if (action == 'open') _open(files[i]);
                                if (action == 'delete') _delete(files[i]);
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'open',
                                  child: ListTile(
                                    leading: Icon(Icons.open_in_new_rounded),
                                    title: Text('Open'),
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: ListTile(
                                    leading: Icon(Icons.delete_outline_rounded),
                                    title: Text('Delete'),
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (i != files.length - 1)
                            Divider(
                              height: 1,
                              indent: 72,
                              color: colors.outlineVariant,
                            ),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 14),
                Text(
                  'Downloads are stored locally in Novyn and remain on this device until you delete them.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CardShell extends StatelessWidget {
  final Widget child;

  const _CardShell({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: NovynTheme.cardBg(context),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
          child: child,
        ),
      ),
    );
  }
}
