import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'notification_service.dart';

const String _latestReleaseApi =
    'https://api.github.com/repos/itsSatyam27/novyn-chat/releases/latest';
const String _arm64ApkName = 'Novyn-Android-ARM64.apk';
const String _updateTaskName = 'novyn_periodic_update_check';
const String _lastNotifiedBuildKey = 'novyn_last_notified_update_build';
const String _lastUpdateNotificationAtKey = 'novyn_last_update_notification_at_ms';
const String _handledUpdateBuildKey = 'novyn_handled_update_build';

/// Shows only two concise release-note points, stripping GitHub attribution and links.
List<String> _parseReleaseNotes(String body) {
  return body
      .split('\n')
      .map((line) => line.trim())
      .where((line) =>
          line.startsWith('- ') ||
          line.startsWith('* ') ||
          line.startsWith('• ') ||
          RegExp(r'^\d+\.\s+').hasMatch(line))
      .map((line) => line
          .replaceFirst(RegExp(r'^([-*•]|\d+\.)\s*'), '')
          .replaceFirst(RegExp(r'\s+by\s+@.*', caseSensitive: false), '')
          .replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim())
      .where((line) =>
          line.isNotEmpty &&
          !line.toLowerCase().startsWith('full changelog') &&
          line.toLowerCase() != 'no changes')
      .take(2)
      .toList(growable: false);
}

@pragma('vm:entry-point')
void novynUpdateCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    ui.DartPluginRegistrant.ensureInitialized();
    if (task != _updateTaskName) return true;
    try {
      await AppUpdateService.instance.checkForUpdates(
        notifyIfAvailable: true,
        isBackgroundCheck: true,
      );
      return true;
    } catch (error) {
      debugPrint('[NovynUpdates] Background check failed: ' + error.toString());
      return false;
    }
  });
}

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.build,
    required this.url,
    required this.sha256,
    required this.size,
    this.name = '',
    this.notes = const [],
  });

  final int build;
  final String url;
  final String sha256;
  final int size;
  final String name;
  final List<String> notes;

  String get key => build.toString() + ':' + sha256;
}

class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.installedBuild,
    required this.buildNumber,
    required this.release,
    required this.upToDate,
    this.message,
    this.installedReleaseDate,
  });

  final int installedBuild;
  final String buildNumber;
  final AppUpdateInfo? release;
  final bool upToDate;
  final String? message;
  /// Publication date of the GitHub ARM64 release matching the installed APK build.
  final DateTime? installedReleaseDate;
}

class AppUpdateService extends ChangeNotifier {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();
  static const String displayVersion = 'Beta v1.0';

  static const Duration backgroundCheckFrequency = Duration(hours: 12);

  AppUpdateInfo? _currentRelease;

  /// True while a verified ARM64 build newer than the installed app is available.
  bool get hasAvailableUpdate => _currentRelease != null;

  int? get availableBuild => _currentRelease?.build;

  Future<void>? _downloadFuture;
  String? _activeDownloadKey;
  bool isDownloading = false;
  bool isPaused = false;
  double downloadProgress = 0;
  int downloadedBytes = 0;
  int expectedBytes = 0;
  bool hasPartialDownload = false;
  String? downloadedApkPath;
  String? downloadError;
  bool _pauseRequested = false;
  bool _cancelRequested = false;
  http.Client? _activeDownloadClient;

  static Future<void> initializeBackgroundChecks() async {
    await Workmanager().initialize(
      novynUpdateCallbackDispatcher,
      isInDebugMode: kDebugMode,
    );
    await Workmanager().registerPeriodicTask(
      'novyn-periodic-update-check',
      _updateTaskName,
      frequency: backgroundCheckFrequency,
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }

  Future<AppUpdateCheckResult> checkForUpdates({
    bool notifyIfAvailable = false,
    bool isBackgroundCheck = false,
  }) async {
    final installedInfo = await PackageInfo.fromPlatform();
    final installedBuild = int.tryParse(installedInfo.buildNumber) ?? 0;

    // The /releases/latest endpoint returns one stable release. Avoid fetching
    // and scanning up to 100 historical releases every time About Novyn opens.
    final response = await http
        .get(
          Uri.parse(_latestReleaseApi),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'Novyn-Android-Updater',
          },
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 404) {
      if (_currentRelease != null) {
        _currentRelease = null;
        notifyListeners();
      }
      return AppUpdateCheckResult(
        installedBuild: installedBuild,
        buildNumber: installedInfo.buildNumber,
        release: null,
        upToDate: false,
        message: 'No public Android release is available yet.',
      );
    }
    if (response.statusCode != 200) {
      throw FormatException(
        'GitHub release lookup failed (HTTP ${response.statusCode}).',
      );
    }

    final dynamic decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw const FormatException(
        'The update service returned invalid release metadata.',
      );
    }
    final releaseJson = Map<String, dynamic>.from(decoded);
    if (releaseJson['draft'] == true || releaseJson['prerelease'] == true) {
      throw const FormatException(
        'The latest public release is not a stable Android release.',
      );
    }

    final tag = (releaseJson['tag_name'] ?? '').toString();
    final tagMatch =
        RegExp(r'^novyn-arm64-build-(\d+)(?:-\d+)*
    final selectedBuild =
        int.tryParse(tagMatch?.group(1) ?? '') ?? -1;
    if (selectedBuild < 0) {
      throw const FormatException(
        'The latest release does not contain a valid ARM64 build tag.',
      );
    }

    final assets = releaseJson['assets'];
    if (assets is! List) {
      throw const FormatException(
        'The latest release has no valid asset list.',
      );
    }
    Map<String, dynamic>? selectedAsset;
    for (final item in assets) {
      if (item is Map && item['name'] == _arm64ApkName) {
        selectedAsset = Map<String, dynamic>.from(item);
        break;
      }
    }
    if (selectedAsset == null) {
      throw const FormatException(
        'The latest release is missing the ARM64 APK.',
      );
    }

    final publishedAt = DateTime.tryParse(
      (releaseJson['published_at'] ?? '').toString(),
    );
    final installedReleaseDate =
        selectedBuild == installedBuild ? publishedAt : null;

    final url = Uri.tryParse(
      (selectedAsset['browser_download_url'] ?? '').toString(),
    );
    final digest = (selectedAsset['digest'] ?? '').toString();
    final size = int.tryParse((selectedAsset['size'] ?? '').toString());
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !url.path.contains('/itsSatyam27/novyn-chat/releases/download/') ||
        !url.path.endsWith('/' + _arm64ApkName) ||
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest) ||
        size == null ||
        size < 10 * 1024 * 1024 ||
        size > 100 * 1024 * 1024) {
      throw const FormatException('ARM64 APK metadata failed validation.');
    }

    if (selectedBuild <= installedBuild) {
      if (_currentRelease != null) {
        _currentRelease = null;
        notifyListeners();
      }
      return AppUpdateCheckResult(
        installedBuild: installedBuild,
        buildNumber: installedInfo.buildNumber,
        release: null,
        upToDate: true,
        message: 'You are up to date. Novyn is running the latest ARM64 release.',
        installedReleaseDate: installedReleaseDate,
      );
    }

    final release = AppUpdateInfo(
      build: selectedBuild,
      url: url.toString(),
      sha256: digest.substring(7).toLowerCase(),
      size: size,
      name: (releaseJson['name'] ?? '').toString().trim(),
      notes: _parseReleaseNotes((releaseJson['body'] ?? '').toString()),
    );
    await prepareForUpdate(release);
    if (notifyIfAvailable) {
      await _notifyIfNewBuild(release, isBackgroundCheck: isBackgroundCheck);
    }
    return AppUpdateCheckResult(
      installedBuild: installedBuild,
      buildNumber: installedInfo.buildNumber,
      release: release,
      upToDate: false,
      message: 'A new ARM64 update is available.',
      installedReleaseDate: installedReleaseDate,
    );
  }

  static const Duration updateReminderInterval = Duration(hours: 24);

  Future<void> _notifyIfNewBuild(AppUpdateInfo release, {required bool isBackgroundCheck}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final lastNotifiedBuild = prefs.getInt(_lastNotifiedBuildKey) ?? 0;
    final handledBuild = prefs.getInt(_handledUpdateBuildKey) ?? 0;
    if (handledBuild >= release.build) return;

    final now = DateTime.now();
    final lastNotificationAtMs = prefs.getInt(_lastUpdateNotificationAtKey);
    final isNewBuild = release.build > lastNotifiedBuild;
    if (!isNewBuild) {
      // Older app installs may already have the old one-shot marker but no
      // timestamp. Start the reminder clock now instead of notifying twice.
      if (lastNotificationAtMs == null) {
        await prefs.setInt(_lastUpdateNotificationAtKey, now.millisecondsSinceEpoch);
        return;
      }
      final elapsed = now.difference(
        DateTime.fromMillisecondsSinceEpoch(lastNotificationAtMs),
      );
      if (elapsed < updateReminderInterval) return;
    }

    try {
      // Foreground checks and WorkManager use the same notification channel,
      // build marker and tap payload as incoming FCM update alerts.
      await NotificationService.showAppUpdateAvailable(
        buildNumber: release.build,
        allowRepeat: true,
      );
      // Store only after the notification API succeeds. The same notification
      // ID is reused, so a dismissed alert can be shown again after 24 hours.
      await prefs.setInt(_lastNotifiedBuildKey, release.build);
      await prefs.setInt(_lastUpdateNotificationAtKey, now.millisecondsSinceEpoch);
    } catch (error) {
      debugPrint('[NovynUpdates] Could not show update notification: ' + error.toString());
    }
  }

  /// Called when the user taps the update alert. This acknowledges the
  /// current build so periodic checks do not keep reminding them about it.
  Future<void> markUpdateNotificationOpened() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final build = _currentRelease?.build ??
        prefs.getInt(_lastNotifiedBuildKey) ??
        0;
    if (build > 0) {
      await prefs.setInt(_handledUpdateBuildKey, build);
    }
  }


  Future<void> _showBackgroundUpdateNotification() async {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    final android = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        'novyn_app_updates',
        'App updates',
        description: 'Notifications when a new Novyn version is available',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      ),
    );
    await plugin.show(
      781205,
      'A new Novyn version is available',
      'Tap to open About Novyn and check for updates.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_app_updates',
          'App updates',
          channelDescription: 'Notifications when a new Novyn version is available',
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: 'app_update',
    );
  }

  Future<void> prepareForUpdate(AppUpdateInfo release) async {
    final runningDownload = _downloadFuture;
    if (runningDownload != null && _activeDownloadKey != release.key) {
      await runningDownload;
    }
    _currentRelease = release;
    final key = release.key;
    if (_activeDownloadKey == key &&
        (isDownloading || downloadedApkPath != null || hasPartialDownload)) {
      notifyListeners();
      return;
    }

    _activeDownloadKey = key;
    isDownloading = false;
    isPaused = false;
    _pauseRequested = false;
    _cancelRequested = false;
    downloadProgress = 0;
    downloadedBytes = 0;
    expectedBytes = release.size;
    hasPartialDownload = false;
    downloadedApkPath = null;
    downloadError = null;

    final directory = await getApplicationSupportDirectory();
    final completeFile = _completeFile(directory.path, release);
    final partialFile = _partialFile(directory.path, release);

    if (await completeFile.exists()) {
      final length = await completeFile.length();
      if (length == release.size) {
        final digest = await sha256.bind(completeFile.openRead()).first;
        if (digest.toString() == release.sha256) {
          downloadedApkPath = completeFile.path;
          downloadedBytes = length;
          downloadProgress = 1;
          isPaused = false;
          notifyListeners();
          return;
        }
      }
      await completeFile.delete();
    }

    if (await partialFile.exists()) {
      final length = await partialFile.length();
      if (length > release.size) {
        await partialFile.delete();
      } else if (length > 0) {
        downloadedBytes = length;
        downloadProgress = length / release.size;
        hasPartialDownload = true;
        isPaused = true;
      }
    }
    notifyListeners();
  }

  Future<void> downloadUpdate() async {
    final release = _currentRelease;
    if (release == null || downloadedApkPath != null) return;
    final running = _downloadFuture;
    if (running != null) {
      await running;
      return;
    }

    isPaused = false;
    _pauseRequested = false;
    _cancelRequested = false;
    final task = _performDownload(release);
    _downloadFuture = task;
    try {
      await task;
    } finally {
      if (identical(_downloadFuture, task)) {
        _downloadFuture = null;
      }
    }
  }

  /// Stops the active HTTP stream while keeping the partial APK for resume.
  Future<void> pauseDownload() async {
    if (!isDownloading) {
      if (hasPartialDownload) {
        isPaused = true;
        notifyListeners();
      }
      return;
    }
    _pauseRequested = true;
    isPaused = true;
    _activeDownloadClient?.close();
    notifyListeners();
    final running = _downloadFuture;
    if (running != null) await running;
  }

  /// Cancels the current download and removes its partial APK.
  Future<void> cancelDownload() async {
    _cancelRequested = true;
    _pauseRequested = false;
    _activeDownloadClient?.close();
    final running = _downloadFuture;
    if (running != null) await running;

    final release = _currentRelease;
    if (release != null) {
      final directory = await getApplicationSupportDirectory();
      final partial = _partialFile(directory.path, release);
      if (await partial.exists()) await partial.delete();
    }
    final completedPath = downloadedApkPath;
    if (completedPath != null) {
      final completedFile = File(completedPath);
      if (await completedFile.exists()) await completedFile.delete();
    }

    isDownloading = false;
    isPaused = false;
    downloadProgress = 0;
    downloadedBytes = 0;
    hasPartialDownload = false;
    downloadedApkPath = null;
    downloadError = null;
    _pauseRequested = false;
    _cancelRequested = false;
    notifyListeners();
  }

  Future<void> _performDownload(AppUpdateInfo release) async {
    isDownloading = true;
    downloadError = null;
    expectedBytes = release.size;
    notifyListeners();

    final client = http.Client();
    _activeDownloadClient = client;
    File? partialFile;

    try {
      final directory = await getApplicationSupportDirectory();
      final partial = _partialFile(directory.path, release);
      final complete = _completeFile(directory.path, release);
      partialFile = partial;

      var offset = await partial.exists() ? await partial.length() : 0;
      if (offset > release.size) {
        await partial.delete();
        offset = 0;
      }

      final notificationStopwatch = Stopwatch()..start();
      var lastNotificationAt = Duration.zero;
      var lastNotificationPercent = -1;

      Future<void> publishProgress(int bytes, {bool force = false}) async {
        final elapsed = notificationStopwatch.elapsed;
        final percent = ((bytes / release.size) * 100).round().clamp(0, 100);
        final sinceLast = elapsed - lastNotificationAt;
        if (!force &&
            ((percent == lastNotificationPercent &&
                    sinceLast < const Duration(seconds: 1)) ||
                sinceLast < const Duration(milliseconds: 750))) {
          return;
        }
        final elapsedSeconds = elapsed.inMicroseconds / 1000000;
        final speed = elapsedSeconds > 0
            ? ((bytes - offset).clamp(0, release.size) / elapsedSeconds).toDouble()
            : 0.0;
        // Reserve the notification slot before scheduling the platform call.
        // Never await notification rendering from the HTTP stream loop: on some
        // Android devices that platform-channel round trip throttles APK reads.
        lastNotificationAt = elapsed;
        lastNotificationPercent = percent;
        unawaited(() async {
          try {
            await NotificationService.showUpdateDownloadProgress(
              downloadedBytes: bytes,
              totalBytes: release.size,
              speedBytesPerSecond: speed,
            );
          } catch (notificationError) {
            debugPrint('[NovynUpdates] Progress notification failed: ' +
                notificationError.toString());
          }
        }());
      }

      await publishProgress(offset, force: true);

      if (offset == release.size) {
        await _verifyAndFinalize(partial, complete, release);
        return;
      }

      final request = http.Request('GET', Uri.parse(release.url));
      if (offset > 0) {
        request.headers['Range'] = 'bytes=' + offset.toString() + '-';
      }
      final response = await client.send(request).timeout(
        const Duration(seconds: 30),
      );

      if (offset > 0 && response.statusCode == 206) {
        final contentRange = response.headers['content-range'] ?? '';
        final rangeMatch = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
            .firstMatch(contentRange);
        if (rangeMatch == null ||
            int.parse(rangeMatch.group(1)!) != offset ||
            int.parse(rangeMatch.group(3)!) != release.size) {
          throw const FormatException('The server returned an invalid resume range.');
        }
      } else if (response.statusCode == 200) {
        // Some CDNs ignore Range. Start clean rather than appending the full
        // file to an existing partial APK.
        offset = 0;
        await partial.writeAsBytes(const <int>[], flush: true);
      } else {
        throw FormatException(
          'APK download returned HTTP ' + response.statusCode.toString() + '.',
        );
      }

      final sink = await partial.open(
        mode: offset > 0 ? FileMode.append : FileMode.write,
      );
      var received = offset;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 60),
        )) {
          await sink.writeFrom(chunk);
          received += chunk.length;
          downloadedBytes = received;
          downloadProgress = (received / release.size).clamp(0.0, 1.0).toDouble();
          hasPartialDownload = received > 0;
          notifyListeners();
          await publishProgress(received);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      if (_cancelRequested || _pauseRequested) {
        if (_cancelRequested) {
          if (await partial.exists()) await partial.delete();
          downloadedBytes = 0;
          downloadProgress = 0;
          hasPartialDownload = false;
          isPaused = false;
          downloadError = null;
        } else {
          downloadedBytes = await partial.exists() ? await partial.length() : 0;
          downloadProgress = release.size == 0
              ? 0.0
              : (downloadedBytes / release.size).clamp(0.0, 1.0).toDouble();
          hasPartialDownload = downloadedBytes > 0;
          isPaused = true;
          downloadError = null;
        }
        return;
      }

      await _verifyAndFinalize(partial, complete, release);
    } catch (error) {
      final partial = partialFile;
      final length = partial != null && await partial.exists() ? await partial.length() : 0;
      if (_cancelRequested) {
        if (partial != null && await partial.exists()) await partial.delete();
        downloadedBytes = 0;
        downloadProgress = 0;
        hasPartialDownload = false;
        isPaused = false;
        downloadError = null;
      } else if (_pauseRequested) {
        downloadedBytes = length;
        downloadProgress = release.size == 0
            ? 0.0
            : (length / release.size).clamp(0.0, 1.0).toDouble();
        hasPartialDownload = length > 0;
        isPaused = true;
        downloadError = null;
      } else {
        downloadedBytes = length;
        downloadProgress = release.size == 0
            ? 0.0
            : (length / release.size).clamp(0.0, 1.0).toDouble();
        hasPartialDownload = length > 0;
        isPaused = false;
        downloadError = length > 0
            ? 'Download paused. Your progress is saved; tap Resume download to continue.'
            : 'Download failed. Check your connection and try again.';
        debugPrint('[NovynUpdates] Download error: ' + error.toString());
      }
    } finally {
      client.close();
      _activeDownloadClient = null;
      isDownloading = false;
      final wasCancelled = _cancelRequested;
      try {
        if (!wasCancelled && downloadedApkPath != null) {
          await NotificationService.showUpdateDownloadComplete();
        } else if (!wasCancelled && (hasPartialDownload || downloadError != null)) {
          await NotificationService.showUpdateDownloadPaused(
            downloadedBytes: downloadedBytes,
            totalBytes: release.size,
            message: downloadError ??
                'Your progress is saved. Tap Resume download in About Novyn.',
          );
        }
      } catch (notificationError) {
        debugPrint('[NovynUpdates] Final download notification failed: ' +
            notificationError.toString());
      }
      if (_pauseRequested) isPaused = true;
      _pauseRequested = false;
      _cancelRequested = false;
      notifyListeners();
    }
  }

  Future<void> _verifyAndFinalize(
    File partialFile,
    File completeFile,
    AppUpdateInfo release,
  ) async {
    final length = await partialFile.length();
    if (length != release.size) {
      downloadedBytes = length;
      downloadProgress = (length / release.size).clamp(0.0, 1.0).toDouble();
      hasPartialDownload = length > 0;
      downloadError =
          'Download paused. Your progress is saved; tap Resume download to continue.';
      return;
    }

    final digest = await sha256.bind(partialFile.openRead()).first;
    if (digest.toString() != release.sha256) {
      await partialFile.delete();
      downloadedBytes = 0;
      downloadProgress = 0;
      hasPartialDownload = false;
      downloadError = 'APK checksum verification failed. Please download it again.';
      return;
    }

    if (await completeFile.exists()) {
      await completeFile.delete();
    }
    final savedFile = await partialFile.rename(completeFile.path);
    downloadedApkPath = savedFile.path;
    downloadedBytes = release.size;
    downloadProgress = 1;
    hasPartialDownload = false;
    isPaused = false;
    _pauseRequested = false;
    downloadError = null;
  }

  File _partialFile(String directory, AppUpdateInfo release) {
    return File(
      directory +
          '/novyn-arm64-' +
          release.build.toString() +
          '-' +
          release.sha256.substring(0, 12) +
          '.apk.part',
    );
  }

  File _completeFile(String directory, AppUpdateInfo release) {
    // MainActivity's installer accepts this exact verified APK filename.
    return File(directory + '/' + _arm64ApkName);
  }
}
).firstMatch(tag);
    final selectedBuild =
        int.tryParse(tagMatch?.group(1) ?? '') ?? -1;
    if (selectedBuild < 0) {
      throw const FormatException(
        'The latest release does not contain a valid ARM64 build tag.',
      );
    }

    final assets = releaseJson['assets'];
    if (assets is! List) {
      throw const FormatException(
        'The latest release has no valid asset list.',
      );
    }
    Map<String, dynamic>? selectedAsset;
    for (final item in assets) {
      if (item is Map && item['name'] == _arm64ApkName) {
        selectedAsset = Map<String, dynamic>.from(item);
        break;
      }
    }
    if (selectedAsset == null) {
      throw const FormatException(
        'The latest release is missing the ARM64 APK.',
      );
    }

    final publishedAt = DateTime.tryParse(
      (releaseJson['published_at'] ?? '').toString(),
    );
    final installedReleaseDate =
        selectedBuild == installedBuild ? publishedAt : null;

    final url = Uri.tryParse(
      (selectedAsset['browser_download_url'] ?? '').toString(),
    );
    final digest = (selectedAsset['digest'] ?? '').toString();
    final size = int.tryParse((selectedAsset['size'] ?? '').toString());
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !url.path.contains('/itsSatyam27/novyn-chat/releases/download/') ||
        !url.path.endsWith('/' + _arm64ApkName) ||
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest) ||
        size == null ||
        size < 10 * 1024 * 1024 ||
        size > 100 * 1024 * 1024) {
      throw const FormatException('ARM64 APK metadata failed validation.');
    }

    if (selectedBuild <= installedBuild) {
      if (_currentRelease != null) {
        _currentRelease = null;
        notifyListeners();
      }
      return AppUpdateCheckResult(
        installedBuild: installedBuild,
        buildNumber: installedInfo.buildNumber,
        release: null,
        upToDate: true,
        message: 'You are up to date. Novyn is running the latest ARM64 release.',
        installedReleaseDate: installedReleaseDate,
      );
    }

    final release = AppUpdateInfo(
      build: selectedBuild,
      url: url.toString(),
      sha256: digest.substring(7).toLowerCase(),
      size: size,
      name: (releaseJson['name'] ?? '').toString().trim(),
      notes: _parseReleaseNotes((releaseJson['body'] ?? '').toString()),
    );
    await prepareForUpdate(release);
    if (notifyIfAvailable) {
      await _notifyIfNewBuild(release, isBackgroundCheck: isBackgroundCheck);
    }
    return AppUpdateCheckResult(
      installedBuild: installedBuild,
      buildNumber: installedInfo.buildNumber,
      release: release,
      upToDate: false,
      message: 'A new ARM64 update is available.',
      installedReleaseDate: installedReleaseDate,
    );
  }

  static const Duration updateReminderInterval = Duration(hours: 24);

  Future<void> _notifyIfNewBuild(AppUpdateInfo release, {required bool isBackgroundCheck}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final lastNotifiedBuild = prefs.getInt(_lastNotifiedBuildKey) ?? 0;
    final handledBuild = prefs.getInt(_handledUpdateBuildKey) ?? 0;
    if (handledBuild >= release.build) return;

    final now = DateTime.now();
    final lastNotificationAtMs = prefs.getInt(_lastUpdateNotificationAtKey);
    final isNewBuild = release.build > lastNotifiedBuild;
    if (!isNewBuild) {
      // Older app installs may already have the old one-shot marker but no
      // timestamp. Start the reminder clock now instead of notifying twice.
      if (lastNotificationAtMs == null) {
        await prefs.setInt(_lastUpdateNotificationAtKey, now.millisecondsSinceEpoch);
        return;
      }
      final elapsed = now.difference(
        DateTime.fromMillisecondsSinceEpoch(lastNotificationAtMs),
      );
      if (elapsed < updateReminderInterval) return;
    }

    try {
      // Foreground checks and WorkManager use the same notification channel,
      // build marker and tap payload as incoming FCM update alerts.
      await NotificationService.showAppUpdateAvailable(
        buildNumber: release.build,
        allowRepeat: true,
      );
      // Store only after the notification API succeeds. The same notification
      // ID is reused, so a dismissed alert can be shown again after 24 hours.
      await prefs.setInt(_lastNotifiedBuildKey, release.build);
      await prefs.setInt(_lastUpdateNotificationAtKey, now.millisecondsSinceEpoch);
    } catch (error) {
      debugPrint('[NovynUpdates] Could not show update notification: ' + error.toString());
    }
  }

  /// Called when the user taps the update alert. This acknowledges the
  /// current build so periodic checks do not keep reminding them about it.
  Future<void> markUpdateNotificationOpened() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final build = _currentRelease?.build ??
        prefs.getInt(_lastNotifiedBuildKey) ??
        0;
    if (build > 0) {
      await prefs.setInt(_handledUpdateBuildKey, build);
    }
  }


  Future<void> _showBackgroundUpdateNotification() async {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    final android = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        'novyn_app_updates',
        'App updates',
        description: 'Notifications when a new Novyn version is available',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      ),
    );
    await plugin.show(
      781205,
      'A new Novyn version is available',
      'Tap to open About Novyn and check for updates.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_app_updates',
          'App updates',
          channelDescription: 'Notifications when a new Novyn version is available',
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: 'app_update',
    );
  }

  Future<void> prepareForUpdate(AppUpdateInfo release) async {
    final runningDownload = _downloadFuture;
    if (runningDownload != null && _activeDownloadKey != release.key) {
      await runningDownload;
    }
    _currentRelease = release;
    final key = release.key;
    if (_activeDownloadKey == key &&
        (isDownloading || downloadedApkPath != null || hasPartialDownload)) {
      notifyListeners();
      return;
    }

    _activeDownloadKey = key;
    isDownloading = false;
    isPaused = false;
    _pauseRequested = false;
    _cancelRequested = false;
    downloadProgress = 0;
    downloadedBytes = 0;
    expectedBytes = release.size;
    hasPartialDownload = false;
    downloadedApkPath = null;
    downloadError = null;

    final directory = await getApplicationSupportDirectory();
    final completeFile = _completeFile(directory.path, release);
    final partialFile = _partialFile(directory.path, release);

    if (await completeFile.exists()) {
      final length = await completeFile.length();
      if (length == release.size) {
        final digest = await sha256.bind(completeFile.openRead()).first;
        if (digest.toString() == release.sha256) {
          downloadedApkPath = completeFile.path;
          downloadedBytes = length;
          downloadProgress = 1;
          isPaused = false;
          notifyListeners();
          return;
        }
      }
      await completeFile.delete();
    }

    if (await partialFile.exists()) {
      final length = await partialFile.length();
      if (length > release.size) {
        await partialFile.delete();
      } else if (length > 0) {
        downloadedBytes = length;
        downloadProgress = length / release.size;
        hasPartialDownload = true;
        isPaused = true;
      }
    }
    notifyListeners();
  }

  Future<void> downloadUpdate() async {
    final release = _currentRelease;
    if (release == null || downloadedApkPath != null) return;
    final running = _downloadFuture;
    if (running != null) {
      await running;
      return;
    }

    isPaused = false;
    _pauseRequested = false;
    _cancelRequested = false;
    final task = _performDownload(release);
    _downloadFuture = task;
    try {
      await task;
    } finally {
      if (identical(_downloadFuture, task)) {
        _downloadFuture = null;
      }
    }
  }

  /// Stops the active HTTP stream while keeping the partial APK for resume.
  Future<void> pauseDownload() async {
    if (!isDownloading) {
      if (hasPartialDownload) {
        isPaused = true;
        notifyListeners();
      }
      return;
    }
    _pauseRequested = true;
    isPaused = true;
    _activeDownloadClient?.close();
    notifyListeners();
    final running = _downloadFuture;
    if (running != null) await running;
  }

  /// Cancels the current download and removes its partial APK.
  Future<void> cancelDownload() async {
    _cancelRequested = true;
    _pauseRequested = false;
    _activeDownloadClient?.close();
    final running = _downloadFuture;
    if (running != null) await running;

    final release = _currentRelease;
    if (release != null) {
      final directory = await getApplicationSupportDirectory();
      final partial = _partialFile(directory.path, release);
      if (await partial.exists()) await partial.delete();
    }
    final completedPath = downloadedApkPath;
    if (completedPath != null) {
      final completedFile = File(completedPath);
      if (await completedFile.exists()) await completedFile.delete();
    }

    isDownloading = false;
    isPaused = false;
    downloadProgress = 0;
    downloadedBytes = 0;
    hasPartialDownload = false;
    downloadedApkPath = null;
    downloadError = null;
    _pauseRequested = false;
    _cancelRequested = false;
    notifyListeners();
  }

  Future<void> _performDownload(AppUpdateInfo release) async {
    isDownloading = true;
    downloadError = null;
    expectedBytes = release.size;
    notifyListeners();

    final client = http.Client();
    _activeDownloadClient = client;
    File? partialFile;

    try {
      final directory = await getApplicationSupportDirectory();
      final partial = _partialFile(directory.path, release);
      final complete = _completeFile(directory.path, release);
      partialFile = partial;

      var offset = await partial.exists() ? await partial.length() : 0;
      if (offset > release.size) {
        await partial.delete();
        offset = 0;
      }

      final notificationStopwatch = Stopwatch()..start();
      var lastNotificationAt = Duration.zero;
      var lastNotificationPercent = -1;

      Future<void> publishProgress(int bytes, {bool force = false}) async {
        final elapsed = notificationStopwatch.elapsed;
        final percent = ((bytes / release.size) * 100).round().clamp(0, 100);
        final sinceLast = elapsed - lastNotificationAt;
        if (!force &&
            ((percent == lastNotificationPercent &&
                    sinceLast < const Duration(seconds: 1)) ||
                sinceLast < const Duration(milliseconds: 750))) {
          return;
        }
        final elapsedSeconds = elapsed.inMicroseconds / 1000000;
        final speed = elapsedSeconds > 0
            ? ((bytes - offset).clamp(0, release.size) / elapsedSeconds).toDouble()
            : 0.0;
        // Reserve the notification slot before scheduling the platform call.
        // Never await notification rendering from the HTTP stream loop: on some
        // Android devices that platform-channel round trip throttles APK reads.
        lastNotificationAt = elapsed;
        lastNotificationPercent = percent;
        unawaited(() async {
          try {
            await NotificationService.showUpdateDownloadProgress(
              downloadedBytes: bytes,
              totalBytes: release.size,
              speedBytesPerSecond: speed,
            );
          } catch (notificationError) {
            debugPrint('[NovynUpdates] Progress notification failed: ' +
                notificationError.toString());
          }
        }());
      }

      await publishProgress(offset, force: true);

      if (offset == release.size) {
        await _verifyAndFinalize(partial, complete, release);
        return;
      }

      final request = http.Request('GET', Uri.parse(release.url));
      if (offset > 0) {
        request.headers['Range'] = 'bytes=' + offset.toString() + '-';
      }
      final response = await client.send(request).timeout(
        const Duration(seconds: 30),
      );

      if (offset > 0 && response.statusCode == 206) {
        final contentRange = response.headers['content-range'] ?? '';
        final rangeMatch = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
            .firstMatch(contentRange);
        if (rangeMatch == null ||
            int.parse(rangeMatch.group(1)!) != offset ||
            int.parse(rangeMatch.group(3)!) != release.size) {
          throw const FormatException('The server returned an invalid resume range.');
        }
      } else if (response.statusCode == 200) {
        // Some CDNs ignore Range. Start clean rather than appending the full
        // file to an existing partial APK.
        offset = 0;
        await partial.writeAsBytes(const <int>[], flush: true);
      } else {
        throw FormatException(
          'APK download returned HTTP ' + response.statusCode.toString() + '.',
        );
      }

      final sink = await partial.open(
        mode: offset > 0 ? FileMode.append : FileMode.write,
      );
      var received = offset;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 60),
        )) {
          await sink.writeFrom(chunk);
          received += chunk.length;
          downloadedBytes = received;
          downloadProgress = (received / release.size).clamp(0.0, 1.0).toDouble();
          hasPartialDownload = received > 0;
          notifyListeners();
          await publishProgress(received);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      if (_cancelRequested || _pauseRequested) {
        if (_cancelRequested) {
          if (await partial.exists()) await partial.delete();
          downloadedBytes = 0;
          downloadProgress = 0;
          hasPartialDownload = false;
          isPaused = false;
          downloadError = null;
        } else {
          downloadedBytes = await partial.exists() ? await partial.length() : 0;
          downloadProgress = release.size == 0
              ? 0.0
              : (downloadedBytes / release.size).clamp(0.0, 1.0).toDouble();
          hasPartialDownload = downloadedBytes > 0;
          isPaused = true;
          downloadError = null;
        }
        return;
      }

      await _verifyAndFinalize(partial, complete, release);
    } catch (error) {
      final partial = partialFile;
      final length = partial != null && await partial.exists() ? await partial.length() : 0;
      if (_cancelRequested) {
        if (partial != null && await partial.exists()) await partial.delete();
        downloadedBytes = 0;
        downloadProgress = 0;
        hasPartialDownload = false;
        isPaused = false;
        downloadError = null;
      } else if (_pauseRequested) {
        downloadedBytes = length;
        downloadProgress = release.size == 0
            ? 0.0
            : (length / release.size).clamp(0.0, 1.0).toDouble();
        hasPartialDownload = length > 0;
        isPaused = true;
        downloadError = null;
      } else {
        downloadedBytes = length;
        downloadProgress = release.size == 0
            ? 0.0
            : (length / release.size).clamp(0.0, 1.0).toDouble();
        hasPartialDownload = length > 0;
        isPaused = false;
        downloadError = length > 0
            ? 'Download paused. Your progress is saved; tap Resume download to continue.'
            : 'Download failed. Check your connection and try again.';
        debugPrint('[NovynUpdates] Download error: ' + error.toString());
      }
    } finally {
      client.close();
      _activeDownloadClient = null;
      isDownloading = false;
      final wasCancelled = _cancelRequested;
      try {
        if (!wasCancelled && downloadedApkPath != null) {
          await NotificationService.showUpdateDownloadComplete();
        } else if (!wasCancelled && (hasPartialDownload || downloadError != null)) {
          await NotificationService.showUpdateDownloadPaused(
            downloadedBytes: downloadedBytes,
            totalBytes: release.size,
            message: downloadError ??
                'Your progress is saved. Tap Resume download in About Novyn.',
          );
        }
      } catch (notificationError) {
        debugPrint('[NovynUpdates] Final download notification failed: ' +
            notificationError.toString());
      }
      if (_pauseRequested) isPaused = true;
      _pauseRequested = false;
      _cancelRequested = false;
      notifyListeners();
    }
  }

  Future<void> _verifyAndFinalize(
    File partialFile,
    File completeFile,
    AppUpdateInfo release,
  ) async {
    final length = await partialFile.length();
    if (length != release.size) {
      downloadedBytes = length;
      downloadProgress = (length / release.size).clamp(0.0, 1.0).toDouble();
      hasPartialDownload = length > 0;
      downloadError =
          'Download paused. Your progress is saved; tap Resume download to continue.';
      return;
    }

    final digest = await sha256.bind(partialFile.openRead()).first;
    if (digest.toString() != release.sha256) {
      await partialFile.delete();
      downloadedBytes = 0;
      downloadProgress = 0;
      hasPartialDownload = false;
      downloadError = 'APK checksum verification failed. Please download it again.';
      return;
    }

    if (await completeFile.exists()) {
      await completeFile.delete();
    }
    final savedFile = await partialFile.rename(completeFile.path);
    downloadedApkPath = savedFile.path;
    downloadedBytes = release.size;
    downloadProgress = 1;
    hasPartialDownload = false;
    isPaused = false;
    _pauseRequested = false;
    downloadError = null;
  }

  File _partialFile(String directory, AppUpdateInfo release) {
    return File(
      directory +
          '/novyn-arm64-' +
          release.build.toString() +
          '-' +
          release.sha256.substring(0, 12) +
          '.apk.part',
    );
  }

  File _completeFile(String directory, AppUpdateInfo release) {
    // MainActivity's installer accepts this exact verified APK filename.
    return File(directory + '/' + _arm64ApkName);
  }
}
).firstMatch(tag);
    final selectedBuild =
        int.tryParse(tagMatch?.group(1) ?? '') ?? -1;
    if (selectedBuild < 0) {
      throw const FormatException(
        'The latest release does not contain a valid ARM64 build tag.',
      );
    }

    final assets = releaseJson['assets'];
    if (assets is! List) {
      throw const FormatException(
        'The latest release has no valid asset list.',
      );
    }
    Map<String, dynamic>? selectedAsset;
    for (final item in assets) {
      if (item is Map && item['name'] == _arm64ApkName) {
        selectedAsset = Map<String, dynamic>.from(item);
        break;
      }
    }
    if (selectedAsset == null) {
      throw const FormatException(
        'The latest release is missing the ARM64 APK.',
      );
    }

    final publishedAt = DateTime.tryParse(
      (releaseJson['published_at'] ?? '').toString(),
    );
    final installedReleaseDate =
        selectedBuild == installedBuild ? publishedAt : null;

    final url = Uri.tryParse(
      (selectedAsset['browser_download_url'] ?? '').toString(),
    );
    final digest = (selectedAsset['digest'] ?? '').toString();
    final size = int.tryParse((selectedAsset['size'] ?? '').toString());
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !url.path.contains('/itsSatyam27/novyn-chat/releases/download/') ||
        !url.path.endsWith('/' + _arm64ApkName) ||
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest) ||
        size == null ||
        size < 10 * 1024 * 1024 ||
        size > 100 * 1024 * 1024) {
      throw const FormatException('ARM64 APK metadata failed validation.');
    }

    if (selectedBuild <= installedBuild) {
      if (_currentRelease != null) {
        _currentRelease = null;
        notifyListeners();
      }
      return AppUpdateCheckResult(
        installedBuild: installedBuild,
        buildNumber: installedInfo.buildNumber,
        release: null,
        upToDate: true,
        message: 'You are up to date. Novyn is running the latest ARM64 release.',
        installedReleaseDate: installedReleaseDate,
      );
    }

    final release = AppUpdateInfo(
      build: selectedBuild,
      url: url.toString(),
      sha256: digest.substring(7).toLowerCase(),
      size: size,
      name: (releaseJson['name'] ?? '').toString().trim(),
      notes: _parseReleaseNotes((releaseJson['body'] ?? '').toString()),
    );
    await prepareForUpdate(release);
    if (notifyIfAvailable) {
      await _notifyIfNewBuild(release, isBackgroundCheck: isBackgroundCheck);
    }
    return AppUpdateCheckResult(
      installedBuild: installedBuild,
      buildNumber: installedInfo.buildNumber,
      release: release,
      upToDate: false,
      message: 'A new ARM64 update is available.',
      installedReleaseDate: installedReleaseDate,
    );
  }

  static const Duration updateReminderInterval = Duration(hours: 24);

  Future<void> _notifyIfNewBuild(AppUpdateInfo release, {required bool isBackgroundCheck}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final lastNotifiedBuild = prefs.getInt(_lastNotifiedBuildKey) ?? 0;
    final handledBuild = prefs.getInt(_handledUpdateBuildKey) ?? 0;
    if (handledBuild >= release.build) return;

    final now = DateTime.now();
    final lastNotificationAtMs = prefs.getInt(_lastUpdateNotificationAtKey);
    final isNewBuild = release.build > lastNotifiedBuild;
    if (!isNewBuild) {
      // Older app installs may already have the old one-shot marker but no
      // timestamp. Start the reminder clock now instead of notifying twice.
      if (lastNotificationAtMs == null) {
        await prefs.setInt(_lastUpdateNotificationAtKey, now.millisecondsSinceEpoch);
        return;
      }
      final elapsed = now.difference(
        DateTime.fromMillisecondsSinceEpoch(lastNotificationAtMs),
      );
      if (elapsed < updateReminderInterval) return;
    }

    try {
      // Foreground checks and WorkManager use the same notification channel,
      // build marker and tap payload as incoming FCM update alerts.
      await NotificationService.showAppUpdateAvailable(
        buildNumber: release.build,
        allowRepeat: true,
      );
      // Store only after the notification API succeeds. The same notification
      // ID is reused, so a dismissed alert can be shown again after 24 hours.
      await prefs.setInt(_lastNotifiedBuildKey, release.build);
      await prefs.setInt(_lastUpdateNotificationAtKey, now.millisecondsSinceEpoch);
    } catch (error) {
      debugPrint('[NovynUpdates] Could not show update notification: ' + error.toString());
    }
  }

  /// Called when the user taps the update alert. This acknowledges the
  /// current build so periodic checks do not keep reminding them about it.
  Future<void> markUpdateNotificationOpened() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final build = _currentRelease?.build ??
        prefs.getInt(_lastNotifiedBuildKey) ??
        0;
    if (build > 0) {
      await prefs.setInt(_handledUpdateBuildKey, build);
    }
  }


  Future<void> _showBackgroundUpdateNotification() async {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    final android = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        'novyn_app_updates',
        'App updates',
        description: 'Notifications when a new Novyn version is available',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      ),
    );
    await plugin.show(
      781205,
      'A new Novyn version is available',
      'Tap to open About Novyn and check for updates.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_app_updates',
          'App updates',
          channelDescription: 'Notifications when a new Novyn version is available',
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: 'app_update',
    );
  }

  Future<void> prepareForUpdate(AppUpdateInfo release) async {
    final runningDownload = _downloadFuture;
    if (runningDownload != null && _activeDownloadKey != release.key) {
      await runningDownload;
    }
    _currentRelease = release;
    final key = release.key;
    if (_activeDownloadKey == key &&
        (isDownloading || downloadedApkPath != null || hasPartialDownload)) {
      notifyListeners();
      return;
    }

    _activeDownloadKey = key;
    isDownloading = false;
    isPaused = false;
    _pauseRequested = false;
    _cancelRequested = false;
    downloadProgress = 0;
    downloadedBytes = 0;
    expectedBytes = release.size;
    hasPartialDownload = false;
    downloadedApkPath = null;
    downloadError = null;

    final directory = await getApplicationSupportDirectory();
    final completeFile = _completeFile(directory.path, release);
    final partialFile = _partialFile(directory.path, release);

    if (await completeFile.exists()) {
      final length = await completeFile.length();
      if (length == release.size) {
        final digest = await sha256.bind(completeFile.openRead()).first;
        if (digest.toString() == release.sha256) {
          downloadedApkPath = completeFile.path;
          downloadedBytes = length;
          downloadProgress = 1;
          isPaused = false;
          notifyListeners();
          return;
        }
      }
      await completeFile.delete();
    }

    if (await partialFile.exists()) {
      final length = await partialFile.length();
      if (length > release.size) {
        await partialFile.delete();
      } else if (length > 0) {
        downloadedBytes = length;
        downloadProgress = length / release.size;
        hasPartialDownload = true;
        isPaused = true;
      }
    }
    notifyListeners();
  }

  Future<void> downloadUpdate() async {
    final release = _currentRelease;
    if (release == null || downloadedApkPath != null) return;
    final running = _downloadFuture;
    if (running != null) {
      await running;
      return;
    }

    isPaused = false;
    _pauseRequested = false;
    _cancelRequested = false;
    final task = _performDownload(release);
    _downloadFuture = task;
    try {
      await task;
    } finally {
      if (identical(_downloadFuture, task)) {
        _downloadFuture = null;
      }
    }
  }

  /// Stops the active HTTP stream while keeping the partial APK for resume.
  Future<void> pauseDownload() async {
    if (!isDownloading) {
      if (hasPartialDownload) {
        isPaused = true;
        notifyListeners();
      }
      return;
    }
    _pauseRequested = true;
    isPaused = true;
    _activeDownloadClient?.close();
    notifyListeners();
    final running = _downloadFuture;
    if (running != null) await running;
  }

  /// Cancels the current download and removes its partial APK.
  Future<void> cancelDownload() async {
    _cancelRequested = true;
    _pauseRequested = false;
    _activeDownloadClient?.close();
    final running = _downloadFuture;
    if (running != null) await running;

    final release = _currentRelease;
    if (release != null) {
      final directory = await getApplicationSupportDirectory();
      final partial = _partialFile(directory.path, release);
      if (await partial.exists()) await partial.delete();
    }
    final completedPath = downloadedApkPath;
    if (completedPath != null) {
      final completedFile = File(completedPath);
      if (await completedFile.exists()) await completedFile.delete();
    }

    isDownloading = false;
    isPaused = false;
    downloadProgress = 0;
    downloadedBytes = 0;
    hasPartialDownload = false;
    downloadedApkPath = null;
    downloadError = null;
    _pauseRequested = false;
    _cancelRequested = false;
    notifyListeners();
  }

  Future<void> _performDownload(AppUpdateInfo release) async {
    isDownloading = true;
    downloadError = null;
    expectedBytes = release.size;
    notifyListeners();

    final client = http.Client();
    _activeDownloadClient = client;
    File? partialFile;

    try {
      final directory = await getApplicationSupportDirectory();
      final partial = _partialFile(directory.path, release);
      final complete = _completeFile(directory.path, release);
      partialFile = partial;

      var offset = await partial.exists() ? await partial.length() : 0;
      if (offset > release.size) {
        await partial.delete();
        offset = 0;
      }

      final notificationStopwatch = Stopwatch()..start();
      var lastNotificationAt = Duration.zero;
      var lastNotificationPercent = -1;

      Future<void> publishProgress(int bytes, {bool force = false}) async {
        final elapsed = notificationStopwatch.elapsed;
        final percent = ((bytes / release.size) * 100).round().clamp(0, 100);
        final sinceLast = elapsed - lastNotificationAt;
        if (!force &&
            ((percent == lastNotificationPercent &&
                    sinceLast < const Duration(seconds: 1)) ||
                sinceLast < const Duration(milliseconds: 750))) {
          return;
        }
        final elapsedSeconds = elapsed.inMicroseconds / 1000000;
        final speed = elapsedSeconds > 0
            ? ((bytes - offset).clamp(0, release.size) / elapsedSeconds).toDouble()
            : 0.0;
        // Reserve the notification slot before scheduling the platform call.
        // Never await notification rendering from the HTTP stream loop: on some
        // Android devices that platform-channel round trip throttles APK reads.
        lastNotificationAt = elapsed;
        lastNotificationPercent = percent;
        unawaited(() async {
          try {
            await NotificationService.showUpdateDownloadProgress(
              downloadedBytes: bytes,
              totalBytes: release.size,
              speedBytesPerSecond: speed,
            );
          } catch (notificationError) {
            debugPrint('[NovynUpdates] Progress notification failed: ' +
                notificationError.toString());
          }
        }());
      }

      await publishProgress(offset, force: true);

      if (offset == release.size) {
        await _verifyAndFinalize(partial, complete, release);
        return;
      }

      final request = http.Request('GET', Uri.parse(release.url));
      if (offset > 0) {
        request.headers['Range'] = 'bytes=' + offset.toString() + '-';
      }
      final response = await client.send(request).timeout(
        const Duration(seconds: 30),
      );

      if (offset > 0 && response.statusCode == 206) {
        final contentRange = response.headers['content-range'] ?? '';
        final rangeMatch = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
            .firstMatch(contentRange);
        if (rangeMatch == null ||
            int.parse(rangeMatch.group(1)!) != offset ||
            int.parse(rangeMatch.group(3)!) != release.size) {
          throw const FormatException('The server returned an invalid resume range.');
        }
      } else if (response.statusCode == 200) {
        // Some CDNs ignore Range. Start clean rather than appending the full
        // file to an existing partial APK.
        offset = 0;
        await partial.writeAsBytes(const <int>[], flush: true);
      } else {
        throw FormatException(
          'APK download returned HTTP ' + response.statusCode.toString() + '.',
        );
      }

      final sink = await partial.open(
        mode: offset > 0 ? FileMode.append : FileMode.write,
      );
      var received = offset;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 60),
        )) {
          await sink.writeFrom(chunk);
          received += chunk.length;
          downloadedBytes = received;
          downloadProgress = (received / release.size).clamp(0.0, 1.0).toDouble();
          hasPartialDownload = received > 0;
          notifyListeners();
          await publishProgress(received);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      if (_cancelRequested || _pauseRequested) {
        if (_cancelRequested) {
          if (await partial.exists()) await partial.delete();
          downloadedBytes = 0;
          downloadProgress = 0;
          hasPartialDownload = false;
          isPaused = false;
          downloadError = null;
        } else {
          downloadedBytes = await partial.exists() ? await partial.length() : 0;
          downloadProgress = release.size == 0
              ? 0.0
              : (downloadedBytes / release.size).clamp(0.0, 1.0).toDouble();
          hasPartialDownload = downloadedBytes > 0;
          isPaused = true;
          downloadError = null;
        }
        return;
      }

      await _verifyAndFinalize(partial, complete, release);
    } catch (error) {
      final partial = partialFile;
      final length = partial != null && await partial.exists() ? await partial.length() : 0;
      if (_cancelRequested) {
        if (partial != null && await partial.exists()) await partial.delete();
        downloadedBytes = 0;
        downloadProgress = 0;
        hasPartialDownload = false;
        isPaused = false;
        downloadError = null;
      } else if (_pauseRequested) {
        downloadedBytes = length;
        downloadProgress = release.size == 0
            ? 0.0
            : (length / release.size).clamp(0.0, 1.0).toDouble();
        hasPartialDownload = length > 0;
        isPaused = true;
        downloadError = null;
      } else {
        downloadedBytes = length;
        downloadProgress = release.size == 0
            ? 0.0
            : (length / release.size).clamp(0.0, 1.0).toDouble();
        hasPartialDownload = length > 0;
        isPaused = false;
        downloadError = length > 0
            ? 'Download paused. Your progress is saved; tap Resume download to continue.'
            : 'Download failed. Check your connection and try again.';
        debugPrint('[NovynUpdates] Download error: ' + error.toString());
      }
    } finally {
      client.close();
      _activeDownloadClient = null;
      isDownloading = false;
      final wasCancelled = _cancelRequested;
      try {
        if (!wasCancelled && downloadedApkPath != null) {
          await NotificationService.showUpdateDownloadComplete();
        } else if (!wasCancelled && (hasPartialDownload || downloadError != null)) {
          await NotificationService.showUpdateDownloadPaused(
            downloadedBytes: downloadedBytes,
            totalBytes: release.size,
            message: downloadError ??
                'Your progress is saved. Tap Resume download in About Novyn.',
          );
        }
      } catch (notificationError) {
        debugPrint('[NovynUpdates] Final download notification failed: ' +
            notificationError.toString());
      }
      if (_pauseRequested) isPaused = true;
      _pauseRequested = false;
      _cancelRequested = false;
      notifyListeners();
    }
  }

  Future<void> _verifyAndFinalize(
    File partialFile,
    File completeFile,
    AppUpdateInfo release,
  ) async {
    final length = await partialFile.length();
    if (length != release.size) {
      downloadedBytes = length;
      downloadProgress = (length / release.size).clamp(0.0, 1.0).toDouble();
      hasPartialDownload = length > 0;
      downloadError =
          'Download paused. Your progress is saved; tap Resume download to continue.';
      return;
    }

    final digest = await sha256.bind(partialFile.openRead()).first;
    if (digest.toString() != release.sha256) {
      await partialFile.delete();
      downloadedBytes = 0;
      downloadProgress = 0;
      hasPartialDownload = false;
      downloadError = 'APK checksum verification failed. Please download it again.';
      return;
    }

    if (await completeFile.exists()) {
      await completeFile.delete();
    }
    final savedFile = await partialFile.rename(completeFile.path);
    downloadedApkPath = savedFile.path;
    downloadedBytes = release.size;
    downloadProgress = 1;
    hasPartialDownload = false;
    isPaused = false;
    _pauseRequested = false;
    downloadError = null;
  }

  File _partialFile(String directory, AppUpdateInfo release) {
    return File(
      directory +
          '/novyn-arm64-' +
          release.build.toString() +
          '-' +
          release.sha256.substring(0, 12) +
          '.apk.part',
    );
  }

  File _completeFile(String directory, AppUpdateInfo release) {
    // MainActivity's installer accepts this exact verified APK filename.
    return File(directory + '/' + _arm64ApkName);
  }
}
).firstMatch(tag);
    final selectedBuild =
        int.tryParse(tagMatch?.group(1) ?? '') ?? -1;
    if (selectedBuild < 0) {
      throw const FormatException(
        'The latest release does not contain a valid ARM64 build tag.',
      );
    }

    final assets = releaseJson['assets'];
    if (assets is! List) {
      throw const FormatException(
        'The latest release has no valid asset list.',
      );
    }
    Map<String, dynamic>? selectedAsset;
    for (final item in assets) {
      if (item is Map && item['name'] == _arm64ApkName) {
        selectedAsset = Map<String, dynamic>.from(item);
        break;
      }
    }
    if (selectedAsset == null) {
      throw const FormatException(
        'The latest release is missing the ARM64 APK.',
      );
    }

    final publishedAt = DateTime.tryParse(
      (releaseJson['published_at'] ?? '').toString(),
    );
    final installedReleaseDate =
        selectedBuild == installedBuild ? publishedAt : null;

    final url = Uri.tryParse(
      (selectedAsset['browser_download_url'] ?? '').toString(),
    );
    final digest = (selectedAsset['digest'] ?? '').toString();
    final size = int.tryParse((selectedAsset['size'] ?? '').toString());
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !url.path.contains('/itsSatyam27/novyn-chat/releases/download/') ||
        !url.path.endsWith('/' + _arm64ApkName) ||
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest) ||
        size == null ||
        size < 10 * 1024 * 1024 ||
        size > 100 * 1024 * 1024) {
      throw const FormatException('ARM64 APK metadata failed validation.');
    }

    if (selectedBuild <= installedBuild) {
      if (_currentRelease != null) {
        _currentRelease = null;
        notifyListeners();
      }
      return AppUpdateCheckResult(
        installedBuild: installedBuild,
        buildNumber: installedInfo.buildNumber,
        release: null,
        upToDate: true,
        message: 'You are up to date. Novyn is running the latest ARM64 release.',
        installedReleaseDate: installedReleaseDate,
      );
    }

    final release = AppUpdateInfo(
      build: selectedBuild,
      url: url.toString(),
      sha256: digest.substring(7).toLowerCase(),
      size: size,
      name: (releaseJson['name'] ?? '').toString().trim(),
      notes: _parseReleaseNotes((releaseJson['body'] ?? '').toString()),
    );
    await prepareForUpdate(release);
    if (notifyIfAvailable) {
      await _notifyIfNewBuild(release, isBackgroundCheck: isBackgroundCheck);
    }
    return AppUpdateCheckResult(
      installedBuild: installedBuild,
      buildNumber: installedInfo.buildNumber,
      release: release,
      upToDate: false,
      message: 'A new ARM64 update is available.',
      installedReleaseDate: installedReleaseDate,
    );
  }

  static const Duration updateReminderInterval = Duration(hours: 24);

  Future<void> _notifyIfNewBuild(AppUpdateInfo release, {required bool isBackgroundCheck}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final lastNotifiedBuild = prefs.getInt(_lastNotifiedBuildKey) ?? 0;
    final handledBuild = prefs.getInt(_handledUpdateBuildKey) ?? 0;
    if (handledBuild >= release.build) return;

    final now = DateTime.now();
    final lastNotificationAtMs = prefs.getInt(_lastUpdateNotificationAtKey);
    final isNewBuild = release.build > lastNotifiedBuild;
    if (!isNewBuild) {
      // Older app installs may already have the old one-shot marker but no
      // timestamp. Start the reminder clock now instead of notifying twice.
      if (lastNotificationAtMs == null) {
        await prefs.setInt(_lastUpdateNotificationAtKey, now.millisecondsSinceEpoch);
        return;
      }
      final elapsed = now.difference(
        DateTime.fromMillisecondsSinceEpoch(lastNotificationAtMs),
      );
      if (elapsed < updateReminderInterval) return;
    }

    try {
      // Foreground checks and WorkManager use the same notification channel,
      // build marker and tap payload as incoming FCM update alerts.
      await NotificationService.showAppUpdateAvailable(
        buildNumber: release.build,
        allowRepeat: true,
      );
      // Store only after the notification API succeeds. The same notification
      // ID is reused, so a dismissed alert can be shown again after 24 hours.
      await prefs.setInt(_lastNotifiedBuildKey, release.build);
      await prefs.setInt(_lastUpdateNotificationAtKey, now.millisecondsSinceEpoch);
    } catch (error) {
      debugPrint('[NovynUpdates] Could not show update notification: ' + error.toString());
    }
  }

  /// Called when the user taps the update alert. This acknowledges the
  /// current build so periodic checks do not keep reminding them about it.
  Future<void> markUpdateNotificationOpened() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final build = _currentRelease?.build ??
        prefs.getInt(_lastNotifiedBuildKey) ??
        0;
    if (build > 0) {
      await prefs.setInt(_handledUpdateBuildKey, build);
    }
  }


  Future<void> _showBackgroundUpdateNotification() async {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/novyn_heart_icon'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    final android = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        'novyn_app_updates',
        'App updates',
        description: 'Notifications when a new Novyn version is available',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      ),
    );
    await plugin.show(
      781205,
      'A new Novyn version is available',
      'Tap to open About Novyn and check for updates.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'novyn_app_updates',
          'App updates',
          channelDescription: 'Notifications when a new Novyn version is available',
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/novyn_heart_icon',
          autoCancel: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: 'app_update',
    );
  }

  Future<void> prepareForUpdate(AppUpdateInfo release) async {
    final runningDownload = _downloadFuture;
    if (runningDownload != null && _activeDownloadKey != release.key) {
      await runningDownload;
    }
    _currentRelease = release;
    final key = release.key;
    if (_activeDownloadKey == key &&
        (isDownloading || downloadedApkPath != null || hasPartialDownload)) {
      notifyListeners();
      return;
    }

    _activeDownloadKey = key;
    isDownloading = false;
    isPaused = false;
    _pauseRequested = false;
    _cancelRequested = false;
    downloadProgress = 0;
    downloadedBytes = 0;
    expectedBytes = release.size;
    hasPartialDownload = false;
    downloadedApkPath = null;
    downloadError = null;

    final directory = await getApplicationSupportDirectory();
    final completeFile = _completeFile(directory.path, release);
    final partialFile = _partialFile(directory.path, release);

    if (await completeFile.exists()) {
      final length = await completeFile.length();
      if (length == release.size) {
        final digest = await sha256.bind(completeFile.openRead()).first;
        if (digest.toString() == release.sha256) {
          downloadedApkPath = completeFile.path;
          downloadedBytes = length;
          downloadProgress = 1;
          isPaused = false;
          notifyListeners();
          return;
        }
      }
      await completeFile.delete();
    }

    if (await partialFile.exists()) {
      final length = await partialFile.length();
      if (length > release.size) {
        await partialFile.delete();
      } else if (length > 0) {
        downloadedBytes = length;
        downloadProgress = length / release.size;
        hasPartialDownload = true;
        isPaused = true;
      }
    }
    notifyListeners();
  }

  Future<void> downloadUpdate() async {
    final release = _currentRelease;
    if (release == null || downloadedApkPath != null) return;
    final running = _downloadFuture;
    if (running != null) {
      await running;
      return;
    }

    isPaused = false;
    _pauseRequested = false;
    _cancelRequested = false;
    final task = _performDownload(release);
    _downloadFuture = task;
    try {
      await task;
    } finally {
      if (identical(_downloadFuture, task)) {
        _downloadFuture = null;
      }
    }
  }

  /// Stops the active HTTP stream while keeping the partial APK for resume.
  Future<void> pauseDownload() async {
    if (!isDownloading) {
      if (hasPartialDownload) {
        isPaused = true;
        notifyListeners();
      }
      return;
    }
    _pauseRequested = true;
    isPaused = true;
    _activeDownloadClient?.close();
    notifyListeners();
    final running = _downloadFuture;
    if (running != null) await running;
  }

  /// Cancels the current download and removes its partial APK.
  Future<void> cancelDownload() async {
    _cancelRequested = true;
    _pauseRequested = false;
    _activeDownloadClient?.close();
    final running = _downloadFuture;
    if (running != null) await running;

    final release = _currentRelease;
    if (release != null) {
      final directory = await getApplicationSupportDirectory();
      final partial = _partialFile(directory.path, release);
      if (await partial.exists()) await partial.delete();
    }
    final completedPath = downloadedApkPath;
    if (completedPath != null) {
      final completedFile = File(completedPath);
      if (await completedFile.exists()) await completedFile.delete();
    }

    isDownloading = false;
    isPaused = false;
    downloadProgress = 0;
    downloadedBytes = 0;
    hasPartialDownload = false;
    downloadedApkPath = null;
    downloadError = null;
    _pauseRequested = false;
    _cancelRequested = false;
    notifyListeners();
  }

  Future<void> _performDownload(AppUpdateInfo release) async {
    isDownloading = true;
    downloadError = null;
    expectedBytes = release.size;
    notifyListeners();

    final client = http.Client();
    _activeDownloadClient = client;
    File? partialFile;

    try {
      final directory = await getApplicationSupportDirectory();
      final partial = _partialFile(directory.path, release);
      final complete = _completeFile(directory.path, release);
      partialFile = partial;

      var offset = await partial.exists() ? await partial.length() : 0;
      if (offset > release.size) {
        await partial.delete();
        offset = 0;
      }

      final notificationStopwatch = Stopwatch()..start();
      var lastNotificationAt = Duration.zero;
      var lastNotificationPercent = -1;

      Future<void> publishProgress(int bytes, {bool force = false}) async {
        final elapsed = notificationStopwatch.elapsed;
        final percent = ((bytes / release.size) * 100).round().clamp(0, 100);
        final sinceLast = elapsed - lastNotificationAt;
        if (!force &&
            ((percent == lastNotificationPercent &&
                    sinceLast < const Duration(seconds: 1)) ||
                sinceLast < const Duration(milliseconds: 750))) {
          return;
        }
        final elapsedSeconds = elapsed.inMicroseconds / 1000000;
        final speed = elapsedSeconds > 0
            ? ((bytes - offset).clamp(0, release.size) / elapsedSeconds).toDouble()
            : 0.0;
        // Reserve the notification slot before scheduling the platform call.
        // Never await notification rendering from the HTTP stream loop: on some
        // Android devices that platform-channel round trip throttles APK reads.
        lastNotificationAt = elapsed;
        lastNotificationPercent = percent;
        unawaited(() async {
          try {
            await NotificationService.showUpdateDownloadProgress(
              downloadedBytes: bytes,
              totalBytes: release.size,
              speedBytesPerSecond: speed,
            );
          } catch (notificationError) {
            debugPrint('[NovynUpdates] Progress notification failed: ' +
                notificationError.toString());
          }
        }());
      }

      await publishProgress(offset, force: true);

      if (offset == release.size) {
        await _verifyAndFinalize(partial, complete, release);
        return;
      }

      final request = http.Request('GET', Uri.parse(release.url));
      if (offset > 0) {
        request.headers['Range'] = 'bytes=' + offset.toString() + '-';
      }
      final response = await client.send(request).timeout(
        const Duration(seconds: 30),
      );

      if (offset > 0 && response.statusCode == 206) {
        final contentRange = response.headers['content-range'] ?? '';
        final rangeMatch = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
            .firstMatch(contentRange);
        if (rangeMatch == null ||
            int.parse(rangeMatch.group(1)!) != offset ||
            int.parse(rangeMatch.group(3)!) != release.size) {
          throw const FormatException('The server returned an invalid resume range.');
        }
      } else if (response.statusCode == 200) {
        // Some CDNs ignore Range. Start clean rather than appending the full
        // file to an existing partial APK.
        offset = 0;
        await partial.writeAsBytes(const <int>[], flush: true);
      } else {
        throw FormatException(
          'APK download returned HTTP ' + response.statusCode.toString() + '.',
        );
      }

      final sink = await partial.open(
        mode: offset > 0 ? FileMode.append : FileMode.write,
      );
      var received = offset;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 60),
        )) {
          await sink.writeFrom(chunk);
          received += chunk.length;
          downloadedBytes = received;
          downloadProgress = (received / release.size).clamp(0.0, 1.0).toDouble();
          hasPartialDownload = received > 0;
          notifyListeners();
          await publishProgress(received);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      if (_cancelRequested || _pauseRequested) {
        if (_cancelRequested) {
          if (await partial.exists()) await partial.delete();
          downloadedBytes = 0;
          downloadProgress = 0;
          hasPartialDownload = false;
          isPaused = false;
          downloadError = null;
        } else {
          downloadedBytes = await partial.exists() ? await partial.length() : 0;
          downloadProgress = release.size == 0
              ? 0.0
              : (downloadedBytes / release.size).clamp(0.0, 1.0).toDouble();
          hasPartialDownload = downloadedBytes > 0;
          isPaused = true;
          downloadError = null;
        }
        return;
      }

      await _verifyAndFinalize(partial, complete, release);
    } catch (error) {
      final partial = partialFile;
      final length = partial != null && await partial.exists() ? await partial.length() : 0;
      if (_cancelRequested) {
        if (partial != null && await partial.exists()) await partial.delete();
        downloadedBytes = 0;
        downloadProgress = 0;
        hasPartialDownload = false;
        isPaused = false;
        downloadError = null;
      } else if (_pauseRequested) {
        downloadedBytes = length;
        downloadProgress = release.size == 0
            ? 0.0
            : (length / release.size).clamp(0.0, 1.0).toDouble();
        hasPartialDownload = length > 0;
        isPaused = true;
        downloadError = null;
      } else {
        downloadedBytes = length;
        downloadProgress = release.size == 0
            ? 0.0
            : (length / release.size).clamp(0.0, 1.0).toDouble();
        hasPartialDownload = length > 0;
        isPaused = false;
        downloadError = length > 0
            ? 'Download paused. Your progress is saved; tap Resume download to continue.'
            : 'Download failed. Check your connection and try again.';
        debugPrint('[NovynUpdates] Download error: ' + error.toString());
      }
    } finally {
      client.close();
      _activeDownloadClient = null;
      isDownloading = false;
      final wasCancelled = _cancelRequested;
      try {
        if (!wasCancelled && downloadedApkPath != null) {
          await NotificationService.showUpdateDownloadComplete();
        } else if (!wasCancelled && (hasPartialDownload || downloadError != null)) {
          await NotificationService.showUpdateDownloadPaused(
            downloadedBytes: downloadedBytes,
            totalBytes: release.size,
            message: downloadError ??
                'Your progress is saved. Tap Resume download in About Novyn.',
          );
        }
      } catch (notificationError) {
        debugPrint('[NovynUpdates] Final download notification failed: ' +
            notificationError.toString());
      }
      if (_pauseRequested) isPaused = true;
      _pauseRequested = false;
      _cancelRequested = false;
      notifyListeners();
    }
  }

  Future<void> _verifyAndFinalize(
    File partialFile,
    File completeFile,
    AppUpdateInfo release,
  ) async {
    final length = await partialFile.length();
    if (length != release.size) {
      downloadedBytes = length;
      downloadProgress = (length / release.size).clamp(0.0, 1.0).toDouble();
      hasPartialDownload = length > 0;
      downloadError =
          'Download paused. Your progress is saved; tap Resume download to continue.';
      return;
    }

    final digest = await sha256.bind(partialFile.openRead()).first;
    if (digest.toString() != release.sha256) {
      await partialFile.delete();
      downloadedBytes = 0;
      downloadProgress = 0;
      hasPartialDownload = false;
      downloadError = 'APK checksum verification failed. Please download it again.';
      return;
    }

    if (await completeFile.exists()) {
      await completeFile.delete();
    }
    final savedFile = await partialFile.rename(completeFile.path);
    downloadedApkPath = savedFile.path;
    downloadedBytes = release.size;
    downloadProgress = 1;
    hasPartialDownload = false;
    isPaused = false;
    _pauseRequested = false;
    downloadError = null;
  }

  File _partialFile(String directory, AppUpdateInfo release) {
    return File(
      directory +
          '/novyn-arm64-' +
          release.build.toString() +
          '-' +
          release.sha256.substring(0, 12) +
          '.apk.part',
    );
  }

  File _completeFile(String directory, AppUpdateInfo release) {
    // MainActivity's installer accepts this exact verified APK filename.
    return File(directory + '/' + _arm64ApkName);
  }
}
