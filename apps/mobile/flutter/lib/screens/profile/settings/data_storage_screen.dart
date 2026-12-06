import 'dart:io';
import 'dart:ui';
import 'package:novyn/services/haptic_service.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/settings_service.dart';
import '../../../services/auth_service.dart';
import '../../../services/media_storage_service.dart';
import '../../../theme/novyn_theme.dart';
import '../../../widgets/settings_feature_tile.dart';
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
    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 36),
          physics: const BouncingScrollPhysics(),
          children: [
            _ScreenHeader(
              title: 'Data & Storage',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 10),
            _DeviceStorageCard(
              usageKey: _usageRefreshKey,
              clearingCache: _clearingCache,
              onClearCache: _confirmClearCache,
              onRefresh: () {
                HapticService.vibrate(NovynHapticType.light);
                setState(() => _usageRefreshKey++);
              },
            ),
            const SizedBox(height: 24),

            _sectionHeader('AUTOMATIC DOWNLOADS'),
            Row(
              children: [
                Expanded(
                  child: SettingsFeatureTile(
                    title: 'Wi-Fi Networks',
                    icon: Icons.wifi_rounded,
                    tint: const Color(0xFFBDEEDC),
                    height: 142,
                    stackTrailing: true,
                    trailing: _whiteValuePill(
                      _downloadLabel(settings.autoDownloadWifi, photosLabel: 'Photos only'),
                      context,
                    ),
                    onTap: () => _showDownloadChoice(settings, isWifi: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SettingsFeatureTile(
                    title: 'Mobile data',
                    icon: Icons.smartphone_rounded,
                    tint: const Color(0xFFFFCBB8),
                    height: 142,
                    stackTrailing: true,
                    trailing: _whiteValuePill(
                      _downloadLabel(settings.autoDownloadMobile, photosLabel: 'Photos only'),
                      context,
                    ),
                    onTap: () => _showDownloadChoice(settings, isWifi: false),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            _sectionHeader('MEDIA QUALITY'),
            SettingsFeatureTile(
              title: 'Media quality',
              icon: Icons.high_quality_outlined,
              tint: const Color(0xFFC9DEFF),
              height: 132,
              trailing: _whiteValuePill(_qualityLabel(settings.photoQuality), context),
              onTap: () => _showQualityChoice(settings),
            ),
            const SizedBox(height: 24),

            _sectionHeader('MEDIA RETENTION'),
            SettingsFeatureTile(
              title: 'Media auto-delete',
              icon: Icons.auto_delete_outlined,
              tint: const Color(0xFFFFD5B8),
              height: 124,
              trailing: _whiteValuePill(
                _savingMediaExpiry ? 'Updating…' : _mediaExpiryLabel(_mediaExpiryDays),
                context,
              ),
              onTap: _showMediaExpiryChoice,
            ),
            const SizedBox(height: 8),
            Text(
              'Expiry applies separately on each device to Novyn’s private media copies. Exported Gallery/Files items and cloud backups stay untouched.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
            ),
            const SizedBox(height: 24),

            _sectionHeader('DOWNLOADS'),
            SettingsFeatureTile(
              title: 'Your downloads',
              icon: Icons.download_rounded,
              tint: const Color(0xFFE2D9FF),
              height: 120,
              trailing: Container(
                width: 38,
                height: 38,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  color: Theme.of(context).colorScheme.primary,
                  size: 19,
                ),
              ),
              onTap: () => Navigator.push(
                context,
                NovynPageRoute<void>(child: const YourDownloadsScreen(), settingsPage: true),
              ).then((_) {
                if (mounted) setState(() => _usageRefreshKey++);
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _whiteValuePill(String value, BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF5143CF);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF29283A) : Colors.white,
        borderRadius: BorderRadius.circular(22),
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
                color: ink,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 3),
          Icon(Icons.keyboard_arrow_down_rounded, color: ink, size: 17),
        ],
      ),
    );
  }

  static Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 9),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: Color(0xFF6246EA),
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
        const SnackBar(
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

  const _ScreenHeader({required this.title, required this.onBack});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D2B);

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: Row(
        children: [
          Material(
            color: dark ? const Color(0xFF211F35) : Colors.white,
            shape: const CircleBorder(),
            child: InkWell(
              onTap: () {
                HapticService.vibrate(NovynHapticType.light);
                onBack();
              },
              customBorder: const CircleBorder(),
              child: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: dark ? const Color(0xFF49435F) : const Color(0xFFE5E0F0),
                  ),
                ),
                child: Icon(Icons.chevron_left_rounded, color: ink, size: 27),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 23,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}



class _DeviceStorageCard extends StatelessWidget {
  static const MethodChannel _storageChannel = MethodChannel('com.example.novyn/storage');

  final int usageKey;
  final bool clearingCache;
  final VoidCallback onClearCache;
  final VoidCallback onRefresh;

  const _DeviceStorageCard({
    required this.usageKey,
    required this.clearingCache,
    required this.onClearCache,
    required this.onRefresh,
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
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: ink),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: ink),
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
    final dark = theme.brightness == Brightness.dark;
    final ink = Colors.white;
    final accentColor = theme.colorScheme.primary;
    final buttonInk = theme.colorScheme.onPrimary;
    final accentHsl = HSLColor.fromColor(accentColor);
    final accentSaturation = accentHsl.saturation.clamp(0.5, 0.95).toDouble();

    // Keep the same accent hue while assigning distinct shades to each
    // storage category, so the bar and its legend always match.
    final accentBorder = accentHsl
        .withSaturation(accentSaturation)
        .withLightness((accentHsl.lightness + (dark ? 0.16 : -0.10)).clamp(0.12, 0.90).toDouble())
        .toColor();
    final cardBg = dark ? NovynTheme.cardBg(context) : const Color(0xFF211B3C);
    final border = dark ? const Color(0xFF2E2D3A) : const Color(0xFF29234F);

    return FutureBuilder<Map<String, int>>(
      key: ValueKey(usageKey),
      future: _loadUsage(),
      builder: (context, snapshot) {
        final values = snapshot.data ?? const <String, int>{};
        final installedBytes = values['installed'] ?? 0;
        final temporaryBytes = values['temporary'] ?? 0;
        final categoryEntries = <Map<String, dynamic>>[
          {'key': 'chats', 'label': 'Chats & local database', 'bytes': values['chats'] ?? 0},
          {'key': 'photos', 'label': 'Photos', 'bytes': values['photos'] ?? 0},
          {'key': 'videos', 'label': 'Videos', 'bytes': values['videos'] ?? 0},
          {'key': 'audio', 'label': 'Audio & voice notes', 'bytes': values['audio'] ?? 0},
          {'key': 'documents', 'label': 'Documents & downloads', 'bytes': values['documents'] ?? 0},
          {'key': 'backups', 'label': 'Backups & restored media', 'bytes': values['backups'] ?? 0},
          {'key': 'mediaCache', 'label': 'Attachment cache', 'bytes': values['mediaCache'] ?? 0},
          {'key': 'other', 'label': 'Other app data', 'bytes': values['other'] ?? 0},
        ];
        final appBytes = categoryEntries.fold<int>(
          0,
          (sum, entry) => sum + (entry['bytes'] as int),
        );
        final total = installedBytes + appBytes + temporaryBytes;

        final isReady = snapshot.connectionState == ConnectionState.done && snapshot.hasData;
        final totalFormatted = isReady ? _formatBytes(total) : '...';
        final totalParts = totalFormatted.split(' ');
        final numberText = totalParts.first;
        final unitText = totalParts.length > 1 ? totalParts.last : '';

        final colors = <Color>[
          accentHsl.withHue(accentHsl.hue).withLightness(dark ? 0.72 : 0.58).toColor(),
          accentHsl.withHue((accentHsl.hue + 38) % 360).withLightness(dark ? 0.68 : 0.54).toColor(),
          accentHsl.withHue((accentHsl.hue + 76) % 360).withLightness(dark ? 0.64 : 0.50).toColor(),
          accentHsl.withHue((accentHsl.hue + 114) % 360).withLightness(dark ? 0.70 : 0.56).toColor(),
          accentHsl.withHue((accentHsl.hue + 152) % 360).withLightness(dark ? 0.66 : 0.52).toColor(),
          accentHsl.withHue((accentHsl.hue + 190) % 360).withLightness(dark ? 0.72 : 0.58).toColor(),
          accentHsl.withHue((accentHsl.hue + 228) % 360).withLightness(dark ? 0.64 : 0.50).toColor(),
          accentHsl.withHue((accentHsl.hue + 266) % 360).withLightness(dark ? 0.68 : 0.54).toColor(),
          accentHsl.withHue((accentHsl.hue + 304) % 360).withLightness(dark ? 0.62 : 0.48).toColor(),
          accentHsl.withHue((accentHsl.hue + 332) % 360).withLightness(dark ? 0.74 : 0.60).toColor(),
        ];
        final legendEntries = <Map<String, dynamic>>[
          {'label': 'Installed app (APK)', 'bytes': installedBytes, 'color': colors[0]},
          ...categoryEntries.asMap().entries.map((entry) => {
                'label': entry.value['label'],
                'bytes': entry.value['bytes'],
                'color': colors[entry.key + 1],
              }),
          {'label': 'Temporary files & cache', 'bytes': temporaryBytes, 'color': colors[9]},
        ];
        final segments = legendEntries
            .where((entry) => (entry['bytes'] as int) > 0)
            .toList();

        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: border),
            boxShadow: dark
                ? null
                : [
                    BoxShadow(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.03),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header: USED ON THIS DEVICE & Refresh button
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'USED ON THIS DEVICE',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: Color(0xFFD8D2F2),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              numberText,
                              style: TextStyle(
                                fontSize: 34,
                                fontWeight: FontWeight.w800,
                                color: ink,
                                letterSpacing: -0.8,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              unitText,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: ink.withValues(alpha: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: onRefresh,
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: accentColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // Segmented bar uses the same categories as the detailed legend.
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  height: 8,
                  child: Row(
                    children: [
                      for (var index = 0; index < segments.length; index++) ...[
                        if (index > 0) const SizedBox(width: 2),
                        Expanded(
                          flex: ((segments[index]['bytes'] as int) / (total == 0 ? 1 : total) * 1000)
                              .round().clamp(1, 1000).toInt(),
                          child: ColoredBox(color: segments[index]['color'] as Color),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              for (var index = 0; index < legendEntries.length; index++) ...[
                _storageLegendRow(
                  color: legendEntries[index]['color'] as Color,
                  label: legendEntries[index]['label'] as String,
                  value: isReady ? _formatBytes(legendEntries[index]['bytes'] as int) : '—',
                  ink: ink,
                ),
                if (index != legendEntries.length - 1) const SizedBox(height: 10),
              ],
              const SizedBox(height: 18),

              // Clear Cache Button
              Material(
                color: accentColor,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  onTap: clearingCache ? null : onClearCache,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: accentBorder,
                      ),
                    ),
                    child: Center(
                      child: clearingCache
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation<Color>(buttonInk),
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.cleaning_services_rounded,
                                  color: buttonInk,
                                  size: 18,
                                ),
                                SizedBox(width: 8),
                                Text(
                                  'Clear cache',
                                  style: TextStyle(
                                    color: buttonInk,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14.5,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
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
