import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../../theme/novyn_theme.dart';
import '../../../services/app_update_service.dart';
import '../../../widgets/novyn_brand_mark.dart';

const _installerChannel = MethodChannel('com.example.novyn/apk_installer');


class AboutNovynScreen extends StatefulWidget {
  const AboutNovynScreen({super.key});
  @override
  State<AboutNovynScreen> createState() => _AboutNovynScreenState();
}

class _AboutNovynScreenState extends State<AboutNovynScreen> {
  bool _checking = true, _downloading = false, _installing = false;
  bool _readySheetOpen = false, _readySheetDismissed = false;
  bool _updateAvailableSheetOpen = false;
  StateSetter? _updateSheetSetState;
  String? _status, _downloadedApkPath, _releaseName;
  List<String> _releaseNotes = const [];
  int? _apkSize;
  int _installedBuild = 0, _latestBuild = 0;
  String? _packageVersion;
  DateTime? _installedReleaseDate;
  double _downloadProgress = 0;
  DateTime? _lastProgressAt;
  DateTime? _lastCheckedAt;
  int _lastProgressBytes = 0;
  double _downloadSpeedBytesPerSecond = 0;
  String _appVersion = AppUpdateService.displayVersion;
  final AppUpdateService _updateService = AppUpdateService.instance;

  String _lastCheckedLabel() {
    if (_lastCheckedAt == null) return 'Last checked just now';
    final diff = DateTime.now().difference(_lastCheckedAt!);
    if (diff.inSeconds < 60) return 'Last checked just now';
    if (diff.inMinutes < 60) return 'Last checked ${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Last checked ${diff.inHours}h ago';
    return 'Last checked today';
  }

  bool get _paused => !_ready && !_downloading &&
      (_updateService.isPaused || _updateService.hasPartialDownload);
  bool get _available => _latestBuild > _installedBuild;
  bool get _ready => _downloadedApkPath != null;

  String get _cleanDisplayVersion {
    var v = _appVersion.trim();
    if (v.toLowerCase().startsWith('beta v')) {
      return v;
    }
    if (v.toLowerCase().startsWith('beta')) {
      return v;
    }
    if (v.toLowerCase().startsWith('v')) {
      return 'Beta $v';
    }
    return 'Beta v$v';
  }

  List<String> _displayReleaseNotes() {
    final notes = _releaseNotes
        .map((note) => note.trim())
        .where((note) => note.isNotEmpty)
        .toList(growable: false);
    return notes.isEmpty
        ? <String>['Build $_latestBuild is ready with the latest Novyn improvements.']
        : notes;
  }

  @override
  void initState() {
    super.initState();
    _updateService.addListener(_handleDownloadStateChanged);
    unawaited(_updateService.markUpdateNotificationOpened());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkForUpdates();
    });
  }

  void _handleDownloadStateChanged() {
    if (!mounted) return;
    final now = DateTime.now();
    final bytes = _updateService.downloadedBytes;
    if (_updateService.isDownloading) {
      final previousAt = _lastProgressAt;
      if (previousAt != null) {
        final elapsed = now.difference(previousAt).inMilliseconds / 1000;
        final received = bytes - _lastProgressBytes;
        if (elapsed > 0 && received >= 0) {
          _downloadSpeedBytesPerSecond = received / elapsed;
        }
      }
      _lastProgressAt = now;
      _lastProgressBytes = bytes;
    } else {
      _lastProgressAt = null;
      _lastProgressBytes = bytes;
      _downloadSpeedBytesPerSecond = 0;
    }

    final previousPath = _downloadedApkPath;
    setState(() {
      _downloading = _updateService.isDownloading;
      _downloadProgress = _updateService.downloadProgress;
      _downloadedApkPath = _updateService.downloadedApkPath;
      if (_updateService.downloadError != null) {
        _status = _updateService.downloadError;
      } else if (_downloadedApkPath != null) {
        _status = 'Verified update ready to install.';
      } else if (_downloading) {
        _status = null;
      } else if (_updateService.isPaused) {
        _status = 'Download paused. Your progress is saved.';
      } else {
        _status = null;
      }
    });

    _updateSheetSetState?.call(() {});

    if (_downloadedApkPath != null &&
        previousPath == null &&
        !_updateAvailableSheetOpen &&
        !_readySheetDismissed &&
        !_readySheetOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showUpdateReadySheet();
      });
    }
  }

  Future<void> _checkForUpdates({bool showAvailableSheet = false}) async {
    if (mounted) {
      setState(() {
        _checking = true;
        _status = null;
        _latestBuild = 0;
        _apkSize = null;
        _releaseName = null;
        _releaseNotes = const [];
      });
    }
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _installedBuild = int.tryParse(packageInfo.buildNumber) ?? 0;
          _packageVersion = packageInfo.version;
          _appVersion = AppUpdateService.displayVersion;
        });
      }
      final result = await _updateService.checkForUpdates();
      if (!mounted) return;
      _installedBuild = result.installedBuild;
      _installedReleaseDate = result.installedReleaseDate;
      _appVersion = AppUpdateService.displayVersion;
      final release = result.release;
      if (release != null) {
        _latestBuild = release.build;
        _apkSize = release.size;
        _releaseName = release.name.isNotEmpty ? release.name : 'Build ${release.build}';
        _releaseNotes = release.notes;
      }
      setState(() {
        _lastCheckedAt = DateTime.now();
        _status = result.release != null ? null : result.message;
        _checking = false;
      });
      _handleDownloadStateChanged();
      if (showAvailableSheet &&
          _available &&
          !_ready &&
          !_downloading &&
          !_paused) {
        await _showUpdateAvailableSheet();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _lastCheckedAt = DateTime.now();
          _status = 'Could not verify updates. Check your connection and try again.';
          _checking = false;
        });
      }
    }
  }

  Future<void> _downloadUpdate() async {
    _readySheetDismissed = false;
    await _updateService.downloadUpdate();
  }

  Future<void> _showUpdateAvailableSheet() async {
    if (!mounted || !_available || _updateAvailableSheetOpen) return;
    _updateAvailableSheetOpen = true;
    _readySheetDismissed = true;
    try {
      await showModalBottomSheet<void>(
        context: context, isScrollControlled: true, useSafeArea: false,
        backgroundColor: Colors.transparent, barrierColor: Colors.black54,
        builder: (sheetContext) {
          final theme = Theme.of(sheetContext);
          final colors = theme.colorScheme;
          final primary = colors.primary;
          final muted = colors.onSurfaceVariant;
          final buttonEnd = Color.lerp(primary, Colors.black,
            theme.brightness == Brightness.dark ? .16 : .08)!;
          final sizeMb = ((_apkSize ?? _updateService.expectedBytes) / 1000000).toStringAsFixed(1);
          return StatefulBuilder(
            builder: (context, setSheetState) {
              _updateSheetSetState = setSheetState;
              final downloading = _updateService.isDownloading || _downloading;
              final ready = _downloadedApkPath != null;
              final paused = !ready && !downloading &&
                  (_updateService.isPaused || _updateService.hasPartialDownload);
              final error = _updateService.downloadError ?? _status;
              final title = _installing ? 'Opening installer...' : ready
                  ? 'Update ready to install' : downloading
                  ? 'Downloading update' : paused ? 'Download paused'
                  : 'A new update is available';
              Widget primaryButton({
                required String label,
                required IconData icon,
                required VoidCallback? onTap,
                bool busy = false,
              }) {
                return SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [primary, buttonEnd]),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: primary.withValues(alpha: .20),
                          blurRadius: 14,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: busy ? null : onTap,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (busy)
                              const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            else
                              Icon(icon, color: Colors.white, size: 18),
                            const SizedBox(width: 8),
                            Text(
                              label,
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
                );
              }
              return SafeArea(top: false,
                child: Container(width: double.infinity,
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetContext).size.height * .88),
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
                  decoration: BoxDecoration(color: colors.surface,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                    border: Border.all(color: colors.outlineVariant)),
                  child: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Container(width: 40, height: 4,
                        decoration: BoxDecoration(color: muted.withValues(alpha: .35),
                          borderRadius: BorderRadius.circular(4))),
                      const SizedBox(height: 16),
                      Container(width: 58, height: 58,
                        decoration: BoxDecoration(color: primary.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(19)),
                        child: Icon(ready ? Icons.install_mobile_rounded : Icons.system_update_alt_rounded,
                          color: primary, size: 29)),
                      const SizedBox(height: 12),
                      Text(title, textAlign: TextAlign.center,
                        style: TextStyle(color: colors.onSurface, fontSize: 19,
                          letterSpacing: -.35, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 4),
                      Text("Build $_latestBuild · ARM64 APK${ready || _installing ? '' : ' · $sizeMb MB'}",
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
                      if (downloading || paused) ...[
                        const SizedBox(height: 20),
                        _LiquidDownloadProgress(progress: _updateService.downloadProgress,
                          downloadedBytes: _updateService.downloadedBytes,
                          totalBytes: _apkSize ?? _updateService.expectedBytes,
                          speedBytesPerSecond: _downloadSpeedBytesPerSecond,
                          paused: paused, primary: primary, muted: muted),
                        const SizedBox(height: 18),
                        if (downloading)
                          Row(children: [
                            Expanded(child: OutlinedButton.icon(
                              onPressed: () async { await _pauseUpdate(); if (mounted) setSheetState(() {}); },
                              icon: const Icon(Icons.pause_rounded, size: 17), label: const Text('Pause'))),
                            const SizedBox(width: 10),
                            Expanded(child: OutlinedButton.icon(
                              onPressed: () async { await _cancelUpdate(); if (mounted) setSheetState(() {}); },
                              icon: const Icon(Icons.close_rounded, size: 17), label: const Text('Cancel'))),
                          ])
                        else
                          Row(children: [
                            Expanded(child: primaryButton(label: 'Resume download',
                              icon: Icons.play_arrow_rounded, onTap: () async {
                                await _downloadUpdate(); if (mounted) setSheetState(() {});
                              })),
                            const SizedBox(width: 8),
                            IconButton(tooltip: 'Cancel download',
                              onPressed: () async { await _cancelUpdate(); if (mounted) setSheetState(() {}); },
                              icon: const Icon(Icons.delete_outline_rounded)),
                          ]),
                      ] else if (ready) ...[
                        const SizedBox(height: 16),
                        Container(width: double.infinity, padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(color: colors.primaryContainer.withValues(alpha: .55),
                            borderRadius: BorderRadius.circular(15)),
                          child: Row(children: [
                            Icon(Icons.verified_rounded, color: primary, size: 20),
                            const SizedBox(width: 9),
                            Expanded(child: Text('Download complete · APK verified',
                              style: TextStyle(color: colors.onSurface, fontSize: 13, fontWeight: FontWeight.w700))),
                          ])),
                      ] else ...[
                        const SizedBox(height: 16),
                        Container(width: double.infinity, padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          decoration: BoxDecoration(color: colors.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(16)),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text("WHAT'S INCLUDED", style: TextStyle(color: muted, fontSize: 10.5,
                              fontWeight: FontWeight.w800, letterSpacing: .7)),
                            const SizedBox(height: 9),
                            ..._displayReleaseNotes().asMap().entries.map((entry) => Padding(
                              padding: EdgeInsets.only(top: entry.key == 0 ? 0 : 8),
                              child: _UpdateNote(text: entry.value))),
                          ])),
                      ],
                      if (!downloading && error != null && error.toLowerCase().contains('could not')) ...[
                        const SizedBox(height: 10),
                        Text(error, textAlign: TextAlign.center,
                          style: TextStyle(color: colors.error, fontSize: 12)),
                      ],
                      const SizedBox(height: 16),
                      if (_installing)
                        const Padding(padding: EdgeInsets.symmetric(vertical: 10),
                          child: Text('Please follow the Android installer prompt.'))
                      else if (ready)
                        primaryButton(label: 'Install update', icon: Icons.install_mobile_rounded,
                          onTap: () async { await _installUpdate(); if (mounted) setSheetState(() {}); })
                      else if (!downloading && !paused)
                        primaryButton(label: 'Download update', icon: Icons.download_rounded,
                          onTap: () async { await _downloadUpdate(); if (mounted) setSheetState(() {}); }),
                      const SizedBox(height: 4),
                      TextButton(onPressed: () => Navigator.of(sheetContext).pop(),
                        child: Text(downloading ? 'Continue in background' : 'Later',
                          style: TextStyle(color: muted, fontSize: 14, fontWeight: FontWeight.w700))),
                      if (!downloading && !paused && !ready)
                        Text('You can download it anytime from About Novyn',
                          textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
                    ]),
                  )),
              );
            });
        },
      );
    } finally {
      _updateSheetSetState = null;
      _updateAvailableSheetOpen = false;
    }
  }

  Future<void> _pauseUpdate() async {
    await _updateService.pauseDownload();
  }

  Future<void> _cancelUpdate() async {
    await _updateService.cancelDownload();
  }

  Future<void> _installUpdate() async {
    final path = _downloadedApkPath;
    if (path == null) return;
    setState(() => _installing = true);
    _updateSheetSetState?.call(() {});
    try {
      final allowed = await _installerChannel.invokeMethod<bool>('canInstallPackages') ?? false;
      if (!allowed) {
        await _installerChannel.invokeMethod<void>('openInstallPermissionSettings');
        if (mounted) {
          setState(() => _status = 'Allow Novyn to install updates, then tap Install update again.');
        }
        return;
      }
      await _installerChannel.invokeMethod<void>('installApk', {'path': path});
    } on PlatformException {
      if (mounted) setState(() => _status = 'Could not open Android installer. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _installing = false);
        _updateSheetSetState?.call(() {});
      }
    }
  }

  void _showInstallingSheet() {
    final sizeMb =
        ((_apkSize ?? _updateService.expectedBytes) / 1000000).toStringAsFixed(1);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: false,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (sheetContext) {
        final sheetTheme = Theme.of(sheetContext);
        final sheetColors = sheetTheme.colorScheme;
        final sheetPrimary = sheetColors.primary;
        final muted = sheetColors.onSurfaceVariant;
        return SafeArea(
          top: false,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            decoration: BoxDecoration(
              color: sheetColors.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(color: sheetColors.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: muted.withValues(alpha: .35),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: sheetPrimary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: sheetPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Installing update...',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: sheetColors.onSurface,
                    fontSize: 19,
                    letterSpacing: -.4,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Novyn ${_releaseName ?? 'Beta v1.1'} · $sizeMb MB',
                  style: TextStyle(
                    color: muted,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 20),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    minHeight: 6,
                    backgroundColor: sheetPrimary.withValues(alpha: .14),
                    color: sheetPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Novyn will restart when this finishes',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: muted,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showUpdateReadySheet() async {
    if (!mounted || _readySheetOpen || _downloadedApkPath == null) return;
    _readySheetOpen = true;
    final install = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (sheetContext) {
        final sizeMb =
            ((_apkSize ?? _updateService.expectedBytes) / 1000000).toStringAsFixed(1);
        final theme = Theme.of(sheetContext);
        final colors = theme.colorScheme;
        final primary = colors.primary;
        final muted = colors.onSurfaceVariant;
        final buttonEnd = Color.lerp(
          primary,
          Colors.black,
          theme.brightness == Brightness.dark ? .16 : .08,
        )!;
        return SafeArea(
          top: false,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: muted.withValues(alpha: .35),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(
                    Icons.install_mobile_rounded,
                    color: primary,
                    size: 30,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Update ready to install',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 20,
                    letterSpacing: -.4,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${_releaseName ?? 'New update'} · $sizeMb MB',
                  style: TextStyle(
                    color: muted,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _displayReleaseNotes().asMap().entries.map((entry) {
                      return Padding(
                        padding: EdgeInsets.only(top: entry.key == 0 ? 0 : 7),
                        child: _UpdateNote(text: entry.value),
                      );
                    }).toList(growable: false),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [primary, buttonEnd],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: primary.withValues(alpha: .22),
                          blurRadius: 16,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => Navigator.of(sheetContext).pop(true),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.install_mobile_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Install update',
                              style: TextStyle(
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
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(false),
                  child: Text(
                    'Later',
                    style: TextStyle(
                      color: muted,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Novyn will restart after installing',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 12.5),
                ),
              ],
            ),
          ),
        );
      },
    );
    _readySheetOpen = false;
    _readySheetDismissed = true;
    if (!mounted) return;
    if (install == true) await _installUpdate();
  }

  @override
  void dispose() {
    _updateService.removeListener(_handleDownloadStateChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final pageBg = dark ? NovynTheme.pageBg(context) : const Color(0xFFF7F4FF);
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D35);
    final muted = dark ? const Color(0xFFC4C1DD) : const Color(0xFF77718F);
    final surface = dark ? const Color(0xFF171622) : const Color(0xFFFEFDFF);
    final border = dark ? const Color(0xFF39345F) : const Color(0xFFDED7FF);
    final primary = theme.colorScheme.primary;
    final activeDownload = !_ready && (_downloading || _paused || _updateService.hasPartialDownload);
    final hasError = !_checking && _status != null &&
        !_status!.toLowerCase().contains('up to date');
    final statusTitle = _installing
        ? 'Installing update'
        : _checking
            ? 'Checking for updates'
            : hasError
                ? 'Update check failed'
                : _ready
                    ? 'Update downloaded'
                    : activeDownload
                        ? (_paused ? 'Download paused' : 'Downloading update')
                        : _available
                            ? 'A new update is available'
                            : "You're up to date";
    final statusSubtitle = _installing
        ? "Please don't close Novyn"
        : _checking
            ? 'Looking for the latest version'
            : hasError
                ? _status!
                : activeDownload
                    ? (_paused ? 'Your download is saved' : (_releaseName ?? 'Update in progress'))
                    : _lastCheckedLabel();

    Future<void> Function()? updateAction;
    String updateLabel;
    IconData updateIcon;
    if (_available) {
      updateAction = _checking ? null : _showUpdateAvailableSheet;
      updateLabel = _ready ? 'View' : activeDownload ? 'View' : 'Check';
      updateIcon = Icons.refresh_rounded;
    } else if (activeDownload) {
      updateAction = _showUpdateAvailableSheet;
      updateLabel = 'View';
      updateIcon = Icons.download_rounded;
    } else if (_ready) {
      updateAction = _installing ? null : _installUpdate;
      updateLabel = 'Install';
      updateIcon = Icons.install_mobile_rounded;
    } else {
      updateAction = (_checking || _installing)
          ? null
          : () => _checkForUpdates(showAvailableSheet: true);
      updateLabel = _checking ? 'Checking' : 'Check';
      updateIcon = Icons.refresh_rounded;
    }

    Widget aboutLink({
      required IconData icon,
      required Color tint,
      required String title,
      required VoidCallback onTap,
    }) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: dark ? tint.withValues(alpha: .18) : tint,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(icon,
                    color: dark ? const Color(0xFFEDE9FF) : _aboutTintInk(icon),
                    size: 18),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(title, style: TextStyle(
                    color: ink, fontSize: 14, fontWeight: FontWeight.w600,
                    letterSpacing: -.2)),
                ),
                Icon(Icons.chevron_right_rounded, color: muted, size: 20),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: pageBg,
      body: SafeArea(
        child: Stack(
          children: [
            if (!dark) ...[
              Positioned(
                top: 70, left: 35,
                child: IgnorePointer(child: Container(
                  width: 330, height: 300,
                  decoration: const BoxDecoration(
                    gradient: RadialGradient(colors: [
                      Color(0x665F4BFF), Color(0x00F7F4FF),
                    ]),
                  ),
                )),
              ),
              Positioned(
                top: 245, right: -105,
                child: IgnorePointer(child: Container(
                  width: 280, height: 300,
                  decoration: const BoxDecoration(
                    gradient: RadialGradient(colors: [
                      Color(0x6657D9B8), Color(0x00F7F4FF),
                    ]),
                  ),
                )),
              ),
              Positioned(
                top: 285, left: -120,
                child: IgnorePointer(child: Container(
                  width: 260, height: 260,
                  decoration: const BoxDecoration(
                    gradient: RadialGradient(colors: [
                      Color(0x44E8A9E7), Color(0x00F7F4FF),
                    ]),
                  ),
                )),
              ),
            ],
            ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              children: [
                Row(
                  children: [
                    Material(
                      color: surface.withValues(alpha: .92),
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => Navigator.of(context).maybePop(),
                        child: Container(
                          width: 44, height: 44,
                          decoration: BoxDecoration(shape: BoxShape.circle,
                            border: Border.all(color: border)),
                          child: Icon(Icons.arrow_back_rounded, color: ink, size: 20),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text('About', style: TextStyle(color: ink, fontSize: 20,
                      letterSpacing: -.5, fontWeight: FontWeight.w800)),
                  ],
                ),
                const SizedBox(height: 18),
                Column(
                  children: [
                    Container(
                      width: 92,
                      height: 92,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: primary.withValues(alpha: dark ? .14 : .10),
                        borderRadius: BorderRadius.circular(25),
                        border: Border.all(color: primary.withValues(alpha: .20), width: 1.2),
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: primary,
                          borderRadius: BorderRadius.circular(21),
                          boxShadow: [BoxShadow(
                            color: primary.withValues(alpha: .22),
                            blurRadius: 16, offset: const Offset(0, 5),
                          )],
                        ),
                        child: const NovynBrandMark(size: 58),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text('Novyn', style: TextStyle(
                      color: ink, fontSize: 32, height: 1,
                      fontWeight: FontWeight.w800, letterSpacing: -1.4)),
                    const SizedBox(height: 6),
                    Text('Your space, your people.', style: TextStyle(
                      color: muted, fontSize: 13, fontWeight: FontWeight.w500)),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
                  decoration: BoxDecoration(
                    color: surface.withValues(alpha: .94),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: border),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42, height: 42,
                        decoration: BoxDecoration(
                          color: hasError
                              ? theme.colorScheme.errorContainer
                              : const Color(0xFFD7F5E9),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          _checking ? Icons.sync_rounded :
                          hasError ? Icons.error_outline_rounded :
                          Icons.check_circle_outline_rounded,
                          color: hasError ? theme.colorScheme.error : const Color(0xFF08734E),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(statusTitle, maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: ink, fontSize: 14.2,
                                fontWeight: FontWeight.w700, letterSpacing: -.2)),
                            const SizedBox(height: 3),
                            Text(statusSubtitle, maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: muted, fontSize: 12,
                                height: 1.2, fontWeight: FontWeight.w500)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 40,
                        child: FilledButton.icon(
                          onPressed: updateAction,
                          style: FilledButton.styleFrom(
                            backgroundColor: ink,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: ink.withValues(alpha: .55),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: const StadiumBorder(),
                          ),
                          icon: _checking
                              ? const SizedBox(width: 16, height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                              : Icon(updateIcon, size: 16),
                          label: Text(updateLabel, style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _buildDetailsCard(context, surface, border, ink, muted),
                const SizedBox(height: 14),
                Container(
                  decoration: BoxDecoration(
                    color: surface.withValues(alpha: .96),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      aboutLink(icon: Icons.share_outlined, tint: const Color(0xFFE2D9FF),
                        title: 'Share Novyn', onTap: _shareNovyn),
                      aboutLink(icon: Icons.auto_awesome_rounded, tint: const Color(0xFFFFEAA8),
                        title: "What's new", onTap: _showWhatsNewSheet),
                      aboutLink(icon: Icons.shield_outlined, tint: const Color(0xFFD4F1E5),
                        title: 'Privacy policy',
                        onTap: () => _openLegalLink('https://chat-novyn.web.app/privacy.html')),
                      aboutLink(icon: Icons.description_outlined, tint: const Color(0xFFD7E4FF),
                        title: 'Terms',
                        onTap: () => _openLegalLink('https://chat-novyn.web.app/terms.html')),
                      aboutLink(icon: Icons.help_outline_rounded, tint: const Color(0xFFFFD8E8),
                        title: 'Support',
                        onTap: () => _openLegalLink('https://chat-novyn.web.app/support.html')),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: Column(
                    children: [
                      Text.rich(
                        key: const ValueKey('about-credit-footer'),
                        TextSpan(children: [
                          TextSpan(text: 'Made with ', style: TextStyle(
                            fontFamily: 'PlaywriteFRTrad', fontSize: 13,
                            fontWeight: FontWeight.w500, color: primary)),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: Icon(Icons.favorite_rounded, color: primary, size: 14),
                            ),
                          ),
                          TextSpan(text: ' by Team Novyn', style: TextStyle(
                            fontFamily: 'PlaywriteFRTrad', fontSize: 13,
                            fontWeight: FontWeight.w500, color: primary)),
                        ]),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 6),
                      Text('© 2026 Novyn. All rights reserved.',
                        style: TextStyle(color: muted.withValues(alpha: .8),
                          fontSize: 11.5, fontWeight: FontWeight.w500)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Color _aboutTintInk(IconData icon) {
    if (icon == Icons.shield_outlined) return const Color(0xFF08734E);
    if (icon == Icons.description_outlined) return const Color(0xFF2453A6);
    if (icon == Icons.help_outline_rounded) return const Color(0xFFB42B61);
    if (icon == Icons.auto_awesome_rounded) return const Color(0xFF8A5A00);
    return const Color(0xFF4C3CCB);
  }

  Widget _legalLink(String label, String url) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openLegalLink(url),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  String _installedReleaseDateLabel() {
    final date = _installedReleaseDate?.toLocal();
    if (date == null) return 'Unavailable';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${date.day.toString().padLeft(2, '0')} ${months[date.month - 1]} ${date.year}';
  }

  Widget _buildDetailsCard(BuildContext context, Color surface, Color border, Color ink, Color muted) {
    final build = _installedBuild > 0 ? _installedBuild.toString() : '—';
    final items = <(String, String)>[
      ('VERSION', _cleanDisplayVersion),
      ('BUILD', build),
      ('RELEASED', _installedReleaseDateLabel()),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: surface.withValues(alpha: .96),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Container(width: 1, height: 38,
                color: border.withValues(alpha: .95)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Column(
                  children: [
                    Text(items[i].$1, maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: muted, fontSize: 9.5,
                        fontWeight: FontWeight.w600, letterSpacing: .7)),
                    const SizedBox(height: 4),
                    Text(items[i].$2, maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: ink, fontSize: 12,
                        height: 1.15, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value, Color ink, Color muted) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: muted, fontSize: 13.5, fontWeight: FontWeight.w500)),
          Text(value, style: TextStyle(color: ink, fontSize: 13.5, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  Future<void> _shareNovyn() async {
    const shareText = 'Check out Novyn - Your space, your people! https://chat-novyn.web.app/';
    try {
      await Share.share(shareText);
    } catch (_) {
      await Clipboard.setData(const ClipboardData(text: shareText));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Link copied to clipboard!')),
        );
      }
    }
  }

  void _showWhatsNewSheet() {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final surface = dark ? const Color(0xFF1F1D2C) : Colors.white;
    final ink = dark ? const Color(0xFFF0EFFF) : const Color(0xFF1D1B2B);
    final notes = _displayReleaseNotes();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF39345F) : const Color(0xFFE5DFFF),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.auto_awesome_rounded, color: accent, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Text("What's New in Novyn",
                    style: TextStyle(color: ink, fontSize: 18, fontWeight: FontWeight.w800)),
                ],
              ),
              const SizedBox(height: 16),
              ...notes.map((n) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Icon(Icons.check_circle_rounded, color: accent, size: 16),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(n, style: TextStyle(color: ink, fontSize: 14, height: 1.4, fontWeight: FontWeight.w500)),
                    ),
                  ],
                ),
              )),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openLegalLink(String url) async {
    final uri = Uri.parse(url);
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
    } catch (_) {
      try {
        await launchUrl(uri);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not open link: $url')),
          );
        }
      }
    }
  }

  Widget _updateAction({
    required String label,
    required IconData icon,
    required Color background,
    required Color foreground,
    required Future<void> Function() onTap,
  }) {
    return SizedBox(
      height: 44,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => onTap(),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: foreground, size: 16),
              const SizedBox(width: 7),
              Text(label, style: TextStyle(color: foreground,
                fontSize: 13.5, fontWeight: FontWeight.w800)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _primaryUpdateButton({
    required String label,
    required IconData icon,
    required Future<void> Function()? onTap,
  }) {
    final enabled = onTap != null;
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final buttonColor = enabled
        ? primary
        : Color.lerp(primary, theme.colorScheme.surface, .42)!;
    final buttonEnd = Color.lerp(buttonColor, Colors.black, .12)!;
    return SizedBox(
      height: 54,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [buttonColor, buttonEnd],
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: primary.withValues(alpha: .22),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ]
              : const [],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap == null ? null : () => onTap(),
            borderRadius: BorderRadius.circular(18),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, color: Colors.white.withValues(alpha: enabled ? 1 : .8), size: 19),
              const SizedBox(width: 10),
              Text(label, style: const TextStyle(color: Colors.white,
                fontSize: 14.5, letterSpacing: .1, fontWeight: FontWeight.w800)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _UpdateNote extends StatelessWidget {
  const _UpdateNote({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Icon(Icons.circle, color: Color(0xFF956BFF), size: 6),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: dark ? const Color(0xFFE6E2F5) : const Color(0xFF39364D),
              fontSize: 13.5,
              height: 1.4,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _LiquidDownloadProgress extends StatefulWidget {
  const _LiquidDownloadProgress({
    required this.progress,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.speedBytesPerSecond,
    required this.paused,
    required this.primary,
    required this.muted,
  });
  final double progress;
  final int downloadedBytes;
  final int totalBytes;
  final double speedBytesPerSecond;
  final bool paused;
  final Color primary;
  final Color muted;

  @override
  State<_LiquidDownloadProgress> createState() => _LiquidDownloadProgressState();
}

class _LiquidDownloadProgressState extends State<_LiquidDownloadProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave;
  @override
  void initState() {
    super.initState();
    _wave = AnimationController(vsync: this,
      duration: const Duration(milliseconds: 1700))..repeat();
  }
  @override
  void dispose() { _wave.dispose(); super.dispose(); }

  String _mb(int bytes) => (bytes / 1000000).toStringAsFixed(1);
  String _eta() {
    final remaining = (widget.totalBytes - widget.downloadedBytes)
        .clamp(0, widget.totalBytes);
    if (widget.paused || widget.totalBytes <= 0 ||
        widget.speedBytesPerSecond <= 0) {
      return '0:00';
    }
    final seconds = (remaining / widget.speedBytesPerSecond)
        .ceil().clamp(0, 86400);
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final secs = seconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    }
    return '${(seconds ~/ 60)}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final pct = (widget.progress.clamp(0.0, 1.0) * 100).round();
    final speed = widget.speedBytesPerSecond <= 0
        ? '0 KB/s'
        : widget.speedBytesPerSecond >= 1000000
            ? '${(widget.speedBytesPerSecond / 1000000).toStringAsFixed(1)} MB/s'
            : '${(widget.speedBytesPerSecond / 1000).toStringAsFixed(1)} KB/s';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        AnimatedBuilder(
          animation: _wave,
          builder: (context, child) {
            final phase = _wave.value * 2 * math.pi;
            final progress = widget.progress.clamp(0.0, 1.0).toDouble();
            return SizedBox(
              width: 104,
              height: 104,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(30),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: widget.primary.withValues(alpha: .13)),
                    CustomPaint(painter: _LiquidWavePainter(
                      progress: progress, phase: phase, color: widget.primary)),
                    Center(
                      child: Text('$pct%', style: TextStyle(
                        color: widget.primary, fontSize: 25,
                        fontWeight: FontWeight.w900, letterSpacing: -1)),
                    ),
                    ClipPath(
                      clipper: _LiquidWaveClipper(progress: progress, phase: phase),
                      child: Center(
                        child: Text('$pct%', style: const TextStyle(
                          color: Colors.white, fontSize: 25,
                          fontWeight: FontWeight.w900, letterSpacing: -1)),
                      ),
                    ),
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: widget.primary.withValues(alpha: .24),
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${_mb(widget.downloadedBytes)} of ${_mb(widget.totalBytes)} MB',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: -.2)),
              const SizedBox(height: 8),
              Text(
                widget.paused ? 'Download paused' : '$speed · ${_eta()}',
                textAlign: TextAlign.start,
                style: TextStyle(color: widget.muted, fontSize: 12.5,
                  fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LiquidWavePainter extends CustomPainter {
  const _LiquidWavePainter({required this.progress,required this.phase,
    required this.color});
  final double progress,phase;
  final Color color;
  Path _path(Size size) {
    if(progress>=1) return Path()..addRect(Offset.zero&size);
    final level=size.height*(1-progress);
    final path=Path()..moveTo(0,level);
    for(double x=0;x<=size.width;x+=2){
      final y=level+math.sin((x/size.width*2*math.pi)+phase)*4.5;
      path.lineTo(x,y);
    }
    return path..lineTo(size.width,size.height)
      ..lineTo(0,size.height)..close();
  }
  @override
  void paint(Canvas canvas,Size size){
    if(progress>0) canvas.drawPath(_path(size),Paint()..color=color);
  }
  @override
  bool shouldRepaint(covariant _LiquidWavePainter old)=>old.progress!=progress||
    old.phase!=phase||old.color!=color;
}

class _LiquidWaveClipper extends CustomClipper<Path> {
  const _LiquidWaveClipper({required this.progress,required this.phase});
  final double progress,phase;
  @override
  Path getClip(Size size){
    if(progress<=0) return Path();
    if(progress>=1) return Path()..addRect(Offset.zero&size);
    final level=size.height*(1-progress);
    final path=Path()..moveTo(0,level);
    for(double x=0;x<=size.width;x+=2){
      final y=level+math.sin((x/size.width*2*math.pi)+phase)*4.5;
      path.lineTo(x,y);
    }
    return path..lineTo(size.width,size.height)
      ..lineTo(0,size.height)..close();
  }
  @override
  bool shouldReclip(covariant _LiquidWaveClipper old)=>
    old.progress!=progress||old.phase!=phase;
}
