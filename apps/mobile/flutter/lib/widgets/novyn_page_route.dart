import 'package:flutter/material.dart';

/// Short, subtle transitions for pushed Novyn screens.
class NovynPageRoute<T> extends PageRouteBuilder<T> {
  NovynPageRoute({
    required Widget child,
    RouteSettings? settings,
    bool settingsPage = false,
    bool chatPage = false,
  }) : super(
          settings: settings,
          // Keep chat navigation responsive while the shared avatar morphs.
          // The old 440/380ms route duration made every chat open feel delayed.
          transitionDuration: Duration(
            milliseconds: chatPage ? 240 : (settingsPage ? 175 : 220),
          ),
          reverseTransitionDuration: Duration(
            milliseconds: chatPage ? 200 : (settingsPage ? 155 : 185),
          ),
          pageBuilder: (context, animation, secondaryAnimation) => child,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            final slide = Tween<Offset>(
              begin: Offset(
                chatPage ? 0.018 : (settingsPage ? 0.012 : 0.02),
                0,
              ),
              end: Offset.zero,
            ).animate(curved);

            if (settingsPage || chatPage) {
              // Chat timelines are large and frequently repaint. Avoid the
              // opacity save-layer so route motion stays smooth on mid-range
              // devices; isolate the incoming page during the transition.
              return SlideTransition(
                position: slide,
                child: RepaintBoundary(child: child),
              );
            }

            final fade = Tween<double>(
              begin: 0.94,
              end: 1,
            ).animate(curved);
            return SlideTransition(
              position: slide,
              child: FadeTransition(
                opacity: fade,
                child: child,
              ),
            );
          },
        );
}
