
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../services/settings_service.dart';
import '../../../theme/novyn_theme.dart';
import '../../../widgets/novyn_alert.dart';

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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = Theme.of(context).colorScheme.primary;
    final baseSurface = dark ? const Color(0xFF201D2C) : Colors.white;
    final selectedSurface = Color.lerp(baseSurface, accent, dark ? .25 : .16)!;
    final border = selected ? accent
      : (dark ? const Color(0xFF3A3549) : const Color(0xFFE8E0D8));
    return Material(color: selected
      ? selectedSurface
      : baseSurface,
      borderRadius: BorderRadius.circular(21),
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(21),
        child: AnimatedContainer(duration: const Duration(milliseconds: 180), padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(21),
            border: Border.all(color: border, width: selected ? 2 : 1.2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(15), child: SizedBox(width: double.infinity,
              child: ColoredBox(color: dark ? const Color(0xFF292536) : const Color(0xFFF6EEE7), child: preview)))),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: dark ? Colors.white : const Color(0xFF211A2A), fontSize: 13.5,
                  height: 1.18, fontWeight: FontWeight.w700))),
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = Theme.of(context).colorScheme.primary;
    return AnimatedContainer(duration: const Duration(milliseconds: 160), width: 27, height: 27,
      decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? c : Colors.transparent,
        border: Border.all(color: selected ? c : (dark ? const Color(0xFF8F899C) : const Color(0xFF9B96A2)),
          width: selected ? 1 : 1.6)),
      child: selected ? const Icon(Icons.check_rounded, color: Colors.white, size: 17) : null);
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
    _QuickToggleOption('app_lock', 'App Lock', Icons.lock_outline_rounded),
    _QuickToggleOption('do_not_disturb', 'Do Not Disturb', Icons.do_not_disturb_on_rounded),
    _QuickToggleOption('read_receipts', 'Read Receipts', Icons.done_all_rounded),
    _QuickToggleOption('in_app_sounds', 'In-App Sounds', Icons.volume_up_rounded),
    _QuickToggleOption('in_app_vibration', 'In-App Vibration', Icons.vibration_rounded),
    _QuickToggleOption('group_notifications', 'Group Alerts', Icons.groups_rounded),
    _QuickToggleOption('dark_mode', 'Dark Mode', Icons.dark_mode_rounded),
    _QuickToggleOption('stealth_mode', 'Stealth Mode', Icons.visibility_off_rounded),
  ];
  late List<String> selectedIds;
  @override
  void initState() {
    super.initState();
    selectedIds = context.read<SettingsService>().quickToggleIdsFor(widget.accountKey);
  }
  _QuickToggleOption optionFor(String id) => catalog.firstWhere((e) => e.id == id);
  Future<void> save(List<String> ids) async {
    try {
      await context.read<SettingsService>().setQuickToggleIdsFor(widget.accountKey, ids);
    } catch (error) {
      if (mounted) context.showNovynAlert(SnackBar(content: Text('Could not save Quick Toggles: $error'),
        behavior: SnackBarBehavior.floating));
    }
  }
  Future<void> toggleOption(String id) async {
    final updated = List<String>.from(selectedIds);
    if (updated.contains(id)) {
      if (updated.length == 1) { showMessage('Keep at least one quick toggle visible.'); return; }
      updated.remove(id);
    } else {
      if (updated.length >= SettingsService.maxQuickToggles) {
        showMessage('You can show a maximum of ' + SettingsService.maxQuickToggles.toString() + ' quick toggles.');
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
  void showMessage(String message) => context.showNovynAlert(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = Theme.of(context).colorScheme.primary;
    final available = catalog.where((e) => !selectedIds.contains(e.id)).toList(growable: false);
    final height = math.min(MediaQuery.of(context).size.height * .86, 860.0).toDouble();
    return SafeArea(top: false, child: SizedBox(height: height, child: Column(children: [
      const _SheetHandle(),
      Padding(padding: const EdgeInsets.fromLTRB(20, 11, 20, 17), child: Row(children: [
        Container(width: 42, height: 42,
          decoration: BoxDecoration(
            color: Color.lerp(dark ? NovynTheme.cardBg(context) : Colors.white, accent, dark ? .24 : .14),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(Icons.grid_view_rounded, color: accent, size: 22)),
        const SizedBox(width: 12),
        Expanded(child: Text(selectedIds.length.toString() + '/' + SettingsService.maxQuickToggles.toString() + ' selected',
          style: TextStyle(color: NovynTheme.textPrimary(context), fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -.3))),
        TextButton(onPressed: restoreDefaults,
          style: TextButton.styleFrom(foregroundColor: accent, textStyle: const TextStyle(fontWeight: FontWeight.w800)),
          child: const Text('Reset')),
      ])),
      Expanded(child: SingleChildScrollView(physics: const BouncingScrollPhysics(), padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _sheetSectionLabel(context, 'VISIBLE NOW'),
          const SizedBox(height: 10),
          GridView.builder(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            itemCount: SettingsService.maxQuickToggles,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2, crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: 1.46),
            itemBuilder: (context, index) {
              if (index >= selectedIds.length) return _EmptyToggleSlot(dark: dark, onAccept: (id) => moveTo(id, index));
              final option = optionFor(selectedIds[index]);
              return _SelectedToggleSlot(option: option, dark: dark, accentColor: accent,
                onRemove: () => toggleOption(option.id), onAccept: (id) => moveTo(id, index));
            }),
          const SizedBox(height: 20),
          _sheetSectionLabel(context, 'AVAILABLE SHORTCUTS'),
          const SizedBox(height: 9),
          if (available.isEmpty)
            Text('All available shortcuts are selected.', style: TextStyle(color: NovynTheme.textSecondary(context), fontSize: 12.5))
          else
            GridView.builder(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), itemCount: available.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2, crossAxisSpacing: 9, mainAxisSpacing: 9, childAspectRatio: 2.75),
              itemBuilder: (context, index) {
                final option = available[index];
                return _AvailableTogglePill(option: option, dark: dark, onTap: () => toggleOption(option.id));
              }),
        ]))),
      Padding(padding: const EdgeInsets.fromLTRB(20, 7, 20, 18), child: SizedBox(width: double.infinity, height: 52,
        child: FilledButton(onPressed: () => Navigator.of(context).pop(),
          style: FilledButton.styleFrom(backgroundColor: accent,
            foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28))),
          child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15))))),
    ])));
  }
}
class _QuickToggleOption {
  const _QuickToggleOption(this.id, this.title, this.icon);
  final String id, title;
  final IconData icon;
}
class _SelectedToggleSlot extends StatelessWidget {
  const _SelectedToggleSlot({required this.option, required this.dark, required this.accentColor, required this.onRemove, required this.onAccept});
  final _QuickToggleOption option;
  final bool dark;
  final Color accentColor;
  final VoidCallback onRemove;
  final ValueChanged<String> onAccept;
  @override
  Widget build(BuildContext context) {
    final child = Container(padding: const EdgeInsets.fromLTRB(12, 11, 10, 9),
      decoration: BoxDecoration(color: _toggleTileColor(option.id, dark, accentColor), borderRadius: BorderRadius.circular(22)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 35, height: 35, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            child: Icon(option.icon, color: const Color(0xFF302A37), size: 19)),
          const Spacer(),
          _RemoveToggleButton(onTap: onRemove),
        ]),
        const Spacer(),
        Row(children: [
          Expanded(child: Text(option.title, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: dark ? Colors.white : const Color(0xFF211A2A), fontSize: 14.5, height: 1.1, fontWeight: FontWeight.w800))),
          Icon(Icons.drag_handle_rounded, color: dark ? Colors.white70 : const Color(0xFF514958), size: 21),
        ]),
      ]));
    return DragTarget<String>(onWillAccept: (id) => id != null && id != option.id, onAccept: onAccept,
      builder: (context, candidates, rejected) => LongPressDraggable<String>(data: option.id,
        feedback: Material(color: Colors.transparent, child: SizedBox(width: (MediaQuery.of(context).size.width - 54) / 2,
          child: Opacity(opacity: .96, child: child))),
        childWhenDragging: Opacity(opacity: .35, child: child), child: child));
  }
}
class _EmptyToggleSlot extends StatelessWidget {
  const _EmptyToggleSlot({required this.dark, required this.onAccept});
  final bool dark;
  final ValueChanged<String> onAccept;
  @override
  Widget build(BuildContext context) => DragTarget<String>(onWillAccept: (id) => id != null, onAccept: onAccept,
    builder: (context, candidates, rejected) => CustomPaint(
      painter: _DashedBorderPainter(color: dark ? const Color(0xFF5B556A) : const Color(0xFFCFC5BB)),
      child: Container(decoration: BoxDecoration(
        color: candidates.isNotEmpty ? Theme.of(context).colorScheme.primary.withValues(alpha: .08) : Colors.transparent,
        borderRadius: BorderRadius.circular(22)),
        alignment: Alignment.center, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.add_rounded, color: dark ? Colors.white70 : const Color(0xFF817988), size: 19),
          const SizedBox(width: 5),
          Text('Empty slot', style: TextStyle(color: dark ? Colors.white70 : const Color(0xFF817988),
            fontWeight: FontWeight.w700, fontSize: 13)),
        ]))));
}
class _RemoveToggleButton extends StatelessWidget {
  const _RemoveToggleButton({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(onTap: onTap, customBorder: const CircleBorder(),
    child: Container(width: 34, height: 34,
      decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFFE2A18B), width: 1.3)),
      child: const Icon(Icons.remove_rounded, color: Color(0xFFB9654A), size: 19)));
}
class _AvailableTogglePill extends StatelessWidget {
  const _AvailableTogglePill({required this.option, required this.dark, required this.onTap});
  final _QuickToggleOption option;
  final bool dark;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(color: dark ? const Color(0xFF211E2D) : Colors.white,
    borderRadius: BorderRadius.circular(26), child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(26),
      child: Container(padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(26),
          border: Border.all(color: dark ? const Color(0xFF3B354C) : const Color(0xFFE8DED5), width: 1.1)),
        child: Row(children: [
          Icon(option.icon, color: NovynTheme.textPrimary(context), size: 17),
          const SizedBox(width: 8),
          Expanded(child: Text(option.title, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: NovynTheme.textPrimary(context), fontSize: 12.5, height: 1.1, fontWeight: FontWeight.w700))),
          const SizedBox(width: 3),
          const Icon(Icons.add_rounded, color: Color(0xFFB9654A), size: 18),
        ]))));
}
Color _toggleTileColor(String id, bool dark, Color accent) {
  if (dark) {
    return Color.lerp(const Color(0xFF191824), accent, .24)!;
  }
  return switch (id) {
    'stealth_mode' => Color.lerp(Colors.white, accent, .24)!,
    'dark_mode' => const Color(0xFFDFDAFF),
    'app_lock' => const Color(0xFFD8E3FF),
    'do_not_disturb' => const Color(0xFFF7D5E1),
    'read_receipts' => const Color(0xFFC7EFDF),
    'in_app_sounds' => const Color(0xFFD4E8FF),
    'in_app_vibration' => const Color(0xFFEADFFF),
    _ => Color.lerp(Colors.white, accent, .16)!,
  };
}
Widget _sheetSectionLabel(BuildContext context, String label) => Text(label,
  style: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFFAAA4B7) : const Color(0xFF797382),
    fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1));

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
