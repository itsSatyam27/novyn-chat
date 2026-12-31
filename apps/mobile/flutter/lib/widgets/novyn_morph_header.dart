import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'novyn_icon.dart';

enum NovynMorphPage { chats, games, calls, profile, settings }

class NovynMorphHeader extends StatefulWidget {
  const NovynMorphHeader({
    super.key,
    required this.page,
    required this.topInset,
    this.verticalScale = 1,
    this.collapseProgress = 0,
    this.onSearch,
    this.onMore,
    this.onBack,
    this.filter = 'all',
    this.onFilterChanged,
    this.wins = '—',
    this.winRate = '—',
    this.bestStreak = '—',
    this.quickCallCount = 0,
    this.onQuickCall,
    this.quickCallItems = const <Widget>[],
    this.onQuickCallEdit,
    this.profileAvatar,
    this.onProfileAvatarTap,
    this.profileName = 'Profile',
    this.profileUsername = '',
    this.onProfileEdit,
    this.onProfileQr,
    this.onProfileSettings,
    this.moreButtonKey,
    this.settingsSearchController,
    this.settingsSearchQuery = '',
    this.onSettingsSearchChanged,
  });

  final NovynMorphPage page;
  final double topInset;
  final double verticalScale;
  final double collapseProgress;
  final VoidCallback? onSearch;
  final VoidCallback? onMore;
  final VoidCallback? onBack;
  final String filter;
  final ValueChanged<String>? onFilterChanged;
  final String wins;
  final String winRate;
  final String bestStreak;
  final int quickCallCount;
  final VoidCallback? onQuickCall;
  final List<Widget> quickCallItems;
  final VoidCallback? onQuickCallEdit;
  final Widget? profileAvatar;
  final VoidCallback? onProfileAvatarTap;
  final String profileName;
  final String profileUsername;
  final VoidCallback? onProfileEdit;
  final VoidCallback? onProfileQr;
  final VoidCallback? onProfileSettings;
  final Key? moreButtonKey;
  final TextEditingController? settingsSearchController;
  final String settingsSearchQuery;
  final ValueChanged<String>? onSettingsSearchChanged;

  @override
  State<NovynMorphHeader> createState() => _NovynMorphHeaderState();
}

class _NovynMorphHeaderState extends State<NovynMorphHeader>
    with TickerProviderStateMixin {
  late final AnimationController _controller;
  late final AnimationController _circleController;
  late _HeaderSpec _from;
  late _HeaderSpec _to;
  late NovynMorphPage _previousPage;
  bool _collapseMorphActive = false;
  double _collapseFrom = 0;
  double _collapseTo = 0;

  static const _geometryCurve = Cubic(.32, 1.18, .4, 1);

  @override
  void initState() {
    super.initState();
    _from = _HeaderSpec.forPage(widget.page);
    _to = _from;
    _previousPage = widget.page;
    _collapseFrom = widget.collapseProgress;
    _collapseTo = widget.collapseProgress;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
      value: 1,
    );
    _circleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
      value: 1,
    )..addStatusListener((status) {
        if (status != AnimationStatus.completed || !mounted) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _circleController.status != AnimationStatus.completed) {
            return;
          }
          setState(() {
            _previousPage = widget.page;
            _collapseMorphActive = false;
            _collapseFrom = widget.collapseProgress;
            _collapseTo = widget.collapseProgress;
          });
        });
      });
  }

  @override
  void didUpdateWidget(covariant NovynMorphHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page) {
      final currentCollapse = _collapseMorphActive
          ? _lerp(
              _collapseFrom,
              _collapseTo,
              Curves.easeOutCubic.transform(_controller.value),
            )
          : oldWidget.collapseProgress;
      _previousPage = oldWidget.page;
      _collapseFrom = currentCollapse;
      _collapseTo = widget.collapseProgress;
      _collapseMorphActive = true;
      final current = _specAt(_controller.value, _circleController.value);
      _from = current;
      _to = _HeaderSpec.forPage(widget.page);
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1;
        _circleController.value = 1;
        _collapseMorphActive = false;
        _previousPage = widget.page;
      } else {
        _controller.duration = const Duration(milliseconds: 550);
        _circleController.forward(from: 0);
        _controller.forward(from: 0);
      }
    } else if (_collapseMorphActive &&
        oldWidget.collapseProgress != widget.collapseProgress) {
      _collapseTo = widget.collapseProgress;
    }
  }

  _HeaderSpec _specAt(double geometryRaw, double circleRaw) {
    final circleT = Curves.easeOutCubic.transform(circleRaw.clamp(0.0, 1.0).toDouble());
    final surfaceT = _geometryCurve
        .transform(geometryRaw.clamp(0.0, 1.0).toDouble())
        .clamp(0.0, 1.0)
        .toDouble();
    return _HeaderSpec.lerp(_from, _to, surfaceT, circleT);
  }

  @override
  void dispose() {
    _controller.dispose();
    _circleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final start = Color.lerp(colors.primary, Colors.white, dark ? .04 : .02)!;
    final end = Color.lerp(colors.primary, Colors.black, dark ? .34 : .24)!;
    return AnimatedBuilder(
        animation: Listenable.merge([_controller, _circleController]),
        builder: (context, _) {
          final morphT = reduceMotion ? 1.0 : _controller.value;
          final progress = (_collapseMorphActive
                  ? _lerp(_collapseFrom, _collapseTo, Curves.easeOutCubic.transform(morphT))
                  : widget.collapseProgress)
              .clamp(0.0, 1.0)
              .toDouble();
          final expandedHeaderHeight = switch (widget.page) {
            NovynMorphPage.chats ||
            NovynMorphPage.games ||
            NovynMorphPage.calls => 312.0,
            NovynMorphPage.profile => 346.0,
            NovynMorphPage.settings => 232.0,
          };
          final expandedBackgroundHeight = switch (widget.page) {
            NovynMorphPage.chats ||
            NovynMorphPage.games ||
            NovynMorphPage.calls => 236.0,
            NovynMorphPage.profile => 268.0,
            NovynMorphPage.settings => 180.0,
          };
          final height = widget.topInset +
              _lerp(expandedHeaderHeight, 96, progress) * widget.verticalScale;
          final backgroundHeight = widget.topInset +
              _lerp(expandedBackgroundHeight, 64, progress) * widget.verticalScale;
          final radius = _lerp(34, 22, progress) * widget.verticalScale;
          final titleOpacity = (1 - (progress / .5)).clamp(0.0, 1.0).toDouble();
          final compactTitleOpacity = ((progress - .5) / .5).clamp(0.0, 1.0).toDouble();
          final actionScale = _lerp(1, .87, progress);
          final circleT = reduceMotion ? 1.0 : _circleController.value;
          final titleT = (morphT / .82).clamp(0.0, 1.0).toDouble();
          final spec = reduceMotion ? _to : _specAt(morphT, circleT);
          return SizedBox(
            height: height,
            width: double.infinity,
            child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: backgroundHeight,
                child: ClipRRect(
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(radius),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [start, end],
                      ),
                    ),
                    child: Stack(
                      clipBehavior: Clip.hardEdge,
                      children: [
                        _circle(
                          left: _lerp(
                            spec.circleOne.dx * MediaQuery.sizeOf(context).width,
                            MediaQuery.sizeOf(context).width * .76,
                            progress,
                          ),
                          top: _lerp(
                            widget.topInset + spec.circleOne.dy * widget.verticalScale,
                            widget.topInset - 104 * widget.verticalScale,
                            progress,
                          ),
                          diameter: _lerp(270, 202 * .75, progress) * widget.verticalScale,
                          color: Colors.white.withValues(alpha: (dark ? .08 : .13) * (1 - progress * .10)),
                        ),
                        _circle(
                          left: spec.circleTwo.dx * MediaQuery.sizeOf(context).width,
                          top: widget.topInset + spec.circleTwo.dy * widget.verticalScale,
                          diameter: _lerp(215, 160, progress) * widget.verticalScale,
                          color: Colors.white.withValues(alpha: (dark ? .07 : .11) * (1 - progress)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              _buildTitle(
                context,
                titleOpacity: titleOpacity,
                compactOpacity: compactTitleOpacity,
                morphProgress: titleT,
                previousPage: _previousPage,
              ),
              if (widget.page == NovynMorphPage.settings)
                Positioned(
                  left: 18,
                  top: widget.topInset + 8 * widget.verticalScale,
                  child: _headerButton(
                    context,
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back to profile',
                    onTap: widget.onBack,
                    scale: actionScale,
                  ),
                )
              else if (widget.page == NovynMorphPage.chats ||
                  widget.page == NovynMorphPage.games ||
                  widget.page == NovynMorphPage.calls) ...[
                Positioned(
                  left: 18,
                  top: widget.topInset + 40 * widget.verticalScale,
                  child: _headerButton(
                    context,
                    icon: Icons.search_rounded,
                    tooltip: 'Search',
                    onTap: widget.onSearch,
                    scale: actionScale,
                    verticalPill: true,
                  ),
                ),
                Positioned(
                  right: 18,
                  top: widget.topInset + 40 * widget.verticalScale,
                  child: KeyedSubtree(
                    key: widget.moreButtonKey,
                    child: _headerButton(
                      context,
                      icon: Icons.more_vert_rounded,
                      tooltip: 'More options',
                      onTap: widget.onMore,
                      scale: actionScale,
                      verticalPill: true,
                    ),
                  ),
                ),
              ]
              else if (widget.page == NovynMorphPage.profile) ...[
                if (progress < .5)
                  Positioned(
                    left: 18,
                    top: widget.topInset + 40 * widget.verticalScale,
                    child: _headerButton(
                      context,
                      icon: Icons.edit_outlined,
                      tooltip: 'Edit profile',
                      onTap: widget.onProfileEdit,
                      scale: actionScale,
                      verticalPill: true,
                    ),
                  ),
                if (progress < .5)
                  Positioned(
                    right: 18,
                    top: widget.topInset + 40 * widget.verticalScale,
                    child: _headerButton(
                      context,
                      icon: Icons.settings_outlined,
                      tooltip: 'Settings',
                      onTap: widget.onProfileSettings,
                      scale: actionScale,
                      verticalPill: true,
                    ),
                  ),
                if (progress >= .5)
                  Positioned(
                    right: 18,
                    top: widget.topInset + 8 * widget.verticalScale,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _headerButton(
                          context,
                          icon: Icons.qr_code_2_rounded,
                          tooltip: 'My QR code',
                          onTap: widget.onProfileQr,
                          scale: actionScale,
                        ),
                        const SizedBox(width: 8),
                        _headerButton(
                          context,
                          icon: Icons.settings_outlined,
                          tooltip: 'Settings',
                          onTap: widget.onProfileSettings,
                          scale: actionScale,
                        ),
                      ],
                    ),
                  ),
              ],
              _buildMorphSurface(context, spec, progress, dark, morphT: morphT),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: widget.topInset,
                child: const SizedBox.expand(),
              ),
            ],
          ),
          );
        },
      );
  }

  Widget _buildTitle(
    BuildContext context, {
    required double titleOpacity,
    required double compactOpacity,
    required double morphProgress,
    required NovynMorphPage previousPage,
  }) {
    final colors = Theme.of(context).colorScheme;
    final isProfile = widget.page == NovynMorphPage.profile;
    final title = isProfile ? widget.profileName : _titleFor(widget.page);
    final changing = widget.page != previousPage;
    final oldOpacity = changing
        ? (1 - morphProgress).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final newOpacity = changing
        ? ((morphProgress - .08) / .92).clamp(0.0, 1.0).toDouble()
        : titleOpacity;
    final compactLeft = switch (widget.page) {
      NovynMorphPage.settings => 54.0,
      NovynMorphPage.profile => 74.0,
      NovynMorphPage.chats ||
      NovynMorphPage.games ||
      NovynMorphPage.calls => 74.0,
    };
    final previousCompactTitle = Text(
      previousPage == NovynMorphPage.profile ? widget.profileName : _titleFor(previousPage),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: colors.onPrimary,
        fontSize: previousPage == NovynMorphPage.profile ? 15 : 17,
        fontWeight: FontWeight.w800,
        letterSpacing: -.25,
      ),
    );
    final compactTitle = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: colors.onPrimary,
        fontSize: isProfile ? 15 : 17,
        fontWeight: FontWeight.w800,
        letterSpacing: -.25,
      ),
    );
    return Positioned(
      left: widget.page == NovynMorphPage.settings ? 20 : 0,
      right: widget.page == NovynMorphPage.settings ? 20 : 0,
      top: widget.topInset +
          _lerp(
            widget.page == NovynMorphPage.settings ? 8 : 50,
            widget.page == NovynMorphPage.profile ? 31 : 8,
            compactOpacity,
          ) *
              widget.verticalScale,
      height: 46 * widget.verticalScale,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (changing)
            IgnorePointer(
              child: Opacity(
                opacity: oldOpacity,
              child: Transform.translate(
                offset: Offset(0, -22 * (1 - oldOpacity)),
                child: Text(
                  _titleFor(previousPage).toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2.4,
                  ),
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: Opacity(
              opacity: newOpacity,
              child: Transform.translate(
                offset: Offset(0, 22 * (1 - newOpacity)),
                child: Text(
                  _titleFor(widget.page).toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2.4,
                  ),
                ),
              ),
            ),
          ),
          if (changing)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(
                  left: switch (previousPage) {
                    NovynMorphPage.settings => 54.0,
                    NovynMorphPage.profile => 74.0,
                    _ => 20.0,
                  },
                ),
                child: IgnorePointer(
                  child: Opacity(
                    opacity: compactOpacity * (1 - morphProgress),
                    child: Transform.translate(
                      offset: Offset(0, -22 * morphProgress),
                      child: previousPage == NovynMorphPage.profile
                          ? Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                previousCompactTitle,
                                if (widget.profileUsername.isNotEmpty)
                                  Text(
                                    '@${widget.profileUsername}',
                                    style: TextStyle(
                                      color: colors.onPrimary.withValues(alpha: .78),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              ],
                            )
                          : previousCompactTitle,
                    ),
                  ),
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(left: compactLeft),
              child: IgnorePointer(
                ignoring: compactOpacity < .98,
                child: Opacity(
                  opacity: compactOpacity * (changing ? newOpacity : 1),
                  child: Transform.translate(
                    offset: Offset(0, 22 * (1 - compactOpacity * (changing ? newOpacity : 1))),
                    child: isProfile
                        ? Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              compactTitle,
                              if (widget.profileUsername.isNotEmpty)
                                Text(
                                  '@${widget.profileUsername}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: colors.onPrimary.withValues(alpha: .78),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          )
                        : compactTitle,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMorphSurface(
    BuildContext context,
    _HeaderSpec spec,
    double collapse,
    bool dark, {
    required double morphT,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    Rect surfaceRect(_HeaderSpec value) {
      if (value.profileSurface) {
        final size = 116 * widget.verticalScale;
        return Rect.fromLTWH((width - size) / 2, 190 * widget.verticalScale, size, size);
      }
      return Rect.fromLTWH(
        value.surfaceLeft,
        value.surfaceTop * widget.verticalScale,
        width - value.surfaceLeft * 2,
        value.surfaceHeight * widget.verticalScale,
      );
    }

    final fromRect = surfaceRect(_from);
    final toRect = surfaceRect(_to);
    final geometryProgress = _geometryCurve.transform(morphT).clamp(0.0, 1.0).toDouble();
    final morphRect = Rect.lerp(fromRect, toRect, geometryProgress)!;
    final isProfile = widget.page == NovynMorphPage.profile;
    final left = _lerp(morphRect.left, isProfile ? 18 : morphRect.left + 12, collapse);
    final top = widget.topInset + _lerp(morphRect.top, isProfile ? 31 * widget.verticalScale : morphRect.top, collapse);
    final surfaceWidth = _lerp(morphRect.width, isProfile ? 46 * widget.verticalScale : morphRect.width - 24, collapse);
    final height = _lerp(morphRect.height, isProfile ? 46 * widget.verticalScale : 0, collapse);
    final borderRadius = _lerp(
      spec.surfaceRadius * widget.verticalScale,
      (isProfile ? 23 : 20) * widget.verticalScale,
      collapse,
    );
    final opacity = isProfile ? 1.0 : (1 - collapse * 1.08).clamp(0.0, 1.0).toDouble();
    final scale = isProfile ? 1.0 : _lerp(1, .85, collapse);
    Widget pageChild(NovynMorphPage page) => switch (page) {
      NovynMorphPage.chats => _buildChatFilters(context),
      NovynMorphPage.games => _buildGameStats(context),
      NovynMorphPage.calls => _buildQuickCall(context),
      NovynMorphPage.settings => _buildSettingsSearch(context),
      NovynMorphPage.profile => widget.profileAvatar ?? const SizedBox.shrink(),
    };
    final child = pageChild(widget.page);
    final oldChild = pageChild(_previousPage);
    final visibleChild = isProfile
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onProfileAvatarTap,
            child: child,
          )
        : child;
    Widget morphContent(NovynMorphPage page, Widget content) {
      if (page != NovynMorphPage.profile) return content;
      return LayoutBuilder(
        builder: (context, constraints) {
          final availableSize = math.min(
            constraints.maxWidth,
            constraints.maxHeight,
          );
          final avatarSize = math.min(
            116 * widget.verticalScale,
            availableSize,
          );
          return Center(
            child: SizedBox(
              width: avatarSize,
              height: avatarSize,
              child: ClipOval(child: content),
            ),
          );
        },
      );
    }
    final currentSurfaceContent = morphContent(widget.page, visibleChild);
    final previousSurfaceContent = morphContent(_previousPage, oldChild);
    final surfaceChanging = widget.page != _previousPage;
    final oldContentOpacity = surfaceChanging
        ? (1 - (morphT / .38)).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final newContentOpacity = surfaceChanging
        ? ((morphT - .16) / .84).clamp(0.0, 1.0).toDouble()
        : 1.0;

    return Positioned(
      left: left,
      top: top,
      width: surfaceWidth,
      height: math.max(0.0, height).toDouble(),
      child: IgnorePointer(
        ignoring: collapse > .72 && !isProfile,
        child: Opacity(
          opacity: opacity,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topCenter,
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(borderRadius),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? .10 : .045),
                    blurRadius: 20,
                    offset: const Offset(0, 7),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (surfaceChanging)
                    IgnorePointer(
                      child: Opacity(
                        opacity: oldContentOpacity,
                        child: Transform.scale(
                          scale: .85 + .15 * oldContentOpacity,
                          child: previousSurfaceContent,
                        ),
                      ),
                    ),
                  IgnorePointer(
                    ignoring: newContentOpacity < .95,
                    child: Opacity(
                      opacity: newContentOpacity,
                      child: Transform.scale(
                        scale: .85 + .15 * newContentOpacity,
                        child: currentSurfaceContent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChatFilters(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const options = [('all', 'All'), ('unread', 'Unread'), ('groups', 'Groups')];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 14 * widget.verticalScale),
      child: Row(
        children: [
          for (final option in options)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Material(
                  color: widget.filter == option.$1
                      ? colors.primary
                      : colors.surface,
                  borderRadius: BorderRadius.circular(22),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: () => widget.onFilterChanged?.call(option.$1),
                    child: Container(
                      height: 68 * widget.verticalScale,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: widget.filter == option.$1
                              ? colors.primary
                              : colors.outlineVariant.withValues(alpha: .55),
                        ),
                      ),
                      child: Text(
                        option.$2,
                        style: TextStyle(
                          color: widget.filter == option.$1
                              ? colors.onPrimary
                              : colors.onSurfaceVariant,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGameStats(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final entries = [
      (widget.wins, 'Wins'),
      (widget.winRate, 'Win rate'),
      (widget.bestStreak, 'Best streak'),
    ];
    return Row(
      children: [
        for (var i = 0; i < entries.length; i++)
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  entries[i].$1,
                  style: TextStyle(
                    color: colors.primary,
                    fontSize: 21,
                    height: 1,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  entries[i].$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildQuickCall(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = widget.verticalScale;

    Widget addSlot() => Tooltip(
          message: 'Add quick call contact',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onQuickCallEdit ?? widget.onQuickCall,
            child: Container(
              width: 42 * scale,
              height: 42 * scale,
              decoration: BoxDecoration(
                color: colors.primary,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: NovynIcon(
                Icons.add_rounded,
                size: 23 * scale,
                color: colors.onPrimary,
              ),
            ),
          ),
        );

    Widget emptySlot() => CustomPaint(
          size: Size(42 * scale, 42 * scale),
          painter: _MorphDashedCirclePainter(
            colors.primary.withValues(alpha: .55),
          ),
          child: Center(
            child: NovynIcon(
              Icons.person_outline_rounded,
              size: 22 * scale,
              color: colors.primary.withValues(alpha: .72),
            ),
          ),
        );

    final slots = widget.quickCallItems.take(5).toList();
    if (slots.isEmpty) {
      slots.add(addSlot());
      for (var index = 1; index < 5; index++) {
        slots.add(emptySlot());
      }
    }

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8 * scale),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 28 * scale,
            child: Row(
              children: [
                NovynIcon(
                  Icons.star_rounded,
                  color: colors.primary,
                  size: 15 * scale,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          'Quick call',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '· ${widget.quickCallCount}/5',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Tooltip(
                  message: 'Edit quick call contacts',
                  child: Material(
                    color: Colors.transparent,
                    shape: const CircleBorder(),
                    child: InkWell(
                      onTap: widget.onQuickCallEdit ?? widget.onQuickCall,
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 28 * scale,
                        height: 28 * scale,
                        child: Center(
                          child: NovynIcon(
                            Icons.edit_outlined,
                            size: 16 * scale,
                            color: colors.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: 1 * scale),
          SizedBox(
            height: 56 * scale,
            child: Row(
              children: [
                for (final slot in slots)
                  Expanded(
                    child: Center(child: slot),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsSearch(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextField(
      controller: widget.settingsSearchController,
      onChanged: widget.onSettingsSearchChanged,
      textInputAction: TextInputAction.search,
      style: TextStyle(
        color: colors.onSurface,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      decoration: InputDecoration(
        hintText: 'Search settings',
        hintStyle: TextStyle(
          color: colors.onSurfaceVariant,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        prefixIcon: NovynIcon(
          Icons.search_rounded,
          color: colors.primary,
          size: 20,
        ),
        suffixIcon: widget.settingsSearchQuery.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: () {
                  widget.settingsSearchController?.clear();
                  widget.onSettingsSearchChanged?.call('');
                },
                icon: NovynIcon(
                  Icons.close_rounded,
                  color: colors.onSurfaceVariant,
                  size: 18,
                ),
              ),
        border: InputBorder.none,
        contentPadding: EdgeInsets.symmetric(vertical: 16 * widget.verticalScale),
      ),
    );
  }

  Widget _headerButton(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
    required double scale,
    bool verticalPill = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    final buttonShape = verticalPill
        ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))
        : const CircleBorder();
    final child = Material(
      color: colors.onPrimary.withValues(alpha: .12),
      shape: buttonShape,
      child: InkWell(
        onTap: onTap,
        customBorder: buttonShape,
        child: Container(
          width: verticalPill ? 44 : 46,
          height: verticalPill ? 64 : 46,
          decoration: BoxDecoration(
            shape: verticalPill ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: verticalPill ? BorderRadius.circular(18) : null,
            border: Border.all(
              color: colors.onPrimary.withValues(alpha: .34),
            ),
          ),
          alignment: Alignment.center,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 450),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => RotationTransition(
              turns: Tween<double>(begin: -.25, end: 0).animate(animation),
              child: ScaleTransition(
                scale: Tween<double>(begin: .3, end: 1).animate(animation),
                child: FadeTransition(opacity: animation, child: child),
              ),
            ),
            child: NovynIcon(
              icon,
              key: ValueKey<int>(icon.codePoint),
              size: 22,
              color: colors.onPrimary,
            ),
          ),
        ),
      ),
    );
    return Tooltip(
      message: tooltip,
      child: Transform.scale(
        scale: scale,
        child: child,
      ),
    );
  }

  Widget _circle({
    required double left,
    required double top,
    required double diameter,
    required Color color,
  }) {
    return Positioned(
      left: left,
      top: top,
      child: Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }

  static String _titleFor(NovynMorphPage page) => switch (page) {
        NovynMorphPage.chats => 'NOVYN',
        NovynMorphPage.games => 'Games',
        NovynMorphPage.calls => 'Calls',
        NovynMorphPage.profile => 'Profile',
        NovynMorphPage.settings => 'Settings',
      };

  static double _lerp(double a, double b, double t) => a + (b - a) * t;
}


class _MorphDashedCirclePainter extends CustomPainter {
  const _MorphDashedCirclePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final diameter = math.min(size.width, size.height) - 2;
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: diameter,
      height: diameter,
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    const dashSweep = math.pi / 12;
    const gapSweep = math.pi / 24;
    var start = -math.pi / 2;
    while (start < math.pi * 1.5) {
      canvas.drawArc(rect, start, dashSweep, false, paint);
      start += dashSweep + gapSweep;
    }
  }

  @override
  bool shouldRepaint(covariant _MorphDashedCirclePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _HeaderSpec {
  const _HeaderSpec({
    required this.circleOne,
    required this.circleTwo,
    required this.surfaceLeft,
    required this.surfaceTop,
    required this.surfaceHeight,
    required this.surfaceRadius,
    this.profileSurface = false,
  });

  final Offset circleOne;
  final Offset circleTwo;
  final double surfaceLeft;
  final double surfaceTop;
  final double surfaceHeight;
  final double surfaceRadius;
  final bool profileSurface;

  factory _HeaderSpec.forPage(NovynMorphPage page) {
    // Keep the same background composition on every destination. Only the
    // morph surface changes; the purple header itself remains visually stable.
    const firstCircle = Offset(.45, -130);
    const secondCircle = Offset(-.24, 75);

    return switch (page) {
      NovynMorphPage.chats => const _HeaderSpec(
          circleOne: Offset(.50, -140),
          circleTwo: Offset(-.26, 80),
          surfaceLeft: 20,
          surfaceTop: 186,
          surfaceHeight: 98,
          surfaceRadius: 24,
        ),
      NovynMorphPage.games => const _HeaderSpec(
          circleOne: firstCircle,
          circleTwo: secondCircle,
          surfaceLeft: 20,
          surfaceTop: 186,
          surfaceHeight: 108,
          surfaceRadius: 24,
        ),
      NovynMorphPage.calls => const _HeaderSpec(
          circleOne: firstCircle,
          circleTwo: secondCircle,
          surfaceLeft: 20,
          surfaceTop: 186,
          surfaceHeight: 128,
          surfaceRadius: 24,
        ),
      NovynMorphPage.profile => const _HeaderSpec(
          circleOne: firstCircle,
          circleTwo: secondCircle,
          surfaceLeft: 0,
          surfaceTop: 122,
          surfaceHeight: 116,
          surfaceRadius: 58,
          profileSurface: true,
        ),
      // Settings keeps its original background composition instead of
      // inheriting the Profile circles.
      NovynMorphPage.settings => const _HeaderSpec(
          circleOne: Offset(.20, 30),
          circleTwo: Offset(-.18, -100),
          surfaceLeft: 20,
          surfaceTop: 136,
          surfaceHeight: 56,
          surfaceRadius: 28,
        ),
    };
  }

  static _HeaderSpec lerp(
    _HeaderSpec a,
    _HeaderSpec b,
    double surfaceT,
    double circleT,
  ) =>
      _HeaderSpec(
        circleOne: Offset.lerp(a.circleOne, b.circleOne, circleT)!,
        circleTwo: Offset.lerp(a.circleTwo, b.circleTwo, circleT)!,
        surfaceLeft: a.surfaceLeft + (b.surfaceLeft - a.surfaceLeft) * surfaceT,
        surfaceTop: a.surfaceTop + (b.surfaceTop - a.surfaceTop) * surfaceT,
        surfaceHeight: a.surfaceHeight + (b.surfaceHeight - a.surfaceHeight) * surfaceT,
        surfaceRadius: a.surfaceRadius + (b.surfaceRadius - a.surfaceRadius) * surfaceT,
        profileSurface: surfaceT < .5 ? a.profileSurface : b.profileSurface,
      );
}
