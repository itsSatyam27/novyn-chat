import 'package:flutter/material.dart';
import 'package:novyn/services/haptic_service.dart';
import '../theme/novyn_theme.dart';
import 'package:novyn/widgets/novyn_icon.dart';

/// Large pastel settings tile with a circular icon holder and optional action.
class SettingsFeatureTile extends StatelessWidget {
  const SettingsFeatureTile({
    super.key,
    required this.title,
    required this.icon,
    required this.tint,
    this.trailing,
    this.stackTrailing = false,
    this.onTap,
    this.height = 142,
    this.iconColor = const Color(0xFF29243F),
    this.titleColor,
  });

  final String title;
  final IconData icon;
  final Color tint;
  final Widget? trailing;
  final bool stackTrailing;
  final VoidCallback? onTap;
  final double height;
  final Color iconColor;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? NovynTheme.cardBg(context) : tint;
    final ink = titleColor ??
        (dark ? const Color(0xFFF0EFFF) : const Color(0xFF211D2B));

    return Material(
      color: background,
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                HapticService.vibrate(NovynHapticType.selection);
                onTap!();
              },
        borderRadius: BorderRadius.circular(28),
        child: Container(
          height: height,
          padding: EdgeInsets.all(stackTrailing ? 12 : 17),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: dark
                ? Border.all(color: const Color(0xFF2E2D3A))
                : null,
          ),
          child: stackTrailing
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: NovynIcon(icon, color: iconColor, size: 21),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ink,
                        fontSize: 14.5,
                        height: 1.12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.2,
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(height: 5),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 150),
                          child: trailing!,
                        ),
                      ),
                    ],
                  ],
                )
              : Stack(
                  children: [
                    Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: NovynIcon(icon, color: iconColor, size: 23),
                      ),
                    ),
                    if (trailing != null)
                      Align(
                        alignment: Alignment.topRight,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 150),
                          child: trailing!,
                        ),
                      ),
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: trailing == null ? 0 : 2,
                        ),
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ink,
                            fontSize: 15.5,
                            height: 1.15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.25,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
