import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/user_model.dart';
import '../services/api_service.dart';
import '../services/friend_service.dart';
import '../services/incoming_share_service.dart';
import '../services/settings_service.dart';
import '../services/socket_service.dart';
import '../widgets/user_avatar.dart';
import '../widgets/rich_link_preview_card.dart';
import 'package:novyn/widgets/novyn_icon.dart';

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

/// Display-friendly information for the item being shared. The original URL
/// remains untouched in [IncomingSharePayload.text] and is what gets sent.
class SharePreviewPresentation {
  const SharePreviewPresentation({
    required this.title,
    required this.subtitle,
    required this.icon,
    this.url,
    this.filePath,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final String? url;
  final String? filePath;
}

SharePreviewPresentation sharePreviewPresentationFor(
  IncomingSharePayload payload,
) {
  final text = payload.text.trim();
  final urlMatch = RegExp(r'https?://[^\s]+', caseSensitive: false)
      .firstMatch(text);

  if (urlMatch != null) {
    var rawUrl = urlMatch.group(0) ?? '';
    rawUrl = rawUrl.replaceFirst(RegExp(r'[.,!?;:)\]]+$'), '');
    final uri = Uri.tryParse(rawUrl);
    final host = (uri?.host ?? '').toLowerCase().replaceFirst(
          RegExp(r'^www\.'),
          '',
        );
    if (uri != null && host.isNotEmpty) {
      final path = uri.path.toLowerCase();
      var title = 'Shared link';
      if (host.contains('instagram.com')) {
        title = path.contains('/reel/')
            ? 'Instagram reel'
            : path.contains('/stories/')
                ? 'Instagram story'
                : 'Instagram post';
      } else if (host.contains('youtube.com') || host == 'youtu.be') {
        title = 'YouTube video';
      } else if (host.contains('facebook.com') || host == 'fb.watch') {
        title = 'Facebook link';
      } else if (host.contains('twitter.com') || host == 'x.com') {
        title = 'Post';
      }
      return SharePreviewPresentation(
        title: title,
        subtitle: host,
        icon: Icons.link_rounded,
        url: rawUrl,
      );
    }
  }

  if (payload.files.isNotEmpty) {
    if (payload.files.length > 1) {
      return SharePreviewPresentation(
        title: payload.files.length.toString() + ' attachments',
        subtitle: 'Ready to share',
        icon: Icons.attach_file_rounded,
      );
    }
    final item = payload.files.first;
    final mime = item.mimeType.toLowerCase();
    if (mime.startsWith('image/')) {
      return SharePreviewPresentation(
        title: 'Photo',
        subtitle: item.name.isNotEmpty ? item.name : 'Image',
        icon: Icons.image_outlined,
        filePath: item.path,
      );
    }
    if (mime.startsWith('video/')) {
      return SharePreviewPresentation(
        title: 'Video',
        subtitle: item.name.isNotEmpty ? item.name : 'Video attachment',
        icon: Icons.movie_outlined,
        filePath: item.path,
      );
    }
    if (mime.startsWith('audio/')) {
      return SharePreviewPresentation(
        title: 'Audio',
        subtitle: item.name.isNotEmpty ? item.name : 'Audio attachment',
        icon: Icons.audio_file_outlined,
        filePath: item.path,
      );
    }
    return SharePreviewPresentation(
      title: 'File',
      subtitle: item.name.isNotEmpty ? item.name : 'Document attachment',
      icon: Icons.insert_drive_file_outlined,
      filePath: item.path,
    );
  }

  if (text.isNotEmpty) {
    return SharePreviewPresentation(
      title: 'Shared text',
      subtitle: text.replaceAll(RegExp(r'\s+'), ' '),
      icon: Icons.notes_rounded,
    );
  }

  return const SharePreviewPresentation(
    title: 'Shared content',
    subtitle: 'Choose who gets it',
    icon: Icons.share_rounded,
  );
}

class _ShareDestination {
  const _ShareDestination({
    required this.key,
    required this.peer,
    required this.targetId,
    required this.isGroup,
  });

  final String key;
  final UserModel peer;
  final String targetId;
  final bool isGroup;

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
  final TextEditingController _captionController = TextEditingController();
  final Set<String> _selected = <String>{};
  String _query = '';
  bool _sending = false;
  int _sentRecipients = 0;

  @override
  void dispose() {
    _searchController.dispose();
    _captionController.dispose();
    super.dispose();
  }

  List<_ShareDestination> _buildBuddies(BuildContext context) {
    final socket = context.watch<SocketService>();
    final friends = context.read<FriendService>();
    final cached = friends.cachedFriends;
    final contactList = socket.contacts.friends.isNotEmpty
        ? socket.contacts.friends
        : (cached ?? const <UserModel>[]);

    final result = <String, _ShareDestination>{};
    for (final UserModel peer in contactList) {
      final username = peer.username.trim();
      if (username.isEmpty) continue;
      final key = 'user:' + username.toLowerCase();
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

    // Keep the picker useful during initial contact-cache hydration. Once the
    // friend list is available, it remains the source of truth for Buddies.
    if (result.isEmpty) {
      for (final chat in socket.conversations) {
        if (chat.isGroup) continue;
        final peer = chat.peer;
        final username = peer.username.trim();
        if (username.isEmpty) continue;
        final key = 'user:' + username.toLowerCase();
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
    }

    return result.values.toList(growable: false);
  }

  List<_ShareDestination> _buildGroups(BuildContext context) {
    final socket = context.watch<SocketService>();
    final result = <String, _ShareDestination>{};
    for (final chat in socket.conversations) {
      if (!chat.isGroup) continue;
      final peer = chat.peer;
      final username = peer.username.trim();
      final targetId = chat.peerUid.trim().isNotEmpty
          ? chat.peerUid.trim()
          : peer.uid.trim().isNotEmpty
              ? peer.uid.trim()
              : username;
      if (targetId.isEmpty) continue;
      final key = 'group:' + targetId.toLowerCase();
      result.putIfAbsent(
        key,
        () => _ShareDestination(
          key: key,
          peer: peer,
          targetId: targetId,
          isGroup: true,
        ),
      );
    }
    return result.values.toList(growable: false);
  }

  List<_ShareDestination> _buildRecent(
    BuildContext context,
    List<_ShareDestination> buddies,
  ) {
    final socket = context.watch<SocketService>();
    final buddyByKey = <String, _ShareDestination>{
      for (final buddy in buddies) buddy.key: buddy,
    };
    final recent = <String, _ShareDestination>{};
    for (final chat in socket.conversations) {
      if (chat.isGroup) continue;
      final key = 'user:' + chat.peer.username.trim().toLowerCase();
      final buddy = buddyByKey[key];
      if (buddy != null) recent.putIfAbsent(key, () => buddy);
      if (recent.length >= 12) break;
    }
    return recent.values.toList(growable: false);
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
        throw StateError(
          widget.payload.errors.map((item) => item.text).join('\n'),
        );
      }
      final socket = context.read<SocketService>();
      final settings = context.read<SettingsService>();
      final files = widget.payload.files;
      final sharedText = widget.payload.text.trim();
      final optionalCaption = _captionController.text.trim();
      final text = <String>[
        if (optionalCaption.isNotEmpty) optionalCaption,
        if (sharedText.isNotEmpty) sharedText,
      ].join('\n');

      if (files.isEmpty && text.isEmpty) {
        throw StateError('There is no content to share.');
      }

      for (final destination in selected) {
        var captionSent = false;

        if (files.isEmpty) {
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
            throw StateError(
              (item.name.isEmpty ? 'A shared file' : item.name) +
                  ' is no longer available.',
            );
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
              filename = stem + '.jpg';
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
            throw StateError(
              'The encrypted file exceeds Novyn’s 15 MB limit.',
            );
          }

          final url = await ApiService.uploadMedia(
            uploadBytes,
            filename,
            mime,
          );
          if (url == null || url.isEmpty) {
            throw StateError('Could not upload ' + filename + '.');
          }

          final kind = mime.startsWith('image/')
              ? 'image'
              : mime.startsWith('video/')
                  ? 'video'
                  : mime.startsWith('audio/')
                      ? 'audio'
                      : 'file';

          await socket.sendMessage(
            captionSent ? '' : text,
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
                ? 'Shared to ' + selected.first.displayName
                : 'Shared to ' + selected.length.toString() + ' chats',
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
                : 'Could not share this content: ' + error.toString(),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _toggleDestination(_ShareDestination destination) {
    if (_sending) return;
    setState(() {
      if (_selected.contains(destination.key)) {
        _selected.remove(destination.key);
      } else {
        _selected.add(destination.key);
      }
    });
  }

  Widget _buildSharePreview(
    ThemeData theme,
    SharePreviewPresentation preview,
  ) {
    final scheme = theme.colorScheme;

    // Keep share content informative but compact: recipient selection is the
    // primary task here. The rich OG card remains available in chat bubbles.
    if (preview.url != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: Material(
          color: scheme.primary.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            onTap: () async {
              final uri = Uri.tryParse(preview.url!);
              if (uri != null &&
                  (uri.scheme == 'http' || uri.scheme == 'https')) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    alignment: Alignment.center,
                    child: NovynIcon(
                      Icons.link_rounded,
                      color: scheme.onPrimary,
                      size: 23,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          preview.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          preview.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  NovynIcon(
                    Icons.open_in_new_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    Widget leading = NovynIcon(
      preview.icon,
      color: scheme.onPrimary,
      size: 30,
    );

    if (preview.filePath != null &&
        preview.icon == Icons.image_outlined) {
      leading = ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Image.file(
          File(preview.filePath!),
          width: 76,
          height: 76,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => NovynIcon(
            preview.icon,
            color: scheme.onPrimary,
            size: 30,
          ),
        ),
      );
    } else if (preview.filePath != null) {
      leading = NovynIcon(
        preview.icon,
        color: scheme.onPrimary,
        size: 30,
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 15, 20, 18),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        children: [
          Container(
            width: 76,
            height: 76,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(20),
            ),
            child: leading,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  preview.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  preview.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 14,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentAvatar(
    _ShareDestination destination,
    ColorScheme scheme,
  ) {
    final selected = _selected.contains(destination.key);
    return SizedBox(
      width: 76,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _sending ? null : () => _toggleDestination(destination),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 66,
              height: 66,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? scheme.primary : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                    child: UserAvatar(
                      name: destination.displayName,
                      photoUrl: destination.peer.photoUrl,
                      radius: 28,
                      isOnline: destination.peer.isOnline,
                      presence: destination.peer.status,
                      showOnlineIndicator: false,
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: scheme.surface, width: 2),
                        ),
                        child: NovynIcon(
                          Icons.check_rounded,
                          color: scheme.onPrimary,
                          size: 15,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Text(
              destination.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDestinationTile(
    _ShareDestination destination,
    ColorScheme scheme,
  ) {
    final selected = _selected.contains(destination.key);
    final preview = sharePreviewPresentationFor(widget.payload);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? scheme.primary.withValues(alpha: .09)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: _sending ? null : () => _toggleDestination(destination),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: selected
                  ? Border.all(
                      color: scheme.primary.withValues(alpha: .08),
                    )
                  : null,
            ),
            child: Row(
              children: [
                UserAvatar(
                  name: destination.displayName,
                  photoUrl: destination.peer.photoUrl,
                  radius: 27,
                  isOnline: destination.peer.isOnline,
                  presence: destination.peer.status,
                  showOnlineIndicator: !destination.isGroup,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        destination.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        destination.isGroup ? 'Group chat' : preview.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 25,
                  height: 25,
                  decoration: BoxDecoration(
                    color: selected ? scheme.primary : Colors.transparent,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected ? scheme.primary : scheme.outline,
                      width: 1.6,
                    ),
                  ),
                  child: selected
                      ? NovynIcon(
                          Icons.check_rounded,
                          color: scheme.onPrimary,
                          size: 17,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeading(String text, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mediaSize = MediaQuery.sizeOf(context);
    final buddies = _buildBuddies(context);
    final groups = _buildGroups(context);
    final recent = _buildRecent(context, buddies);
    final allDestinations = <_ShareDestination>[...buddies, ...groups];

    _ShareDestination? selectedDestination;
    if (_selected.length == 1) {
      for (final destination in allDestinations) {
        if (_selected.contains(destination.key)) {
          selectedDestination = destination;
          break;
        }
      }
    }
    final selectionLabel = _selected.isEmpty
        ? 'Send'
        : _selected.length == 1
            ? (selectedDestination == null
                ? 'Send'
                : 'Send to ${selectedDestination.displayName}')
            : 'Send to ${_selected.length}';
    final normalizedQuery = _query.trim().toLowerCase();

    final filteredBuddies = buddies.where((destination) {
      return normalizedQuery.isEmpty ||
          destination.displayName.toLowerCase().contains(normalizedQuery) ||
          destination.peer.username.toLowerCase().contains(normalizedQuery);
    }).toList(growable: false);
    final filteredGroups = groups.where((destination) {
      return normalizedQuery.isEmpty ||
          destination.displayName.toLowerCase().contains(normalizedQuery);
    }).toList(growable: false);

    final preview = sharePreviewPresentationFor(widget.payload);

    return PopScope(
      canPop: !_sending,
      child: Container(
        height: mediaSize.height * .94,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(34)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 42,
              height: 5,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: .22),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 18, 0),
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
                            fontSize: 25,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.55,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Pick who gets it',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Material(
                    color: scheme.primary.withValues(alpha: .08),
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: 'Close',
                      onPressed: _sending ? null : () => Navigator.pop(context),
                      icon: NovynIcon(
                        Icons.close_rounded,
                        color: scheme.onSurface,
                        size: 25,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _buildSharePreview(theme, preview),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 5),
              child: SizedBox(
                height: 58,
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value),
                  enabled: !_sending,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search people or groups',
                    hintStyle: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 16,
                    ),
                    prefixIcon: NovynIcon(
                      Icons.search_rounded,
                      color: scheme.onSurfaceVariant,
                      size: 25,
                    ),
                    filled: true,
                    fillColor: scheme.primary.withValues(alpha: .07),
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(34),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(34),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(34),
                      borderSide: BorderSide(
                        color: scheme.primary.withValues(alpha: .35),
                        width: 1.3,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_query.trim().isEmpty && recent.isNotEmpty) ...[
              _buildSectionHeading('Recent', scheme),
              SizedBox(
                height: 104,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  itemCount: recent.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) =>
                      _buildRecentAvatar(recent[index], scheme),
                ),
              ),
            ],
            Expanded(
              child: (filteredBuddies.isEmpty && filteredGroups.isEmpty)
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(26),
                        child: Text(
                          buddies.isEmpty && groups.isEmpty
                              ? 'No buddies to share with yet.'
                              : 'No matches found.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  : ListView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                      children: [
                        if (filteredBuddies.isNotEmpty) ...[
                          _buildSectionHeading(
                            'Buddies',
                            scheme,
                          ),
                          for (final destination in filteredBuddies)
                            _buildDestinationTile(destination, scheme),
                        ],
                        if (filteredGroups.isNotEmpty) ...[
                          _buildSectionHeading('Groups', scheme),
                          for (final destination in filteredGroups)
                            _buildDestinationTile(destination, scheme),
                        ],
                      ],
                    ),
            ),
            Container(
              decoration: BoxDecoration(
                color: scheme.surface,
                border: Border(
                  top: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: .45),
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 58,
                        child: TextField(
                          controller: _captionController,
                          enabled: !_sending,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            hintText: 'Add a message (optional)',
                            hintStyle: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 15,
                            ),
                            filled: true,
                            fillColor: scheme.primary.withValues(alpha: .07),
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 18),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(32),
                              borderSide: BorderSide.none,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(32),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 62,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: scheme.primary,
                            foregroundColor: scheme.onPrimary,
                            shape: const StadiumBorder(),
                          ),
                          onPressed: _sending ||
                                  _selected.isEmpty ||
                                  widget.payload.errors.isNotEmpty
                              ? null
                              : () => _sendToSelected(allDestinations),
                          icon: _sending
                              ? SizedBox(
                                  width: 19,
                                  height: 19,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: scheme.onPrimary,
                                  ),
                                )
                              : const NovynIcon(Icons.send_rounded, size: 21),
                          label: Text(
                            _sending
                                ? 'Sending to ' +
                                    _sentRecipients.toString() +
                                    '/' +
                                    _selected.length.toString() +
                                    '…'
                                : selectionLabel,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      ),
                    ],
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
