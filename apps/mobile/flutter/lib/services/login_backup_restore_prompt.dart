import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'backup_password_service.dart';
import 'chat_backup_service.dart';
import 'google_drive_backup_service.dart';
import 'socket_service.dart';
import 'package:novyn/widgets/novyn_icon.dart';

/// Checks for and restores a Drive backup before the sign-in screen navigates
/// into the app. This keeps the prompt part of login, not a delayed MainScreen
/// side effect.
class LoginBackupRestorePrompt {
  LoginBackupRestorePrompt._();

  static bool _checking = false;

  static String _preferenceKey(String username) =>
      'novyn_auto_restore_prompt_${username.trim().toLowerCase()}';

  static Future<void> showIfAvailable(BuildContext context) async {
    if (_checking || !context.mounted) return;
    final auth = context.read<AuthService>();
    final username = auth.user?.username.trim() ?? '';
    if (username.isEmpty) return;

    _checking = true;
    try {
      try {
        await _checkAndPrompt(context, auth: auth, username: username);
      } on GoogleDriveBackupException catch (error) {
        if (!context.mounted) return;
        if (_needsDriveReconnect(error)) {
          final reconnect = await _showDriveError(
            context,
            error.message,
            allowReconnect: true,
          );
          if (reconnect && context.mounted) {
            try {
              await GoogleDriveBackupService.switchAccount();
              if (context.mounted) {
                await _checkAndPrompt(context, auth: auth, username: username);
              }
            } on GoogleDriveBackupException catch (retryError) {
              if (context.mounted) {
                await _showDriveError(context, retryError.message);
              }
            } catch (retryError) {
              if (context.mounted) {
                await _showDriveError(
                  context,
                  retryError.toString().replaceFirst('Bad state: ', ''),
                );
              }
            }
          }
        } else {
          await _showDriveError(context, error.message);
        }
      } catch (error) {
        debugPrint('[NovynBackup] Login backup prompt skipped: $error');
        if (context.mounted) {
          await _showDriveError(
            context,
            error.toString().replaceFirst('Bad state: ', ''),
          );
        }
      }
    } finally {
      _checking = false;
    }
  }

  static bool _needsDriveReconnect(GoogleDriveBackupException error) {
    final reason = error.reason.toLowerCase();
    final message = error.message.toLowerCase();
    return error.statusCode == 403 &&
        (reason == 'insufficientpermissions' ||
            reason == 'insufficient_scope' ||
            message.contains('access was not granted'));
  }

  static Future<void> _checkAndPrompt(
    BuildContext context, {
    required AuthService auth,
    required String username,
  }) async {
    final backup = await GoogleDriveBackupService.findAvailableBackup(
      surfacePermissionErrors: true,
    );
    if (!context.mounted || backup == null) return;
    if (auth.user?.username.trim().toLowerCase() != username.toLowerCase()) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    if (!context.mounted) return;
    final preferenceKey = _preferenceKey(username);
    if (prefs.getString(preferenceKey) == backup.fingerprint) return;

    final shouldRestore = await _showBackupFoundDialog(context, backup);
    if (!context.mounted) return;
    if (shouldRestore != true) {
      await prefs.setString(preferenceKey, backup.fingerprint);
      return;
    }

    await _restoreBackup(
      context,
      username: username,
      backup: backup,
      prefs: prefs,
      preferenceKey: preferenceKey,
    );
  }

  static Future<bool?> _showBackupFoundDialog(
    BuildContext context,
    GoogleDriveBackupInfo backup,
  ) {
    return showDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colors = theme.colorScheme;
        final dark = theme.brightness == Brightness.dark;
        final muted = colors.onSurfaceVariant;
        final updated = backup.modifiedAt == null
            ? 'A Novyn backup is available in your connected Google Drive.'
            : 'Last updated ${_formatDate(backup.modifiedAt!)}';

        return PopScope(
          canPop: false,
          child: Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 24),
            child: Container(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: colors.outlineVariant.withValues(alpha: .55),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? .25 : .08),
                    blurRadius: 32,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: NovynIcon(
                      Icons.cloud_download_outlined,
                      color: colors.primary,
                      size: 25,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Your backup is ready',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.35,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    updated,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Restore your chats and messages before entering Novyn. '
                    'Your existing chats on this device will be kept and merged '
                    'with the backup.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: muted,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(false),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(15),
                            ),
                          ),
                          child: const Text('Not now'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: FilledButton.icon(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(true),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(15),
                            ),
                          ),
                          icon: const NovynIcon(Icons.restore_rounded, size: 18),
                          label: const Text('Restore chats'),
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
    );
  }

  static String _formatDate(DateTime value) {
    final date = value.toLocal();
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    return '$day/$month/${date.year}';
  }

  static Future<void> _restoreBackup(
    BuildContext context, {
    required String username,
    required GoogleDriveBackupInfo backup,
    required SharedPreferences prefs,
    required String preferenceKey,
  }) async {
    final auth = context.read<AuthService>();
    final socket = context.read<SocketService>();

    final bytes = await _withProgress(
      context,
      'Downloading encrypted backup',
      () => GoogleDriveBackupService.restore(interactive: false),
    );
    if (!context.mounted) return;
    if (bytes == null || bytes.isEmpty) {
      throw StateError('No Novyn backup was found in that Google Drive account.');
    }
    if (auth.user?.username.trim().toLowerCase() != username.toLowerCase()) {
      throw StateError('Your Novyn account changed. Sign in again before restoring.');
    }

    final encryption = socket.encryption;
    final previousUsernames =
        auth.user?.previousUsernames ?? const <String>[];
    String? password = await BackupPasswordService.read(username);
    Map<String, int>? restoredCounts;

    if (password != null) {
      try {
        restoredCounts = await _withProgress(
          context,
          'Restoring chats and messages',
          () => ChatBackupService.restoreBackupBytes(
            bytes: bytes,
            username: username,
            password: password!,
            encryption: encryption,
            previousUsernames: previousUsernames,
          ),
        );
      } on FormatException catch (error) {
        if (!error.message.toLowerCase().contains('incorrect backup password')) {
          rethrow;
        }
      }
    }

    if (restoredCounts == null) {
      password = await _askBackupPassword(context);
      if (!context.mounted) return;
      if (password == null) {
        await prefs.setString(preferenceKey, backup.fingerprint);
        return;
      }
      restoredCounts = await _withProgress(
        context,
        'Restoring chats and messages',
        () => ChatBackupService.restoreBackupBytes(
          bytes: bytes,
          username: username,
          password: password!,
          encryption: encryption,
          previousUsernames: previousUsernames,
        ),
      );
      await BackupPasswordService.save(username, password);
    }

    if (!context.mounted) return;
    if (auth.user?.username.trim().toLowerCase() != username.toLowerCase()) {
      throw StateError('Your Novyn account changed before the restore completed.');
    }
    await socket.refreshLocalChatPreviews();
    await prefs.setString(preferenceKey, backup.fingerprint);

    if (context.mounted) {
      final counts = restoredCounts ?? const <String, int>{};
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Restored ${counts['messages'] ?? 0} messages and '
              '${counts['chats'] ?? 0} chats.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  static Future<T> _withProgress<T>(
    BuildContext context,
    String label,
    Future<T> Function() action,
  ) async {
    if (!context.mounted) throw StateError('The login screen was closed.');
    final navigator = Navigator.of(context, rootNavigator: true);
    final dialogClosed = showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return PopScope(
          canPop: false,
          child: Dialog(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    try {
      return await action();
    } finally {
      if (navigator.mounted && navigator.canPop()) navigator.pop();
      await dialogClosed;
    }
  }

  static Future<String?> _askBackupPassword(BuildContext context) async {
    final controller = TextEditingController();
    var obscure = true;
    var canSubmit = false;
    try {
      return await showDialog<String>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (dialogContext) {
          return PopScope(
            canPop: false,
            child: StatefulBuilder(
              builder: (context, setDialogState) => AlertDialog(
                title: const Text('Backup password'),
                content: TextField(
                  controller: controller,
                  autofocus: false,
                  obscureText: obscure,
                  textInputAction: TextInputAction.done,
                  onChanged: (value) => setDialogState(
                    () => canSubmit = value.trim().length >= 8,
                  ),
                  onSubmitted: (value) {
                    if (value.trim().length >= 8) {
                      Navigator.of(dialogContext).pop(value);
                    }
                  },
                  decoration: InputDecoration(
                    hintText: 'Enter your backup password',
                    suffixIcon: IconButton(
                      tooltip: obscure ? 'Show password' : 'Hide password',
                      onPressed: () =>
                          setDialogState(() => obscure = !obscure),
                      icon: NovynIcon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(null),
                    child: const Text('Not now'),
                  ),
                  FilledButton(
                    onPressed: canSubmit
                        ? () => Navigator.of(dialogContext).pop(controller.text)
                        : null,
                    child: const Text('Restore'),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      controller.dispose();
    }
  }

  static Future<bool> _showDriveError(
    BuildContext context,
    String message, {
    bool allowReconnect = false,
  }) async {
    if (!context.mounted) return false;
    final reconnect = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: NovynIcon(
          Icons.cloud_off_outlined,
          color: Theme.of(dialogContext).colorScheme.error,
        ),
        title: const Text('Could not check Google Drive'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Continue to Novyn'),
          ),
          if (allowReconnect)
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Reconnect Drive'),
            ),
        ],
      ),
    );
    return reconnect == true;
  }
}
