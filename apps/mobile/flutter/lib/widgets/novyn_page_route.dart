import 'package:flutter/material.dart';

/// Shared page transition used by MaterialPageRoute throughout Novyn.
///
/// It keeps the outgoing page mounted and gives the incoming page a restrained
/// scale/position handoff. Hero widgets continue to fly above this transition,
/// so matching avatars and cards can morph between screens without scaling the
/// entire app surface aggressively.
class NovynPageTransitionsBuilder extends PageTransitionsBuilder {
  const NovynPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;

    final primary = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final secondary = CurvedAnimation(
      parent: secondaryAnimation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    final opacity = Tween<double>(begin: 0, end: 1).animate(primary);
    final scale = Tween<double>(begin: .985, end: 1).animate(primary);
    final offset = Tween<Offset>(
      begin: const Offset(.012, 0),
      end: Offset.zero,
    ).animate(primary);

    // The previous page yields just a little space to the incoming page.
    final underlayScale = Tween<double>(begin: 1, end: .996).animate(secondary);
    final underlayOpacity =
        Tween<double>(begin: 1, end: .985).animate(secondary);

    return FadeTransition(
      opacity: opacity,
      child: SlideTransition(
        position: offset,
        child: ScaleTransition(
          scale: scale,
          child: FadeTransition(
            opacity: underlayOpacity,
            child: ScaleTransition(
              scale: underlayScale,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact transitions for explicit Novyn page pushes.
class NovynPageRoute<T> extends PageRouteBuilder<T> {
  NovynPageRoute({
    required Widget child,
    RouteSettings? settings,
    bool settingsPage = false,
    bool chatPage = false,
  }) : super(
          settings: settings,
          transitionDuration: Duration(
            milliseconds: chatPage ? 210 : (settingsPage ? 195 : 220),
          ),
          reverseTransitionDuration: Duration(
            milliseconds: chatPage ? 190 : (settingsPage ? 175 : 185),
          ),
          pageBuilder: (context, animation, secondaryAnimation) => child,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (MediaQuery.disableAnimationsOf(context)) return child;

            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );

            final opacity = Tween<double>(begin: 0, end: 1).animate(curved);
            final scale = Tween<double>(
              begin: chatPage ? .985 : (settingsPage ? .992 : .985),
              end: 1,
            ).animate(curved);

            if (chatPage) {
              // Keep chat entry simple: a small zoom-fade avoids a second,
              // competing avatar movement in the conversation header.
              return FadeTransition(
                opacity: opacity,
                child: ScaleTransition(
                  scale: scale,
                  child: RepaintBoundary(child: child),
                ),
              );
            }

            final slide = Tween<Offset>(
              begin: Offset(settingsPage ? .006 : .012, 0),
              end: Offset.zero,
            ).animate(curved);

            return FadeTransition(
              opacity: opacity,
              child: SlideTransition(
                position: slide,
                child: ScaleTransition(
                  scale: scale,
                  child: RepaintBoundary(child: child),
                ),
              ),
            );
          },
        );
}
