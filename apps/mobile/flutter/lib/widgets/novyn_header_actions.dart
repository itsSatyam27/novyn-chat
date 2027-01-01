import 'package:flutter/material.dart';

import '../services/app_update_service.dart';
import 'user_avatar.dart';
import 'package:novyn/widgets/novyn_icon.dart';

/// Joined search and overflow controls used across the main-tab headers.
class NovynHeaderActions extends StatelessWidget {
  const NovynHeaderActions({
    super.key,
    required this.searchVisible,
    required this.onSearchTap,
    this.searchTapRegionGroupId,
    this.trailingAction,
    this.trailingActions,
  });

  final bool searchVisible;
  final VoidCallback onSearchTap;
  /// Optional shared region ID so the search toggle is treated as part of the
  /// search field when TapRegion handles outside taps.
  final Object? searchTapRegionGroupId;
  final Widget? trailingAction;
  final List<Widget>? trailingActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surface
            : accent.withValues(alpha: .085),
        borderRadius: BorderRadius.circular(999),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TapRegion(
              groupId: searchTapRegionGroupId,
              child: SizedBox(
                width: 44,
                height: 42,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: onSearchTap,
                    child: NovynIcon(
                      searchVisible ? Icons.close_rounded : Icons.search_rounded,
                      color: accent,
                      size: 17,
                    ),
                  ),
                ),
              ),
            ),
            if (trailingActions != null && trailingActions!.isNotEmpty) ...[
              Container(
                width: 1,
                height: 27,
                color: accent.withValues(alpha: isDark ? .28 : .22),
              ),
              for (var index = 0; index < trailingActions!.length; index++) ...[
                SizedBox(
                  width: 44,
                  height: 42,
                  child: trailingActions![index],
                ),
                if (index < trailingActions!.length - 1)
                  Container(
                    width: 1,
                    height: 27,
                    color: accent.withValues(alpha: isDark ? .28 : .22),
                  ),
              ],
            ] else if (trailingAction != null) ...[
              Container(
                width: 1,
                height: 27,
                color: accent.withValues(alpha: isDark ? .28 : .22),
              ),
              SizedBox(
                width: 44,
                height: 42,
                child: trailingAction!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}


/// Profile/settings shortcut shared by the main tab headers.
class NovynHeaderAvatarAction extends StatelessWidget {
  const NovynHeaderAvatarAction({
    super.key,
    required this.name,
    required this.photoUrl,
    required this.onTap,
  });

  final String name;
  final String photoUrl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Settings',
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: colors.primary.withValues(alpha: .22),
                      width: 1.2,
                    ),
                  ),
                  child: ClipOval(
                    child: UserAvatar(
                      name: name,
                      photoUrl: photoUrl,
                      radius: 18,
                      borderWidth: 1,
                      borderColor: colors.surface,
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: AppUpdateService.instance,
                  builder: (context, _) {
                    if (!AppUpdateService.instance.hasAvailableUpdate) {
                      return const SizedBox.shrink();
                    }
                    return Positioned(
                      top: 0,
                      right: 0,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE34D73),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colors.surface,
                            width: 1.5,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
