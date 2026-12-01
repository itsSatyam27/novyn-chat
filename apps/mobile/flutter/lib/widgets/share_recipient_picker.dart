import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:provider/provider.dart';

import '../models/chat_preview.dart';
import '../models/user_model.dart';
import '../services/api_service.dart';
import '../services/friend_service.dart';
import '../services/settings_service.dart';
import '../services/socket_service.dart';
import '../widgets/user_avatar.dart';
import '../services/incoming_share_service.dart';

Future<void> showIncomingSharePicker(
  BuildContext context,
  IncomingSharePayload payload,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ShareRecipientPickerSheet(payload: payload),
  );
}

class _ShareDestination {
  const _ShareDestination({
    required this.key,
    required this.peer,
    required this.targetId,
    required this.isGroup,
    this.lastMessage = '',
  });

  final String key;
  final UserModel peer;
  final String targetId;
  final bool isGroup;
  final String lastMessage;

  String get displayName =>
      peer.name.trim().isNotEmpty ? peer.name.trim() : peer.username;
}

class _ShareRecipientPickerSheet extends StatefulWidget {
  const _ShareRecipientPickerSheet({required this.payload});

  final IncomingSharePayload payload;

  @override
  State<_ShareRecipientPickerSheet> createState() =>
      _ShareRecipientPickerSheetState();
}

class _ShareRecipientPickerSheetState
    extends State<_ShareRecipientPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _selected = <String>{};
  String _query = '';
  bool _sending = false;
  int _sentRecipients = 0;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<_ShareDestination> _buildDestinations(BuildContext context) {
    final socket = context.watch<SocketService>();
    final friends = context.read<FriendService>();
    final result = <String, _ShareDestination>{};

    // Existing conversations are listed first, preserving their recent order
    // and including group chats as share destinations.
    for (final ChatPreview chat in socket.conversations) {
      final peer = chat.peer;
      final username = peer.username.trim();
      final targetId = chat.isGroup
          ? (chat.peerUid.trim().isNotEmpty
              ? chat.peerUid.trim()
              : (peer.uid.trim().isNotEmpty ? peer.uid.trim() : username))
          : (peer.uid.trim().isNotEmpty ? peer.uid.trim() : username);
      if (targetId.isEmpty) continue;
      final key = chat.isGroup
          ? 'group:${targetId.toLowerCase()}'
          : 'user:${username.toLowerCase()}';
      result.putIfAbsent(
        key,
        () => _ShareDestination(
          key: key,
          peer: peer,
          targetId: targetId,
          isGroup: chat.isGroup,
          lastMessage: chat.lastMessage,
        ),
      );
    }

    final cached = friends.cachedFriends;
    final contactList = socket.contacts.friends.isNotEmpty
        ? socket.contacts.friends
        : (cached ?? const <UserModel>[]);
    for (final UserModel peer in contactList) {
      final username = peer.username.trim();
      if (username.isEmpty) continue;
      final key = 'user:${username.toLowerCase()}';
      result.putIfAbsent(
        key,
        () => _ShareDestination(
          key: key,
          peer: peer,
          targetId: peer.uid.trim().isNotEmpty ? peer.uid.trim() : username,
          isGroup: false,
        ),
      );
    }
    return result.values.toList(growable: false);
  }

  String _mimeForFile(String filename, String fallback) {
    if (fallback.isNotEmpty &&
        fallback != 'application/octet-stream' &&
        fallback != '*/*') {
      return fallback;
    }
    final name = filename.toLowerCase();
    if (name.endsWith('.pdf')) return 'application/pdf';
    if (name.endsWith('.doc')) return 'application/msword';
    if (name.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (name.endsWith('.xls')) return 'application/vnd.ms-excel';
    if (name.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (name.endsWith('.txt')) return 'text/plain';
    if (name.endsWith('.csv')) return 'text/csv';
    if (name.endsWith('.zip')) return 'application/zip';
    if (name.endsWith('.mp3')) return 'audio/mpeg';
    if (name.endsWith('.m4a')) return 'audio/mp4';
    if (name.endsWith('.wav')) return 'audio/wav';
    if (name.endsWith('.ogg')) return 'audio/ogg';
    if (name.endsWith('.mp4')) return 'video/mp4';
    if (name.endsWith('.mov')) return 'video/quicktime';
    if (name.endsWith('.webm')) return 'video/webm';
    if (name.endsWith('.heic')) return 'image/heic';
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.gif')) return 'image/gif';
    if (name.endsWith('.jpg') || name.endsWith('.jpeg')) return 'image/jpeg';
    return fallback.isNotEmpty ? fallback : 'application/octet-stream';
  }

  Future<void> _sendToSelected(
    List<_ShareDestination> destinations,
  ) async {
    if (_sending || _selected.isEmpty) return;
    final selected = destinations
        .where((destination) => _selected.contains(destination.key))
        .toList(growable: false);
    if (selected.isEmpty) return;

    setState(() {
      _sending = true;
      _sentRecipients = 0;
    });

    try {
      if (widget.payload.errors.isNotEmpty) {
        throw StateError(widget.payload.errors.map((item) => item.text).join('\n'));
      }
      final socket = context.read<SocketService>();
      final settings = context.read<SettingsService>();
      final files = widget.payload.files;
      final text = widget.payload.text.trim();

      for (final destination in selected) {
        var captionSent = false;

        if (files.isEmpty && text.isNotEmpty) {
          await socket.sendMessage(
            text,
            destination.targetId,
            isGroup: destination.isGroup,
          );
          captionSent = true;
        }

        for (final item in files) {
          final path = item.path;
          if (path == null || path.isEmpty) {
            throw StateError('A shared file could not be opened.');
          }
          final file = File(path);
          if (!await file.exists()) {
            throw StateError('${item.name.isEmpty ? 'A shared file' : item.name} is no longer available.');
          }

          var bytes = Uint8List.fromList(await file.readAsBytes());
          if (bytes.isEmpty) {
            throw StateError('The shared file is empty.');
          }
          if (bytes.length > 15 * 1024 * 1024) {
            throw StateError('Files must be smaller than 15 MB.');
          }

          var filename = item.name.trim().isNotEmpty
              ? item.name.trim()
              : file.uri.pathSegments.last;
          var mime = _mimeForFile(filename, item.mimeType);

          // Match Novyn's existing attachment pipeline: apply the account's
          // photo-quality setting before encryption and upload.
          if (mime.startsWith('image/') &&
              !filename.toLowerCase().endsWith('.gif')) {
            final quality = settings.photoQuality;
            final jpegQuality = quality == 'low'
                ? 55
                : quality == 'medium'
                    ? 75
                    : 90;
            final compressed = await FlutterImageCompress.compressWithList(
              bytes,
              minWidth: quality == 'low' ? 1280 : 1920,
              minHeight: quality == 'low' ? 1280 : 1920,
              quality: jpegQuality,
              format: CompressFormat.jpeg,
            );
            if (compressed.isNotEmpty) {
              bytes = compressed;
              final dot = filename.lastIndexOf('.');
              final stem = dot > 0 ? filename.substring(0, dot) : filename;
              filename = '$stem.jpg';
              mime = 'image/jpeg';
            }
          }

          final originalSize = bytes.length;
          var uploadBytes = bytes;
          final encryptionMetadata = <String, dynamic>{};
          if (!destination.isGroup) {
            final prepared = await socket.prepareEncryptedAttachment(
              bytes,
              destination.targetId,
            );
            uploadBytes = prepared['bytes'] as Uint8List;
            encryptionMetadata.addAll(
              Map<String, dynamic>.from(prepared['metadata'] as Map),
            );
          }

          if (uploadBytes.length > 15 * 1024 * 1024) {
            throw StateError('The encrypted file exceeds Novyn’s 15 MB limit.');
          }

          final url = await ApiService.uploadMedia(
            uploadBytes,
            filename,
            mime,
          );
          if (url == null || url.isEmpty) {
            throw StateError('Could not upload $filename.');
          }

          final kind = mime.startsWith('image/')
              ? 'image'
              : mime.startsWith('video/')
                  ? 'video'
                  : mime.startsWith('audio/')
                      ? 'audio'
                      : 'file';

          await socket.sendMessage(
            !captionSent ? text : '',
            destination.targetId,
            attachment: {
              'url': url,
              'name': filename,
              'mime': mime,
              'size': originalSize,
              'kind': kind,
              ...encryptionMetadata,
            },
            isGroup: destination.isGroup,
          );
          captionSent = true;
        }

        // If the first file failed before its caption could be attached, the
        // exception above stops this recipient and reports the failure.
        _sentRecipients++;
        if (mounted) setState(() {});
      }

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            selected.length == 1
                ? 'Shared to ${selected.first.displayName}'
                : 'Shared to ${selected.length} chats',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is StateError
                ? error.message.toString()
                : 'Could not share this content: $error',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _buildSharePreview(ThemeData theme) {
    final text = widget.payload.text.trim();
    final files = widget.payload.files;
    final errors = widget.payload.errors;
    final scheme = theme.colorScheme;

    if (text.isEmpty && files.isEmpty && errors.isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(18, 8, 18, 14),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.primary.withValues(alpha: .12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (text.isNotEmpty) ...[
            Text(
              text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 13,
                height: 1.35,
              ),
            ),
            if (files.isNotEmpty) const SizedBox(height: 10),
          ],
          if (errors.isNotEmpty) ...[
            for (final item in errors)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(Icons.error_outline_rounded, size: 17, color: scheme.error),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        item.text,
                        style: TextStyle(color: scheme.error, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (files.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: files.map((item) {
                final isImage = item.mimeType.startsWith('image/');
                return Container(
                  constraints: const BoxConstraints(maxWidth: 210),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isImage && item.path != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(7),
                          child: Image.file(
                            File(item.path!),
                            width: 32,
                            height: 32,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Icon(
                              Icons.image_outlined,
                              color: scheme.primary,
                              size: 20,
                            ),
                          ),
                        )
                      else
                        Icon(
                          item.mimeType.startsWith('video/')
                              ? Icons.movie_outlined
                              : item.mimeType.startsWith('audio/')
                                  ? Icons.audio_file_outlined
                                  : Icons.insert_drive_file_outlined,
                          color: scheme.primary,
                          size: 20,
                        ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          item.name.isNotEmpty ? item.name : 'Attachment',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mediaSize = MediaQuery.sizeOf(context);
    final destinations = _buildDestinations(context);
    final normalizedQuery = _query.trim().toLowerCase();
    final filtered = destinations.where((destination) {
      return normalizedQuery.isEmpty ||
          destination.displayName.toLowerCase().contains(normalizedQuery) ||
          destination.peer.username.toLowerCase().contains(normalizedQuery);
    }).toList(growable: false);

    return PopScope(
      canPop: !_sending,
      child: Container(
        height: mediaSize.height * .88,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.onSurfaceVariant.withValues(alpha: .35),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 17, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Share to Novyn',
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.35,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Choose one or more chats',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _sending ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            _buildSharePreview(theme),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: TextField(
                controller: _searchController,
                onChanged: (value) => setState(() => _query = value),
                enabled: !_sending,
                decoration: InputDecoration(
                  hintText: 'Search people or groups',
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: scheme.surfaceContainerHighest.withValues(alpha: .55),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Text(
                          destinations.isEmpty
                              ? 'No buddies or chats to share with yet.'
                              : 'No matches found.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 1,
                        indent: 66,
                        color: scheme.outlineVariant.withValues(alpha: .45),
                      ),
                      itemBuilder: (context, index) {
                        final destination = filtered[index];
                        final selected = _selected.contains(destination.key);
                        return ListTile(
                          enabled: !_sending,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          leading: Stack(
                            children: [
                              UserAvatar(
                                name: destination.displayName,
                                photoUrl: destination.peer.photoUrl,
                                radius: 23,
                                isOnline: destination.peer.isOnline,
                                presence: destination.peer.status,
                                showOnlineIndicator: !destination.isGroup,
                              ),
                              if (destination.isGroup)
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Container(
                                    width: 18,
                                    height: 18,
                                    decoration: BoxDecoration(
                                      color: scheme.primary,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: scheme.surface, width: 2),
                                    ),
                                    child: const Icon(
                                      Icons.group_rounded,
                                      color: Colors.white,
                                      size: 10,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          title: Text(
                            destination.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            destination.isGroup
                                ? 'Group'
                                : destination.lastMessage.trim().isNotEmpty
                                    ? destination.lastMessage
                                    : '@${destination.peer.username}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          trailing: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: selected ? scheme.primary : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: selected
                                    ? scheme.primary
                                    : scheme.outline,
                                width: 1.5,
                              ),
                            ),
                            child: selected
                                ? Icon(
                                    Icons.check_rounded,
                                    color: scheme.onPrimary,
                                    size: 17,
                                  )
                                : null,
                          ),
                          onTap: _sending
                              ? null
                              : () {
                                  setState(() {
                                    if (selected) {
                                      _selected.remove(destination.key);
                                    } else {
                                      _selected.add(destination.key);
                                    }
                                  });
                                },
                        );
                      },
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: _sending || _selected.isEmpty || widget.payload.errors.isNotEmpty
                        ? null
                        : () => _sendToSelected(destinations),
                    icon: _sending
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 18),
                    label: Text(
                      _sending
                          ? 'Sending to $_sentRecipients/${_selected.length}…'
                          : 'Send to ${_selected.length}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
