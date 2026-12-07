import 'dart:io';

import 'package:flutter/material.dart';
import 'package:novyn/widgets/novyn_alert.dart';
import 'package:provider/provider.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import '../../../services/settings_service.dart';
import '../../../services/haptic_service.dart';
import '../../../theme/novyn_theme.dart';

class SoundVibrationScreen extends StatefulWidget {
  const SoundVibrationScreen({super.key});

  @override
  State<SoundVibrationScreen> createState() => _SoundVibrationScreenState();
}

class _SoundVibrationScreenState extends State<SoundVibrationScreen> {
  final AudioPlayer _player = AudioPlayer();
  String? _playing;

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _playMessage(SettingsService settings, {bool restart = false}) async {
    if (!settings.inAppSounds) return;
    if (_playing == 'message' && !restart) {
      await _player.stop();
      if (mounted) setState(() => _playing = null);
      return;
    }
    await _player.stop();
    await _player.setVolume(settings.messageVolume);
    final asset = SettingsService.messageToneAsset(settings.notificationTone);
    try {
      await _player.play(AssetSource(asset));
      if (mounted) setState(() => _playing = 'message');
    } catch (_) {
      if (mounted) {
        context.showNovynAlert(
          const SnackBar(content: Text('Sound preview is unavailable right now.')),
        );
      }
    }
  }

  String _ringtoneAsset(String name) => switch (name) {
    'Classic' => 'audio/call_ring.mp3',
    'Soft chime' => 'audio/notification.mp3',
    _ => 'audio/ringtone.mp3',
  };

  Future<void> _previewRingtoneChoice(
    SettingsService settings,
    String choice, {
    String? customPath,
  }) async {
    if (choice == 'None') return;
    await _player.stop();
    await _player.setReleaseMode(ReleaseMode.stop);
    await _player.setVolume(settings.callVolume.clamp(0.0, 1.0).toDouble());
    try {
      Source source;
      if (choice == 'Custom') {
        final path = customPath ?? settings.customRingtonePath;
        if (path == null || !await File(path).exists()) {
          if (mounted) {
            context.showNovynAlert(const SnackBar(
              content: Text('Custom ringtone file is not available. Add it again.'),
            ));
          }
          return;
        }
        source = DeviceFileSource(path);
      } else {
        source = AssetSource(_ringtoneAsset(choice));
      }
      await _player.play(source);
      if (mounted) setState(() => _playing = 'call');
    } catch (_) {
      if (mounted) {
        context.showNovynAlert(const SnackBar(
          content: Text('Ringtone preview could not be played. Try another audio file.'),
        ));
      }
    }
  }

  Future<String?> _importCustomRingtone(SettingsService settings) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['mp3', 'm4a', 'wav', 'aac', 'ogg'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return null;
      final picked = result.files.single;
      if (picked.size <= 0 || picked.size > 15 * 1024 * 1024) {
        if (mounted) {
          context.showNovynAlert(const SnackBar(
            content: Text('Choose an audio file smaller than 15 MB.'),
          ));
        }
        return null;
      }
      final extension = p.extension(picked.name).replaceFirst('.', '').toLowerCase();
      if (!const {'mp3', 'm4a', 'wav', 'aac', 'ogg'}.contains(extension)) {
        if (mounted) {
          context.showNovynAlert(const SnackBar(
            content: Text('Choose an MP3, M4A, WAV, AAC or OGG audio file.'),
          ));
        }
        return null;
      }
      final bytes = picked.bytes ??
          (picked.path != null ? await File(picked.path!).readAsBytes() : null);
      if (bytes == null || bytes.isEmpty) {
        if (mounted) {
          context.showNovynAlert(const SnackBar(
            content: Text('Could not read the selected audio file. Try another file.'),
          ));
        }
        return null;
      }

      final appDirectory = await getApplicationSupportDirectory();
      final ringtoneDirectory = Directory(p.join(appDirectory.path, 'ringtones'));
      await ringtoneDirectory.create(recursive: true);
      final safeName = 'novyn_call_${DateTime.now().microsecondsSinceEpoch}.$extension';
      final storedFile = File(p.join(ringtoneDirectory.path, safeName));
      await storedFile.writeAsBytes(bytes, flush: true);

      final validator = AudioPlayer();
      try {
        await validator.setSource(DeviceFileSource(storedFile.path));
        final duration = await validator.getDuration();
        if (duration != null && duration > const Duration(seconds: 60)) {
          await storedFile.delete();
          if (mounted) {
            context.showNovynAlert(const SnackBar(
              content: Text('Ringtone must be 60 seconds or shorter.'),
            ));
          }
          return null;
        }
      } catch (_) {
        await storedFile.delete();
        if (mounted) {
          context.showNovynAlert(const SnackBar(
            content: Text('This audio format could not be opened. Choose another file.'),
          ));
        }
        return null;
      } finally {
        await validator.dispose();
      }

      final previousPath = settings.customRingtonePath;
      await settings.setCustomRingtonePath(storedFile.path);
      if (previousPath != null && previousPath != storedFile.path) {
        try {
          final previousFile = File(previousPath);
          if (await previousFile.exists()) await previousFile.delete();
        } catch (_) {}
      }
      return storedFile.path;
    } catch (_) {
      if (mounted) {
        context.showNovynAlert(const SnackBar(
          content: Text('Could not import that ringtone. Please try again.'),
        ));
      }
      return null;
    }
  }

  String _selectedRingtoneLabel(SettingsService settings) {
    if (settings.callRingtone == 'Custom' || settings.callRingtone == 'None') {
      final path = settings.customRingtonePath;
      if (path != null && File(path).existsSync()) return p.basename(path);
      if (settings.callRingtone == 'Custom') return 'Default';
    }
    if (settings.callRingtone == 'Binary' ||
        settings.callRingtone == 'None' ||
        settings.callRingtone.isEmpty) return 'Default';
    return settings.callRingtone;
  }

  Future<void> _showRingtonePicker(SettingsService settings) async {
    await _player.stop();
    if (mounted) setState(() => _playing = null);
    var selected = settings.callRingtone == 'None'
        ? (settings.customRingtonePath != null ? 'Custom' : 'Default')
        : settings.callRingtone == 'Binary'
            ? 'Default'
            : settings.callRingtone;
    if (selected == 'Custom' && settings.customRingtonePath == null) {
      selected = 'Default';
    }

    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, refresh) {
          final dark = Theme.of(sheetContext).brightness == Brightness.dark;
          final ink = dark ? Colors.white : const Color(0xFF211D35);
          final muted = dark ? Colors.white70 : const Color(0xFF77718F);
          final surface = NovynTheme.cardBg(sheetContext);
          final border = dark ? const Color(0xFF393548) : const Color(0xFFE8E2F2);
          final customPath = settings.customRingtonePath;
          final customExists = customPath != null && File(customPath).existsSync();

          Widget ringtoneOption({
            required String value,
            required String subtitle,
            String? path,
            bool canDelete = false,
          }) {
            final active = selected == value;
            return Container(
              margin: const EdgeInsets.only(bottom: 4),
              decoration: BoxDecoration(
                color: active
                    ? (dark ? const Color(0xFF34283D) : const Color(0xFFFFF3ED))
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => refresh(() => selected = value),
                      borderRadius: BorderRadius.circular(18),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                        child: Row(
                          children: [
                            Icon(
                              active
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              color: active
                                  ? const Color(0xFFF07832)
                                  : (dark ? Colors.white60 : const Color(0xFFC8C2D9)),
                              size: 25,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(value == 'Custom' && path != null
                                      ? p.basename(path)
                                      : value,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: ink,
                                      fontSize: 14.5, fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 2),
                                  Text(subtitle,
                                    style: TextStyle(color: muted, fontSize: 12)),
                                ],
                              ),
                            ),
                            if (value == 'Custom')
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: dark ? const Color(0xFF51416A) : const Color(0xFFECE6FF),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text('Custom', style: TextStyle(
                                  color: dark ? Colors.white : const Color(0xFF5946C8),
                                  fontSize: 10.5, fontWeight: FontWeight.w800)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Preview $value',
                    onPressed: () => _previewRingtoneChoice(
                      settings, value, customPath: path),
                    icon: Icon(Icons.play_arrow_rounded,
                      color: dark ? const Color(0xFFB9A8FF) : const Color(0xFF5946C8),
                      size: 23),
                  ),
                  if (canDelete)
                    IconButton(
                      tooltip: 'Remove custom ringtone',
                      onPressed: () async {
                        final confirm = await showDialog<bool>(
                          context: sheetContext,
                          builder: (dialogContext) => AlertDialog(
                            title: const Text('Remove custom ringtone?'),
                            content: const Text('The imported ringtone will be removed from this device.'),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dialogContext, false),
                                child: const Text('Cancel'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(dialogContext, true),
                                child: const Text('Remove'),
                              ),
                            ],
                          ),
                        );
                        if (confirm != true) return;
                        await _player.stop();
                        await settings.setCustomRingtonePath(null);
                        if (settings.callRingtone == 'Custom') {
                          await settings.setCallRingtone('Default');
                        }
                        try {
                          if (path != null) {
                            final file = File(path);
                            if (await file.exists()) await file.delete();
                          }
                        } catch (_) {}
                        refresh(() {
                          if (selected == 'Custom') selected = 'Default';
                        });
                      },
                      icon: const Icon(Icons.delete_outline_rounded,
                        color: Color(0xFFB45C55), size: 21),
                    ),
                ],
              ),
            );
          }

          return Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 42, height: 5,
                        decoration: BoxDecoration(
                          color: muted.withValues(alpha: .35),
                          borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: Text('Ringback', style: TextStyle(
                            color: ink, fontSize: 21, fontWeight: FontWeight.w800)),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: Icon(Icons.close_rounded, color: muted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: dark ? const Color(0xFF211F2C) : Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: border),
                      ),
                      child: Column(
                        children: [
                          ringtoneOption(value: 'Default', subtitle: 'Built-in'),
                          ringtoneOption(value: 'Classic', subtitle: 'Built-in'),
                          ringtoneOption(value: 'Soft chime', subtitle: 'Built-in'),
                          if (customExists)
                            ringtoneOption(
                              value: 'Custom',
                              subtitle: 'Saved on this device',
                              path: customPath,
                              canDelete: true,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 13),
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await _player.stop();
                          final path = await _importCustomRingtone(settings);
                          if (path != null) refresh(() => selected = 'Custom');
                        },
                        icon: const Icon(Icons.audio_file_rounded, size: 19),
                        label: const Text('Add from file',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF5946C8),
                          side: BorderSide(
                            color: dark ? const Color(0xFF514B69) : const Color(0xFFCFC7E8)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: FilledButton(
                        onPressed: selected == 'Custom' && !customExists
                            ? null
                            : () => Navigator.pop(sheetContext, selected),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF211728),
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('Done',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    await _player.stop();
    if (!mounted) return;
    setState(() => _playing = null);
    if (choice == null) return;
    await settings.setCallRingtone(choice);
  }

  Future<void> _playCall(SettingsService settings, {bool restart = false}) async {
    if (settings.callRingtone == 'None') return;
    if (_playing == 'call' && !restart) {
      await _player.stop();
      if (mounted) setState(() => _playing = null);
      return;
    }
    await _previewRingtoneChoice(
      settings,
      settings.callRingtone == 'Binary' ? 'Default' : settings.callRingtone,
    );
  }

  Future<void> _toggleCallSounds(SettingsService settings, bool enabled) async {
    if (!enabled) {
      await _player.stop();
      if (mounted) setState(() => _playing = null);
      await settings.setCallRingtone('None');
    } else {
      await settings.setCallRingtone(
        settings.customRingtonePath != null ? 'Custom' : 'Default',
      );
    }
  }

  Future<void> _testVibration(SettingsService settings) async {
    if (!settings.inAppVibration || settings.vibrationPattern == 'none') return;
    await HapticService.vibrateNotification();
  }

  Future<void> _chooseRhythm(SettingsService settings) async {
    const options = <(String, String)>[
      ('standard', 'Standard'),
      ('staccato', 'Staccato'),
      ('heartbeat', 'Heartbeat'),
      ('none', 'Off'),
    ];
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: NovynTheme.cardBg(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (sheetContext) {
        final colors = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: .35),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Vibration rhythm',
                  style: TextStyle(
                    color: NovynTheme.textPrimary(sheetContext),
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  'Choose how incoming alerts vibrate',
                  style: TextStyle(
                    color: NovynTheme.textSecondary(sheetContext),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 16),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: options.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 1.12,
                  ),
                  itemBuilder: (context, index) {
                    final option = options[index];
                    final isSelected = settings.vibrationPattern == option.$1;
                    return _RhythmOptionCard(
                      id: option.$1,
                      label: option.$2,
                      selected: isSelected,
                      onTap: () => Navigator.pop(sheetContext, option.$1),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
    if (selected == null) return;
    await settings.setVibrationPattern(selected);
    if (selected != 'none' && settings.inAppVibration) {
      await HapticService.vibrateNotification();
    }
  }

  int _configuredHaptics(SettingsService settings) => [
        settings.hapticNavigation,
        settings.hapticChat,
        settings.hapticButtons,
        settings.hapticNotifications,
        settings.hapticCalls,
      ].where((enabled) => enabled).length;

  Future<void> _showCustomizeHaptics(SettingsService settings) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => ChangeNotifierProvider.value(
        value: settings,
        child: Consumer<SettingsService>(
          builder: (sheetContext, current, _) {
            final dark = Theme.of(sheetContext).brightness == Brightness.dark;
            final ink = dark ? Colors.white : const Color(0xFF211829);
            final muted = dark ? Colors.white70 : const Color(0xFF77718F);
            final surface = dark ? const Color(0xFF211E2D) : const Color(0xFFF7F5FF);
            final border = dark ? const Color(0xFF393548) : const Color(0xFFE9E5F3);

            Widget categoryRow({
              required String title,
              required IconData icon,
              required Color iconBackground,
              required bool value,
              required ValueChanged<bool> onChanged,
            }) {
              return _HapticCategoryRow(
                title: title,
                icon: icon,
                iconBackground: iconBackground,
                value: value,
                onChanged: onChanged,
              );
            }

            Widget card({required Widget child}) => Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF292536) : Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: border),
              ),
              child: child,
            );

            return Container(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 44,
                          height: 5,
                          decoration: BoxDecoration(
                            color: muted.withValues(alpha: .35),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Haptics',
                              style: TextStyle(
                                color: ink,
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.3,
                              ),
                            ),
                          ),
                          Material(
                            color: dark ? const Color(0xFF343044) : Colors.white,
                            shape: const CircleBorder(),
                            child: IconButton(
                              tooltip: 'Close haptics',
                              onPressed: () => Navigator.pop(sheetContext),
                              icon: Icon(Icons.close_rounded, color: ink, size: 20),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      card(
                        child: Column(
                          children: [
                            categoryRow(
                              title: 'Navigation',
                              icon: Icons.explore_outlined,
                              iconBackground: const Color(0xFFD7E4FF),
                              value: current.hapticNavigation,
                              onChanged: (v) => current.setHapticCategory('navigation', v),
                            ),
                            Divider(height: 1, indent: 68, endIndent: 16, color: border),
                            categoryRow(
                              title: 'Chat',
                              icon: Icons.chat_bubble_outline_rounded,
                              iconBackground: const Color(0xFFD4F1E7),
                              value: current.hapticChat,
                              onChanged: (v) => current.setHapticCategory('chat', v),
                            ),
                            Divider(height: 1, indent: 68, endIndent: 16, color: border),
                            categoryRow(
                              title: 'Button',
                              icon: Icons.touch_app_outlined,
                              iconBackground: const Color(0xFFF8DDE9),
                              value: current.hapticButtons,
                              onChanged: (v) => current.setHapticCategory('buttons', v),
                            ),
                            Divider(height: 1, indent: 68, endIndent: 16, color: border),
                            categoryRow(
                              title: 'Notification',
                              icon: Icons.notifications_none_rounded,
                              iconBackground: const Color(0xFFFFEAA8),
                              value: current.hapticNotifications,
                              onChanged: (v) => current.setHapticCategory('notifications', v),
                            ),
                            Divider(height: 1, indent: 68, endIndent: 16, color: border),
                            categoryRow(
                              title: 'Call',
                              icon: Icons.call_outlined,
                              iconBackground: const Color(0xFFE4DFFF),
                              value: current.hapticCalls,
                              onChanged: (v) => current.setHapticCategory('calls', v),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      card(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFE4DFFF),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.tune_rounded,
                                      color: Color(0xFF211829),
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      'Haptic intensity',
                                      style: TextStyle(
                                        color: ink,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () => _testVibration(current),
                                    icon: const Icon(Icons.play_arrow_rounded, size: 17),
                                    label: const Text('Test'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF5946C8),
                                      side: BorderSide(
                                        color: dark ? const Color(0xFF514B69) :
                                          const Color(0xFFD8D1EC),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      shape: const StadiumBorder(),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(
                                    child: _NvSlider(
                                      value: current.hapticIntensity * 100,
                                      onChanged: (value) =>
                                          current.setHapticIntensity(value / 100),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${(current.hapticIntensity * 100).round()}%',
                                    style: const TextStyle(
                                      color: Color(0xFF5946C8),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        height: 56,
                        child: FilledButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF211829),
                            foregroundColor: Colors.white,
                            shape: const StadiumBorder(),
                          ),
                          child: const Text(
                            'Done',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  String _rhythmLabel(String value) => switch (value) {
        'staccato' => 'Staccato',
        'heartbeat' => 'Heartbeat',
        'none' => 'Off',
        _ => 'Standard',
      };

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final border = dark ? const Color(0xFF3C374F) : const Color(0xFFE8E2F2);
    final ink = Theme.of(context).colorScheme.onSurface;
    const blue = Color(0xFFD7E4FF);
    const mint = Color(0xFFD4F1E7);
    const yellow = Color(0xFFFFEAA8);
    const pink = Color(0xFFF8DDE9);
    const lavender = Color(0xFFE4DFFF);

    Widget valuePill(String value) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF302D40) : const Color(0xFFF4F0FC),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 135),
            child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: dark ? const Color(0xFFE3DCFF) :
                const Color(0xFF5946C8), fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 5),
          Icon(Icons.chevron_right_rounded,
            color: dark ? const Color(0xFFE3DCFF) : const Color(0xFF5946C8),
            size: 18),
        ],
      ),
    );

    Widget volumeRow(double value, ValueChanged<double> onChanged) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Row(
        children: [
          Icon(Icons.volume_down_rounded,
            color: dark ? Colors.white70 : const Color(0xFF77718F), size: 20),
          const SizedBox(width: 4),
          Expanded(child: _NvSlider(value: value * 100, onChanged: onChanged)),
          const SizedBox(width: 8),
          Text('${(value * 100).round()}%',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
              color: dark ? const Color(0xFFE3DCFF) : const Color(0xFF5946C8))),
        ],
      ),
    );

    Widget previewStrip({required String kind}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        children: [
          _PlayCircle(
            playing: _playing == kind,
            onTap: kind == 'message'
                ? () => _playMessage(settings)
                : () => _playCall(settings),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: kind == 'message'
                ? _SegmentedTones(
                    tones: const ['Drift', 'Pulse', 'Glass', 'Echo'],
                    selectedTone: const ['Drift', 'Pulse', 'Glass', 'Echo']
                      .contains(settings.notificationTone) ? settings.notificationTone : 'Drift',
                    onTone: (tone) async {
                      await settings.setNotificationTone(tone);
                      if (settings.inAppSounds) _playMessage(settings, restart: true);
                    },
                  )
                : Material(
                    color: dark ? const Color(0xFF282438) : const Color(0xFFF6F2FC),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () => _showRingtonePicker(settings),
                      borderRadius: BorderRadius.circular(16),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: Row(
                          children: [
                            Icon(Icons.music_note_rounded,
                              color: dark ? Colors.white70 : const Color(0xFF5946C8), size: 19),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(_selectedRingtoneLabel(settings),
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: ink, fontSize: 13.5,
                                  fontWeight: FontWeight.w700)),
                            ),
                            Icon(Icons.chevron_right_rounded, color: ink, size: 20),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );

    Widget group(List<Widget> children) => Container(
      decoration: BoxDecoration(
        color: NovynTheme.settingsCardSurface(context, lightColor: Colors.white),
        borderRadius: BorderRadius.circular(25),
        border: Border.all(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );

    return Scaffold(
      backgroundColor: NovynTheme.pageBg(context),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 30),
          physics: const BouncingScrollPhysics(),
          children: [
            _ScreenHeader(
              title: 'Sound & vibration',
              onBack: () => Navigator.maybePop(context),
            ),
            const SizedBox(height: 8),
            _sectionHeader('MESSAGES'),
            group([
              _SettingsRow(
                leading: _iconBox(context, Icons.notifications_none_rounded,
                  const Color(0xFF211D35), blue),
                title: 'Message sounds',
                trailing: _purpleSwitch(
                  value: settings.inAppSounds,
                  onChanged: (value) async {
                    if (!value) {
                      await _player.stop();
                      if (mounted) setState(() => _playing = null);
                    }
                    settings.setInAppSounds(value);
                  },
                  context: context,
                ),
              ),
              previewStrip(kind: 'message'),
              volumeRow(settings.messageVolume, (value) {
                settings.setMessageVolume(value / 100);
                if (_playing == 'message') _player.setVolume(value / 100);
              }),
            ]),
            const SizedBox(height: 24),
            _sectionHeader('CALLS'),
            group([
              _SettingsRow(
                leading: _iconBox(context, Icons.phone_outlined,
                  const Color(0xFF211D35), mint),
                title: 'Call sounds',
                trailing: _purpleSwitch(
                  value: settings.callRingtone != 'None',
                  onChanged: (value) => _toggleCallSounds(settings, value),
                  context: context,
                ),
              ),
              _SettingsRow(
                leading: _iconBox(context, Icons.phone_in_talk_rounded,
                  const Color(0xFF211D35), yellow),
                title: 'Ringback',
                trailing: valuePill(_selectedRingtoneLabel(settings)),
                onTap: () => _showRingtonePicker(settings),
              ),
              volumeRow(settings.callVolume, (value) {
                settings.setCallVolume(value / 100);
                if (_playing == 'call') _player.setVolume(value / 100);
              }),
            ]),
            const SizedBox(height: 24),
            _sectionHeader('VIBRATION'),
            group([
              _SettingsRow(
                leading: _iconBox(context, Icons.vibration_rounded,
                  const Color(0xFF211D35), yellow),
                title: 'Vibration rhythm',
                trailing: valuePill(_rhythmLabel(settings.vibrationPattern)),
                onTap: () => _chooseRhythm(settings),
              ),
              _SettingsRow(
                leading: _iconBox(context, Icons.touch_app_outlined,
                  const Color(0xFF211D35), pink),
                title: 'Haptic feedback',
                trailing: _purpleSwitch(
                  value: settings.inAppVibration,
                  onChanged: settings.setInAppVibration,
                  context: context,
                ),
              ),
              _SettingsRow(
                leading: _iconBox(context, Icons.tune_rounded,
                  const Color(0xFF211D35), lavender),
                title: 'Customize haptics',
                trailing: valuePill('${_configuredHaptics(settings)} of 5'),
                onTap: () => _showCustomizeHaptics(settings),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 9),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  static Widget _iconBox(BuildContext context, IconData icon, Color color, Color bg) {
    final iconColor = color;
    final iconBackground = bg;
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: iconBackground,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(icon, color: iconColor, size: 21),
    );
  }

    static Widget _purpleSwitch({
    required bool value,
    required ValueChanged<bool> onChanged,
    required BuildContext context,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Switch.adaptive(
      value: value,
      activeColor: Colors.white,
      activeTrackColor: const Color(0xFFF07832),
      inactiveThumbColor: Colors.white,
      inactiveTrackColor: dark ? const Color(0xFF3B394E) : const Color(0xFFE2E0EC),
      trackOutlineColor: MaterialStateProperty.all(Colors.transparent),
      onChanged: (next) {
        HapticService.vibrate(NovynHapticType.selection);
        onChanged(next);
      },
    );
  }

  static Widget _groupedCard(
    BuildContext context, {
    required Color cardColor,
    required List<Widget> children,
    bool suppressDividerBeforeLast = false,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final border = NovynTheme.settingsCardOutline(context, lightColor: const Color(0xFFE8DED5));
    return Container(
      decoration: BoxDecoration(
        color: NovynTheme.settingsCardSurface(context, lightColor: cardColor),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border),
        boxShadow: dark ? null : [
          BoxShadow(
            color: const Color(0xFF211829).withValues(alpha: .035),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i != children.length - 1 &&
                !(suppressDividerBeforeLast && i == children.length - 2))
              Divider(
                height: 1,
                thickness: 1,
                indent: 68,
                endIndent: 16,
                color: border,
              ),
          ],
        ],
      ),
    );
  }
}

class _ScreenHeader extends StatelessWidget {
  final String title;
  final VoidCallback onBack;

  const _ScreenHeader({required this.title, required this.onBack});

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF211829);

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: Row(
        children: [
          InkWell(
            onTap: () {
              HapticService.vibrate(NovynHapticType.light);
              onBack();
            },
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: NovynTheme.cardBg(context),
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Icon(Icons.arrow_back_ios_new_rounded, color: ink, size: 18),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  final Widget? leading;
  final String title;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SettingsRow({
    this.leading,
    required this.title,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap != null
            ? () {
                HapticService.vibrate(NovynHapticType.selection);
                onTap!();
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ),
      ),
    );
  }
}

class _HapticCategoryRow extends StatelessWidget {
  const _HapticCategoryRow({
    required this.title,
    required this.icon,
    required this.iconBackground,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final IconData icon;
  final Color iconBackground;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: dark ? iconBackground.withValues(alpha: .18) : iconBackground,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: ink, size: 19),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: ink,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Switch.adaptive(
            value: value,
            activeColor: Colors.white,
            activeTrackColor: const Color(0xFFE56B23),
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: dark
                ? const Color(0xFF454252)
                : const Color(0xFFD2CDE1),
            trackOutlineColor: MaterialStateProperty.all(Colors.transparent),
            onChanged: (next) {
              HapticService.vibrate(NovynHapticType.selection);
              onChanged(next);
            },
          ),
        ],
      ),
    );
  }
}

class _PlayCircle extends StatelessWidget {
  final bool playing;
  final VoidCallback onTap;

  const _PlayCircle({required this.playing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          shape: BoxShape.circle,
        ),
        child: Icon(
          playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
          color: Colors.white,
          size: 24,
        ),
      ),
    );
  }
}

class _SegmentedTones extends StatelessWidget {
  final List<String> tones;
  final String selectedTone;
  final ValueChanged<String> onTone;

  const _SegmentedTones({
    required this.tones,
    required this.selectedTone,
    required this.onTone,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: isDark ? .72 : .84),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          for (final tone in tones)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticService.vibrate(NovynHapticType.selection);
                  onTone(tone);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tone == selectedTone ? Theme.of(context).colorScheme.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: tone == selectedTone && !isDark
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    tone,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: tone == selectedTone ? FontWeight.w700 : FontWeight.w500,
                      color: tone == selectedTone ? Colors.white : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NvSlider extends StatelessWidget {
  final double value;
  final ValueChanged<double> onChanged;

  const _NvSlider({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        activeTrackColor: const Color(0xFFF07832),
        inactiveTrackColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        thumbColor: Theme.of(context).colorScheme.primary,
        trackHeight: 5,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
        overlayColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
      ),
      child: Slider(
        value: value.clamp(0, 100),
        min: 0,
        max: 100,
        onChanged: (val) {
          onChanged(val);
        },
      ),
    );
  }
}


class _RhythmOptionCard extends StatelessWidget {
  const _RhythmOptionCard({
    required this.id,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String id;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const artworkInk = Color(0xFF211829);
    return Material(
      color: selected
          ? colors.primary
          : NovynTheme.settingsCardSurface(context, lightColor: Colors.white),
      borderRadius: BorderRadius.circular(21),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(21),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(21),
            border: Border.all(
              color: selected
                  ? colors.primary
                  : NovynTheme.settingsCardOutline(
                      context,
                      lightColor: const Color(0xFFE8DED5),
                    ),
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF6EEE7),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  alignment: Alignment.center,
                  child: _RhythmPatternArtwork(id: id, color: artworkInk),
                ),
              ),
              const SizedBox(height: 9),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: selected ? colors.onPrimary : colors.onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Icon(
                    selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                    color: selected ? colors.onPrimary : colors.onSurfaceVariant,
                    size: 21,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RhythmPatternArtwork extends StatelessWidget {
  const _RhythmPatternArtwork({required this.id, required this.color});

  final String id;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (id == 'none') {
      return Container(
        width: 42,
        height: 4,
        decoration: BoxDecoration(color: color.withValues(alpha: .55), borderRadius: BorderRadius.circular(8)),
      );
    }
    final heights = switch (id) {
      'staccato' => <double>[10, 10, 10, 10, 10, 10, 10],
      'heartbeat' => <double>[25, 11, 25, 11],
      _ => <double>[27, 27, 27, 27],
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (var i = 0; i < heights.length; i++) ...[
          if (i > 0) const SizedBox(width: 7),
          Container(
            width: id == 'staccato' ? 5 : 7,
            height: heights[i],
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
          ),
        ],
      ],
    );
  }
}
