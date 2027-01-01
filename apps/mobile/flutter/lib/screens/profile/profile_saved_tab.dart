import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../models/chat_models.dart';
import '../../models/user_model.dart';
import '../../services/hybrid_db_service.dart';
import '../../services/saved_items_service.dart';
import '../../theme/novyn_theme.dart';
import '../../widgets/novyn_page_route.dart';
import '../chats/chat_detail_screen.dart';
import 'package:novyn/widgets/novyn_icon.dart';

enum _SavedFilter { all, chats, media, links, docs }
enum _SavedKind { chat, media, link, doc }

class _SavedEntry {
  const _SavedEntry(this.reference, this.message);

  final SavedMessageReference reference;
  final Message message;

  String get text {
    final value = message.text.trim();
    if (value.isNotEmpty && value != '?? Encrypted message' &&
        value != '🔒 Encrypted message') {
      return value;
    }
    final attachment = message.attachment;
    if (attachment != null) {
      return attachment['name']?.toString().trim().isNotEmpty == true
          ? attachment['name'].toString().trim()
          : 'Attachment';
    }
    return message.isEncrypted ? 'Encrypted message' : 'Message';
  }

  String get mime =>
      message.attachment?['mime']?.toString().toLowerCase() ?? '';

  String get attachmentKind =>
      message.attachment?['kind']?.toString().toLowerCase() ?? '';

  _SavedKind get kind {
    if (attachmentKind == 'image' ||
        attachmentKind == 'video' ||
        mime.startsWith('image/') ||
        mime.startsWith('video/')) {
      return _SavedKind.media;
    }
    if (_firstUrl(text) != null) return _SavedKind.link;
    if (message.attachment != null) {
      return _SavedKind.doc;
    }
    return _SavedKind.chat;
  }

  String? get url => _firstUrl(text);

  static String? _firstUrl(String value) {
    final match = RegExp(r'https?://[^\s]+', caseSensitive: false)
        .firstMatch(value);
    if (match == null) return null;
    return match.group(0)?.replaceFirst(RegExp(r'[),.?!]+$'), '');
  }

  String get linkHost {
    final value = url;
    if (value == null) return '';
    return Uri.tryParse(value)?.host.replaceFirst(RegExp(r'^www\.'), '') ??
        value;
  }

  String get title {
    if (kind == _SavedKind.doc) {
      final name = message.attachment?['name']?.toString().trim() ?? '';
      return name.isEmpty ? 'Document' : name;
    }
    if (kind == _SavedKind.link) {
      final withoutUrl = text.replaceAll(url ?? '', '').trim();
      return withoutUrl.isEmpty ? linkHost : withoutUrl;
    }
    return text;
  }

  String get chatName {
    final value = reference.peerName.trim();
    return value.isEmpty ? reference.peerUsername : value;
  }
}

class ProfileSavedTab extends StatefulWidget {
  const ProfileSavedTab({super.key, required this.username});

  final String username;

  @override
  State<ProfileSavedTab> createState() => _ProfileSavedTabState();
}

class _ProfileSavedTabState extends State<ProfileSavedTab> {
  final TextEditingController _searchController = TextEditingController();
  List<_SavedEntry> _entries = const [];
  bool _loading = true;
  String _search = '';
  _SavedFilter _filter = _SavedFilter.all;

  @override
  void initState() {
    super.initState();
    SavedItemsService.revision.addListener(_handleSavedItemsChanged);
    unawaited(_loadSavedItems());
  }

  void _handleSavedItemsChanged() {
    if (mounted) unawaited(_loadSavedItems());
  }

  @override
  void didUpdateWidget(covariant ProfileSavedTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.username != widget.username) {
      unawaited(_loadSavedItems());
    }
  }

  @override
  void dispose() {
    SavedItemsService.revision.removeListener(_handleSavedItemsChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedItems() async {
    setState(() => _loading = true);
    final references = await SavedItemsService.load(widget.username);
    final loaded = await Future.wait(references.map((reference) async {
      final message = await HybridDbService.getMessageById(reference.messageId);
      if (message == null) return null;
      return _SavedEntry(reference, message);
    }));
    if (!mounted) return;
    final entries = loaded.whereType<_SavedEntry>().toList()
      ..sort((a, b) => b.reference.savedAt.compareTo(a.reference.savedAt));
    setState(() {
      _entries = List<_SavedEntry>.unmodifiable(entries);
      _loading = false;
    });
  }

  List<_SavedEntry> get _filteredEntries {
    final query = _search.trim().toLowerCase();
    return _entries.where((entry) {
      final inFilter = switch (_filter) {
        _SavedFilter.all => true,
        _SavedFilter.chats => entry.kind == _SavedKind.chat,
        _SavedFilter.media => entry.kind == _SavedKind.media,
        _SavedFilter.links => entry.kind == _SavedKind.link,
        _SavedFilter.docs => entry.kind == _SavedKind.doc,
      };
      if (!inFilter) return false;
      if (query.isEmpty) return true;
      return entry.title.toLowerCase().contains(query) ||
          entry.text.toLowerCase().contains(query) ||
          entry.chatName.toLowerCase().contains(query) ||
          entry.linkHost.toLowerCase().contains(query);
    }).toList(growable: false);
  }

  Future<void> _openEntry(_SavedEntry entry) async {
    final reference = entry.reference;
    final peerUsername = reference.peerUsername.isNotEmpty
        ? reference.peerUsername
        : (reference.isGroup ? reference.chatId : reference.chatId);
    final peer = UserModel(
      uid: reference.peerUid.isNotEmpty ? reference.peerUid : peerUsername,
      name: reference.peerName.isNotEmpty
          ? reference.peerName
          : peerUsername,
      username: peerUsername,
      email: '',
      bio: '',
      createdAt: DateTime.now(),
      photoUrl: reference.peerPhotoUrl,
    );
    await Navigator.of(context).push<void>(
      NovynPageRoute<void>(
        child: ChatDetailScreen(
          peer: peer,
          isGroup: reference.isGroup,
          initialMessageId: reference.messageId,
        ),
        chatPage: true,
      ),
    );
    if (mounted) await _loadSavedItems();
  }

  Future<void> _removeEntry(_SavedEntry entry) async {
    final colors = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove saved item?'),
        content: const Text(
          'This removes the item from Saved. The original chat message stays unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Remove', style: TextStyle(color: colors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await SavedItemsService.remove(widget.username, entry.reference);
    await _loadSavedItems();
  }

  String _dateLabel(DateTime value) {
    final date = value.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    if (now.difference(day).inDays < 7) return days[date.weekday - 1];
    return '${date.day} ${_month(date.month)}';
  }

  String _month(int month) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return months[month - 1];
  }

  String _formatSize(dynamic raw) {
    final bytes = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '');
    if (bytes == null || bytes <= 0) return 'File';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final surface = NovynTheme.settingsCardSurface(
      context,
      lightColor: Colors.white,
    );
    final tile = Color.lerp(surface, colors.primary, .09)!;
    final entries = _filteredEntries;
    final media = entries.where((entry) => entry.kind == _SavedKind.media).toList();
    final earlier = entries.where((entry) => entry.kind != _SavedKind.media).toList();

    return DefaultTextStyle.merge(
      style: const TextStyle(fontFamily: 'PlusJakartaSans'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSearch(surface, colors),
          const SizedBox(height: 10),
          _buildFilters(surface, tile, colors),
          const SizedBox(height: 14),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 36),
              child: Center(
                child: CircularProgressIndicator(color: colors.primary),
              ),
            )
          else ...[
            if (_filter == _SavedFilter.all) ...[
              if (media.isNotEmpty) ...[
                _sectionHeader('Media', 'See all', colors, () {
                  setState(() => _filter = _SavedFilter.media);
                }),
                const SizedBox(height: 12),
                _buildMediaGrid(media.take(3).toList(), tile, colors),
                const SizedBox(height: 18),
              ],
              if (earlier.isNotEmpty)
                _buildEarlierSaved(earlier, surface, tile, colors)
              else if (media.isEmpty)
                _emptyState('No saved items yet', 'Save a message from any chat to keep it here.', colors),
            ] else if (_filter == _SavedFilter.media) ...[
              if (media.isNotEmpty)
                _buildMediaGrid(media, tile, colors)
              else
                _emptyState('No saved media yet', 'Photos and videos you save will appear here.', colors),
            ] else if (entries.isNotEmpty) ...[
              _buildEarlierSaved(
                entries,
                surface,
                tile,
                colors,
                title: switch (_filter) {
                  _SavedFilter.chats => 'Saved chats',
                  _SavedFilter.links => 'Saved links',
                  _SavedFilter.docs => 'Saved documents',
                  _ => 'Earlier saved',
                },
              ),
            ] else ...[
              _emptyState(
                switch (_filter) {
                  _SavedFilter.chats => 'No saved chats yet',
                  _SavedFilter.links => 'No saved links yet',
                  _SavedFilter.docs => 'No saved documents yet',
                  _ => 'No saved items yet',
                },
                switch (_filter) {
                  _SavedFilter.chats => 'Saved text messages will appear here.',
                  _SavedFilter.links => 'Links you save from chats will appear here.',
                  _SavedFilter.docs => 'Files you save from chats will appear here.',
                  _ => 'Save a message from any chat to keep it here.',
                },
                colors,
              ),
            ],
          ],
          const SizedBox(height: 10),
          Center(
            child: Text(
              'Saved items stay linked to their original chats.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colors.onSurfaceVariant,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearch(Color surface, ColorScheme colors) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          NovynIcon(Icons.search_rounded, color: colors.onSurfaceVariant, size: 20),
          const SizedBox(width: 9),
          Expanded(
            child: TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _search = value),
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                color: colors.onSurface,
                fontSize: 13.5,
              ),
              decoration: InputDecoration(
                hintText: 'Search saved items',
                hintStyle: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 13.5,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          if (_search.isNotEmpty)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () {
                _searchController.clear();
                setState(() => _search = '');
              },
              icon: NovynIcon(Icons.close_rounded, color: colors.onSurfaceVariant, size: 19),
            ),
        ],
      ),
    );
  }

  Widget _buildFilters(
    Color surface,
    Color tile,
    ColorScheme colors,
  ) {
    const filters = [
      (
        filter: _SavedFilter.all,
        label: 'All',
        icon: HugeIcons.strokeRoundedDashboardSquare01,
      ),
      (
        filter: _SavedFilter.chats,
        label: 'Chats',
        icon: HugeIcons.strokeRoundedBubbleChat,
      ),
      (
        filter: _SavedFilter.media,
        label: 'Media',
        icon: HugeIcons.strokeRoundedImage02,
      ),
      (
        filter: _SavedFilter.links,
        label: 'Links',
        icon: HugeIcons.strokeRoundedLink01,
      ),
      (
        filter: _SavedFilter.docs,
        label: 'Docs',
        icon: HugeIcons.strokeRoundedFile02,
      ),
    ];
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          for (final item in filters)
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _filter = item.filter),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  height: 76,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: _filter == item.filter ? tile : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 35,
                        height: 35,
                        decoration: BoxDecoration(
                          color: _filter == item.filter
                              ? colors.primary
                              : tile,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: HugeIcon(
                          icon: item.icon,
                          size: 16,
                          color: _filter == item.filter
                              ? colors.onPrimary
                              : colors.primary,
                          strokeWidth: 2,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _filter == item.filter
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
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

  Widget _sectionHeader(
    String title,
    String action,
    ColorScheme colors,
    VoidCallback onTap,
  ) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: colors.primary,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: const Size(48, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            action,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }

  Widget _buildMediaGrid(
    List<_SavedEntry> items,
    Color tile,
    ColorScheme colors,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 8.0;
        final side = (constraints.maxWidth - spacing * 2) / 3;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final entry in items)
              SizedBox(
                width: side,
                height: side,
                child: Material(
                  color: tile,
                  borderRadius: BorderRadius.circular(18),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _openEntry(entry),
                    onLongPress: () => _removeEntry(entry),
                    child: _mediaThumbnail(entry, colors),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _mediaThumbnail(_SavedEntry entry, ColorScheme colors) {
    final attachment = entry.message.attachment ?? const <String, dynamic>{};
    final isVideo = entry.attachmentKind == 'video' ||
        entry.mime.startsWith('video/');
    if (isVideo) return _mediaPlaceholder(colors, true);

    return FutureBuilder<Uint8List>(
      future: ChatAttachmentLoader.loadBytes(
        context,
        attachment,
        entry.message,
      ),
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return Image.memory(
            snapshot.data!,
            fit: BoxFit.cover,
            cacheWidth: 360,
            errorBuilder: (_, __, ___) => _mediaPlaceholder(colors, false),
          );
        }
        if (snapshot.hasError) return _mediaPlaceholder(colors, false);
        return Container(
          color: colors.primary.withValues(alpha: .08),
          alignment: Alignment.center,
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: colors.primary.withValues(alpha: .72),
            ),
          ),
        );
      },
    );
  }

  Widget _mediaPlaceholder(ColorScheme colors, bool isVideo) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(
          color: colors.primary.withValues(alpha: .1),
          alignment: Alignment.center,
          child: NovynIcon(
            isVideo ? Icons.play_circle_outline_rounded : Icons.photo_outlined,
            color: colors.primary.withValues(alpha: .72),
            size: 26,
          ),
        ),
        Positioned(
          left: 8,
          bottom: 8,
          child: Text(
            isVideo ? 'Video' : 'Photo',
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEarlierSaved(
    List<_SavedEntry> entries,
    Color surface,
    Color tile,
    ColorScheme colors, {
    String title = 'Earlier saved',
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 12, 8),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          for (final entry in entries)
            Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => _openEntry(entry),
                onLongPress: () => _removeEntry(entry),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: tile,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        alignment: Alignment.center,
                        child: NovynIcon(
                          _entryIcon(entry),
                          color: colors.primary,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.onSurface,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${entry.chatName} · ${_dateLabel(entry.reference.savedAt)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 10,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (entry.kind == _SavedKind.link)
                              Text(
                                entry.linkHost,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.primary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (entry.kind == _SavedKind.doc)
                              Text(
                                _formatSize(entry.message.attachment?['size']),
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 10,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      NovynIcon(
                        Icons.chevron_right_rounded,
                        color: colors.onSurfaceVariant,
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

  IconData _entryIcon(_SavedEntry entry) {
    return switch (entry.kind) {
      _SavedKind.chat => Icons.bookmark_border_rounded,
      _SavedKind.media => Icons.image_outlined,
      _SavedKind.link => Icons.link_rounded,
      _SavedKind.doc => Icons.description_outlined,
    };
  }

  Widget _emptyState(String title, String subtitle, ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(18),
            ),
            alignment: Alignment.center,
            child: NovynIcon(
              switch (_filter) {
                _SavedFilter.chats => Icons.chat_bubble_outline_rounded,
                _SavedFilter.media => Icons.image_outlined,
                _SavedFilter.links => Icons.link_rounded,
                _SavedFilter.docs => Icons.description_outlined,
                _SavedFilter.all => Icons.bookmark_border_rounded,
              },
              color: colors.primary,
              size: 25,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 11.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
