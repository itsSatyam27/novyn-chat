
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../../../services/settings_service.dart';
import '../../../theme/novyn_theme.dart';
import '../../../widgets/novyn_alert.dart';
import 'package:novyn/widgets/novyn_icon.dart';

Future<void> showQuickToggleCustomizationSheet(BuildContext context, {required String accountKey}) =>
    showModalBottomSheet<void>(context: context, isScrollControlled: true, backgroundColor: NovynTheme.cardBg(context),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (_) => _QuickToggleSheet(accountKey: accountKey));

Future<void> showDockStyleSheet(BuildContext context) =>
    showModalBottomSheet<void>(context: context, isScrollControlled: true, backgroundColor: NovynTheme.cardBg(context),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (_) => const _DockStyleSheet());

Future<void> showAlertStyleSheet(BuildContext context) =>
    showModalBottomSheet<void>(context: context, isScrollControlled: true, backgroundColor: NovynTheme.cardBg(context),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (_) => const _AlertStyleSheet());

Future<void> showMinimizedCallStyleSheet(BuildContext context) =>
    showModalBottomSheet<void>(context: context, isScrollControlled: true, backgroundColor: NovynTheme.cardBg(context),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (_) => const _MinimizedCallStyleSheet());

class _SheetOption {
  const _SheetOption(this.id, this.title);
  final String id;
  final String title;
}

const _callMiniOptions = <_SheetOption>[
  _SheetOption('top_banner', 'Top call banner'),
  _SheetOption('floating_avatar', 'Floating avatar'),
  _SheetOption('compact_pill', 'Compact call pill'),
  _SheetOption('bottom_bar', 'Bottom control bar'),
  _SheetOption('video_card', 'Video mini card'),
  _SheetOption('edge_chip', 'Edge call chip'),
];
const _dockOptions = <_SheetOption>[
  _SheetOption('slide_pill', 'Slide Pill'),
  _SheetOption('expand_capsule', 'Expand Capsule'),
  _SheetOption('edge_to_edge', 'Edge to Edge'),
  _SheetOption('dot_minimal', 'Dot Minimal'),
  _SheetOption('soft_glow_glass', 'Soft Glow Glass'),
  _SheetOption('liquid_stretch', 'Liquid Stretch'),
  _SheetOption('flip_tiles', 'Flip Tiles'),
  _SheetOption('draw_ring', 'Draw Ring'),
];

class _MinimizedCallStyleSheet extends StatelessWidget {
  const _MinimizedCallStyleSheet();
  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    return _SelectionSheet(title: 'Minimized call style', selectedId: s.callMiniStyle,
      options: _callMiniOptions, aspectRatio: 1.34, preview: (id) => _CallMiniPreview(id),
      onSelected: s.setCallMiniStyle);
  }
}
class _AlertStyleSheet extends StatelessWidget {
  const _AlertStyleSheet();
  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    final options = NovynAlertStyles.all.map((e) => _SheetOption(e.id, e.name)).toList(growable: false);
    return _SelectionSheet(title: 'Alert style', selectedId: s.alertStyle, options: options,
      aspectRatio: 1.34, preview: (id) => _AlertPreview(id), onSelected: s.setAlertStyle);
  }
}
class _DockStyleSheet extends StatelessWidget {
  const _DockStyleSheet();
  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    return _SelectionSheet(title: 'Dock style', selectedId: s.dockStyle, options: _dockOptions,
      aspectRatio: 1.48, preview: (id) => _DockPreview(id), onSelected: s.setDockStyle);
  }
}

class _SelectionSheet extends StatelessWidget {
  const _SelectionSheet({required this.title, required this.selectedId, required this.options,
    required this.aspectRatio, required this.preview, required this.onSelected});
  final String title, selectedId;
  final List<_SheetOption> options;
  final double aspectRatio;
  final Widget Function(String) preview;
  final Future<void> Function(String) onSelected;

  @override
  Widget build(BuildContext context) {
    final height = math.min(MediaQuery.of(context).size.height * .76, 760.0).toDouble();
    return SafeArea(top: false, child: SizedBox(height: height, child: Column(children: [
      const _SheetHandle(),
      Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 16), child: Align(alignment: Alignment.centerLeft,
        child: Text(title, style: TextStyle(color: NovynTheme.textPrimary(context), fontSize: 21,
          fontWeight: FontWeight.w800, letterSpacing: -.35)))),
      Expanded(child: GridView.builder(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        physics: const BouncingScrollPhysics(),
        itemCount: options.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2,
          crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: aspectRatio),
        itemBuilder: (context, index) {
          final option = options[index];
          return _ChoiceTile(title: option.title, selected: option.id == selectedId,
            preview: preview(option.id), onTap: () => onSelected(option.id));
        },
      )),
    ])));
  }
}
class _SheetHandle extends StatelessWidget {
  const _SheetHandle();
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 12),
    child: Container(width: 48, height: 5, decoration: BoxDecoration(
      color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF514B5C) : const Color(0xFFD8CFC5),
      borderRadius: BorderRadius.circular(10))));
}
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({required this.title, required this.selected, required this.preview, required this.onTap});
  final String title;
  final bool selected;
  final Widget preview;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final border = selected
        ? colors.primary
        : NovynTheme.settingsCardOutline(
            context,
            lightColor: const Color(0xFFE8DED5),
          );
    return Material(
      color: selected
          ? colors.primary
          : NovynTheme.settingsCardSurface(
              context,
              lightColor: Colors.white,
            ),
      borderRadius: BorderRadius.circular(21),
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(21),
        child: AnimatedContainer(duration: const Duration(milliseconds: 180), padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(21),
            border: Border.all(color: border, width: selected ? 2 : 1.2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(15), child: SizedBox(width: double.infinity,
              child: ColoredBox(color: const Color(0xFFF6EEE7), child: preview)))),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? colors.onPrimary : colors.onSurface,
                  fontSize: 13.5,
                  height: 1.18,
                  fontWeight: FontWeight.w700,
                ))),
              const SizedBox(width: 5),
              _SelectionMark(selected: selected),
            ]),
          ]),
        ),
      ),
    );
  }
}
class _SelectionMark extends StatelessWidget {
  const _SelectionMark({required this.selected});
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 27,
      height: 27,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? colors.onPrimary : Colors.transparent,
        border: Border.all(
          color: selected ? colors.onPrimary : colors.onSurfaceVariant,
          width: selected ? 1 : 1.6,
        ),
      ),
      child: selected
          ? NovynIcon(Icons.check_rounded, color: colors.primary, size: 17)
          : null,
    );
  }
}

class _CallMiniPreview extends StatelessWidget {
  const _CallMiniPreview(this.id);
  final String id;
  static const orange = Color(0xFFF0784B), plum = Color(0xFF241B2C);
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => Stack(children: [
    if (id == 'top_banner') Positioned(left: 10, right: 10, top: 10, child: _block(height: 13)),
    if (id == 'floating_avatar') Positioned(right: 13, top: 9, child: _block(width: 34, height: 34, radius: 30)),
    if (id == 'compact_pill') Positioned(top: 10, left: box.maxWidth * .37, child: _block(width: 55, height: 14, color: plum, radius: 20)),
    if (id == 'bottom_bar') Positioned(left: 0, right: 0, bottom: 0, child: _block(height: 15, radius: 0)),
    if (id == 'video_card') ...[
      Positioned(left: 10, right: 10, top: 8, bottom: 8, child: Container(
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .74), borderRadius: BorderRadius.circular(12)))),
      Positioned(right: 9, bottom: 7, child: _block(width: 34, height: 34, color: plum, radius: 9)),
    ],
    if (id == 'edge_chip') Positioned(right: -7, top: box.maxHeight * .32, child: _block(width: 28, height: 30, radius: 9)),
  ]));
  static Widget _block({double? width, double? height, Color color = orange, double radius = 10}) =>
    Container(width: width, height: height, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius)));
}
class _AlertPreview extends StatelessWidget {
  const _AlertPreview(this.id);
  final String id;
  static const orange = Color(0xFFF0784B), plum = Color(0xFF241B2C), mint = Color(0xFFBCEBDD), muted = Color(0xFFACA7B4);
  @override
  Widget build(BuildContext context) {
    Widget line(double w, Color c, [double h = 4]) => Container(width: w, height: h,
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(5)));
    Widget circle(Color c, [double r = 7]) => CircleAvatar(radius: r, backgroundColor: c);
    switch (id) {
      case 'snackbar':
        return Center(child: Container(height: 38, padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: plum, borderRadius: BorderRadius.circular(22)),
          child: Row(children: [circle(Colors.white, 6), const SizedBox(width: 8), Expanded(child: line(42, Colors.white70)),
            const SizedBox(width: 7), line(18, orange)])));
      case 'top_banner':
        return Center(child: Container(height: 48, padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13)),
          child: Row(children: [circle(mint), const SizedBox(width: 8), Expanded(child: Column(
            mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start,
            children: [line(40, muted), const SizedBox(height: 6), line(70, orange)]))])));
      case 'capsule':
        return Center(child: Container(height: 38, padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(color: orange, borderRadius: BorderRadius.circular(24)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [circle(Colors.white, 6), const SizedBox(width: 8), line(42, Colors.white)])));
      case 'switch_card':
        return Center(child: Container(height: 42, padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [circle(mint), const SizedBox(width: 8), Expanded(child: line(40, muted)),
            Container(width: 27, height: 13, decoration: BoxDecoration(color: const Color(0xFF55A786), borderRadius: BorderRadius.circular(12)))])));
      case 'centre_hud':
        return Center(child: Container(width: 52, height: 58,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13)),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [circle(mint, 9), const SizedBox(height: 5), line(20, muted, 3)])));
      default:
        return Center(child: Container(height: 42, padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [Container(width: 16, height: 16, decoration: BoxDecoration(shape: BoxShape.circle,
            border: Border.all(color: orange, width: 2))), const SizedBox(width: 8), Expanded(child: line(42, muted))])));
    }
  }
}
class _DockPreview extends StatelessWidget {
  const _DockPreview(this.id);
  final String id;
  static const orange = Color(0xFFF0784B), muted = Color(0xFFBEB6AD);
  @override
  Widget build(BuildContext context) {
    Widget dot(int i) {
      final active = i == 0;
      if (id == 'draw_ring' && active) return Container(width: 17, height: 17,
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: orange, width: 2)));
      if (id == 'flip_tiles' && active) return Container(width: 18, height: 18,
        decoration: BoxDecoration(color: orange, borderRadius: BorderRadius.circular(5)));
      if (id == 'expand_capsule' && active) return Container(width: 40, height: 17,
        decoration: BoxDecoration(color: const Color(0xFFFFE0CE), borderRadius: BorderRadius.circular(12)),
        child: Center(child: Row(mainAxisSize: MainAxisSize.min, children: [const CircleAvatar(radius: 5, backgroundColor: orange),
          const SizedBox(width: 5), Container(width: 11, height: 3, color: orange)])));
      if (id == 'liquid_stretch' && active) return Container(width: 30, height: 14,
        decoration: BoxDecoration(color: orange, borderRadius: BorderRadius.circular(12)));
      return Container(width: active ? 14 : 8, height: active ? 14 : 8,
        decoration: BoxDecoration(shape: BoxShape.circle, color: active ? orange : muted));
    }
    final edge = id == 'edge_to_edge', minimal = id == 'dot_minimal', glass = id == 'soft_glow_glass';
    return Padding(padding: const EdgeInsets.all(10), child: Column(children: [
      if (!edge && !minimal) Align(alignment: Alignment.centerLeft, child: Container(width: 28, height: 4,
        decoration: BoxDecoration(color: orange.withValues(alpha: .26), borderRadius: BorderRadius.circular(4)))),
      const Spacer(),
      Container(width: double.infinity, padding: EdgeInsets.symmetric(horizontal: minimal ? 3 : 8, vertical: 9),
        decoration: BoxDecoration(color: minimal || edge ? Colors.transparent : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: glass ? Border.all(color: orange.withValues(alpha: .65), width: 1.5) : null,
          boxShadow: glass ? [BoxShadow(color: orange.withValues(alpha: .18), blurRadius: 9, spreadRadius: 1)] : null),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: List.generate(5, dot))),
      if (edge) Align(alignment: Alignment.centerLeft, child: Container(width: 20, height: 3,
        decoration: BoxDecoration(color: orange, borderRadius: BorderRadius.circular(4)))),
    ]));
  }
}

class _QuickToggleSheet extends StatefulWidget {
  const _QuickToggleSheet({required this.accountKey});
  final String accountKey;

  @override
  State<_QuickToggleSheet> createState() => _QuickToggleSheetState();
}

class _QuickToggleSheetState extends State<_QuickToggleSheet> {
  static const catalog = <_QuickToggleOption>[
    _QuickToggleOption('app_lock', 'App Lock', Icons.fingerprint_rounded),
    _QuickToggleOption('do_not_disturb', 'DND', Icons.notifications_off_rounded),
    _QuickToggleOption('read_receipts', 'Receipts', Icons.done_all_rounded),
    _QuickToggleOption('in_app_sounds', 'Sounds', Icons.volume_up_rounded),
    _QuickToggleOption('in_app_vibration', 'Vibration', Icons.vibration_rounded),
    _QuickToggleOption('group_notifications', 'Groups', Icons.groups_rounded),
    _QuickToggleOption('dark_mode', 'Dark Mode', Icons.dark_mode_rounded),
    _QuickToggleOption('stealth_mode', 'Stealth', LucideIcons.hatGlasses),
    _QuickToggleOption('last_seen', 'Last Seen', Icons.visibility_off_outlined),
    _QuickToggleOption('typing_status', 'Typing', Icons.chat_bubble_outline_rounded),
    _QuickToggleOption('screen_lock', 'Screen Lock', Icons.shield_outlined),
    _QuickToggleOption('calls', 'Calls', Icons.call_outlined),
    _QuickToggleOption('wifi_downloads', 'Wi-Fi', Icons.wifi),
    _QuickToggleOption('auto_download', 'Auto Download', Icons.file_download_rounded),
  ];

  static const groups = <_QuickToggleGroup>[
    _QuickToggleGroup('Privacy', [
      'app_lock',
      'read_receipts',
      'stealth_mode',
      'last_seen',
      'typing_status',
      'screen_lock',
    ]),
    _QuickToggleGroup('Alerts', [
      'do_not_disturb',
      'in_app_sounds',
      'in_app_vibration',
      'group_notifications',
      'calls',
    ]),
    _QuickToggleGroup('Data', ['wifi_downloads', 'auto_download']),
    _QuickToggleGroup('Appearance', ['dark_mode']),
  ];

  late List<String> selectedIds;

  @override
  void initState() {
    super.initState();
    selectedIds = context
        .read<SettingsService>()
        .quickToggleIdsFor(widget.accountKey);
  }

  _QuickToggleOption optionFor(String id) =>
      catalog.firstWhere((option) => option.id == id);

  Future<void> save(List<String> ids) async {
    try {
      await context
          .read<SettingsService>()
          .setQuickToggleIdsFor(widget.accountKey, ids);
    } catch (error) {
      if (mounted) {
        context.showNovynAlert(
          SnackBar(
            content: Text('Could not save Quick Toggles: $error'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> toggleOption(String id) async {
    final updated = List<String>.from(selectedIds);
    if (updated.contains(id)) {
      if (updated.length == 1) {
        showMessage('Keep at least one quick toggle visible.');
        return;
      }
      updated.remove(id);
    } else {
      if (updated.length >= SettingsService.maxQuickToggles) {
        showMessage(
          'You can show a maximum of ' +
              SettingsService.maxQuickToggles.toString() +
              ' quick toggles.',
        );
        return;
      }
      updated.add(id);
    }
    setState(() => selectedIds = updated);
    await save(updated);
  }

  Future<void> moveTo(String id, int targetIndex) async {
    if (!selectedIds.contains(id)) return;
    final updated = List<String>.from(selectedIds);
    final oldIndex = updated.indexOf(id);
    final moved = updated.removeAt(oldIndex);
    updated.insert(targetIndex.clamp(0, updated.length).toInt(), moved);
    setState(() => selectedIds = updated);
    await save(updated);
  }

  Future<void> restoreDefaults() async {
    final defaults = List<String>.from(SettingsService.defaultQuickToggleIds);
    setState(() => selectedIds = defaults);
    await save(defaults);
  }

  void showMessage(String message) => context.showNovynAlert(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );

  Widget _availableGroup(
    BuildContext context,
    _QuickToggleGroup group,
    int columns,
  ) {
    final options = group.ids
        .where((id) => !selectedIds.contains(id))
        .map(optionFor)
        .toList(growable: false);
    if (options.isEmpty) return const SizedBox.shrink();

    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 5),
            child: Text(
              group.title,
              style: TextStyle(
                color: colors.onSurfaceVariant,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: -.15,
              ),
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: options.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 7,
              mainAxisSpacing: 7,
              childAspectRatio: .94,
            ),
            itemBuilder: (context, index) {
              final option = options[index];
              return _AvailableToggleTile(
                option: option,
                onTap: () => toggleOption(option.id),
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final surface = NovynTheme.cardBg(context);
    final accent = colors.primary;
    final pinnedPanel = Color.lerp(surface, accent, dark ? .16 : .075)!;
    final height = math.min(
      MediaQuery.of(context).size.height * .80,
      760.0,
    ).toDouble();
    final columns = MediaQuery.of(context).size.width < 350 ? 3 : 4;

    return SafeArea(
      top: false,
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            const _SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 9),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Quick toggles',
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: 21.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.55,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          selectedIds.length.toString() +
                              ' of ' +
                              SettingsService.maxQuickToggles.toString() +
                              ' pinned · hold and drag to reorder',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: restoreDefaults,
                    style: TextButton.styleFrom(
                      foregroundColor: accent,
                      textStyle: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    child: const Text('Reset'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 9),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(6, 7, 6, 5),
                decoration: BoxDecoration(
                  color: pinnedPanel,
                  borderRadius: BorderRadius.circular(25),
                ),
                child: GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: SettingsService.maxQuickToggles,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    crossAxisSpacing: 2,
                    mainAxisSpacing: 0,
                    childAspectRatio: .88,
                  ),
                  itemBuilder: (context, index) {
                    if (index >= selectedIds.length) {
                      return _EmptyToggleSlot(
                        onAccept: (id) => moveTo(id, index),
                      );
                    }
                    final option = optionFor(selectedIds[index]);
                    return _SelectedToggleSlot(
                      option: option,
                      onRemove: () => toggleOption(option.id),
                      onAccept: (id) => moveTo(id, index),
                    );
                  },
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 1, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final group in groups)
                      _availableGroup(context, group, columns),

                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: colors.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                  child: const Text(
                    'Done',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15.5,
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

enum QuickToggleVectorIconType { wifi, autoDownload }

/// Draws the data shortcuts directly on canvas so they do not depend on an
/// installed icon font or device fallback glyph.
class QuickToggleVectorIcon extends StatelessWidget {
  const QuickToggleVectorIcon({
    super.key,
    required this.type,
    required this.color,
    this.size = 24,
  });

  final QuickToggleVectorIconType type;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _QuickToggleVectorIconPainter(type: type, color: color),
      );
}

class _QuickToggleVectorIconPainter extends CustomPainter {
  const _QuickToggleVectorIconPainter({
    required this.type,
    required this.color,
  });

  final QuickToggleVectorIconType type;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (math.max(width, height) * .095).toDouble()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (type == QuickToggleVectorIconType.wifi) {
      final waves = Path()
        ..moveTo(width * .12, height * .39)
        ..cubicTo(
          width * .32, height * .18,
          width * .68, height * .18,
          width * .88, height * .39,
        )
        ..moveTo(width * .28, height * .56)
        ..cubicTo(
          width * .40, height * .43,
          width * .60, height * .43,
          width * .72, height * .56,
        )
        ..moveTo(width * .43, height * .72)
        ..cubicTo(
          width * .47, height * .68,
          width * .53, height * .68,
          width * .57, height * .72,
        );
      canvas.drawPath(waves, stroke);
      canvas.drawCircle(
        Offset(width * .5, height * .86),
        width * .055,
        Paint()..color = color,
      );
      return;
    }

    canvas.drawCircle(
      Offset(width * .5, height * .5),
      width * .39,
      stroke,
    );
    final download = Path()
      ..moveTo(width * .5, height * .25)
      ..lineTo(width * .5, height * .59)
      ..moveTo(width * .32, height * .45)
      ..lineTo(width * .5, height * .63)
      ..lineTo(width * .68, height * .45)
      ..moveTo(width * .35, height * .73)
      ..lineTo(width * .65, height * .73);
    canvas.drawPath(download, stroke);
  }

  @override
  bool shouldRepaint(covariant _QuickToggleVectorIconPainter oldDelegate) =>
      oldDelegate.type != type || oldDelegate.color != color;
}

class _QuickToggleActionMark extends StatelessWidget {
  const _QuickToggleActionMark({
    required this.add,
    required this.color,
    this.size = 13,
  });

  final bool add;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _QuickToggleActionMarkPainter(add: add, color: color),
      );
}

class _QuickToggleActionMarkPainter extends CustomPainter {
  const _QuickToggleActionMarkPainter({
    required this.add,
    required this.color,
  });

  final bool add;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * .19
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width * .18, size.height * .5),
      Offset(size.width * .82, size.height * .5),
      paint,
    );
    if (add) {
      canvas.drawLine(
        Offset(size.width * .5, size.height * .18),
        Offset(size.width * .5, size.height * .82),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _QuickToggleActionMarkPainter oldDelegate) =>
      oldDelegate.add != add || oldDelegate.color != color;
}

Widget _quickToggleOptionIcon(
  _QuickToggleOption option, {
  required Color color,
  required double size,
}) {
  switch (option.id) {
    case 'wifi_downloads':
      return QuickToggleVectorIcon(
        type: QuickToggleVectorIconType.wifi,
        color: color,
        size: size,
      );
    case 'auto_download':
      return QuickToggleVectorIcon(
        type: QuickToggleVectorIconType.autoDownload,
        color: color,
        size: size,
      );
    default:
      return NovynIcon(option.icon, color: color, size: size);
  }
}

class _QuickToggleGroup {
  const _QuickToggleGroup(this.title, this.ids);

  final String title;
  final List<String> ids;
}

class _QuickToggleOption {
  const _QuickToggleOption(this.id, this.title, this.icon);

  final String id;
  final String title;
  final IconData icon;
}

class _SelectedToggleSlot extends StatelessWidget {
  const _SelectedToggleSlot({
    required this.option,
    required this.onRemove,
    required this.onAccept,
  });

  final _QuickToggleOption option;
  final VoidCallback onRemove;
  final ValueChanged<String> onAccept;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    final tile = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(19),
              ),
              alignment: Alignment.center,
              child: _quickToggleOptionIcon(
                option,
                color: colors.onPrimary,
                size: 24,
              ),
            ),
            Positioned(
              top: -5,
              right: -5,
              child: _RemoveToggleButton(onTap: onRemove),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          option.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.onSurface,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) => DragTarget<String>(
        onWillAccept: (id) => id != null && id != option.id,
        onAccept: onAccept,
        builder: (context, candidates, rejected) => LongPressDraggable<String>(
          data: option.id,
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: constraints.maxWidth,
              child: Opacity(opacity: .94, child: tile),
            ),
          ),
          childWhenDragging: Opacity(opacity: .28, child: tile),
          child: tile,
        ),
      ),
    );
  }
}

class _EmptyToggleSlot extends StatelessWidget {
  const _EmptyToggleSlot({required this.onAccept});

  final ValueChanged<String> onAccept;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DragTarget<String>(
      onWillAccept: (id) => id != null,
      onAccept: onAccept,
      builder: (context, candidates, rejected) => CustomPaint(
        painter: _DashedBorderPainter(
          color: colors.primary.withValues(alpha: .48),
        ),
        child: Container(
          height: 88,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: .045),
            borderRadius: BorderRadius.circular(20),
          ),
          child: _QuickToggleActionMark(
            add: true,
            color: colors.primary.withValues(alpha: .78),
            size: 18,
          ),
        ),
      ),
    );
  }
}

class _RemoveToggleButton extends StatelessWidget {
  const _RemoveToggleButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.onSurface,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: colors.surface, width: 2.5),
          ),
          alignment: Alignment.center,
          child: _QuickToggleActionMark(
            add: false,
            color: colors.surface,
            size: 13,
          ),
        ),
      ),
    );
  }
}

class _AvailableToggleTile extends StatelessWidget {
  const _AvailableToggleTile({
    required this.option,
    required this.onTap,
  });

  final _QuickToggleOption option;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = colors.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: dark
                        ? Color.lerp(colors.surface, accent, .20)
                        : accent.withValues(alpha: .105),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  alignment: Alignment.center,
                  child: _quickToggleOptionIcon(
                    option,
                    color: accent,
                    size: 24,
                  ),
                ),
                Positioned(
                  top: -5,
                  right: -6,
                  child: Container(
                    width: 29,
                    height: 29,
                    decoration: BoxDecoration(
                      color: colors.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: accent, width: 1.2),
                    ),
                    alignment: Alignment.center,
                    child: _QuickToggleActionMark(
                      add: true,
                      color: accent,
                      size: 13,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                option.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 11.5,
                  height: 1.12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color});
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 1.3;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(22)));
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + 6, metric.length).toDouble();
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += 11;
      }
    }
  }
  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) => oldDelegate.color != color;
}
