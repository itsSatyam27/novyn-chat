import 'package:flutter/material.dart';

/// Short, subtle transitions for pushed Novyn screens.
class NovynPageRoute<T> extends PageRouteBuilder<T> {
  NovynPageRoute({
    required Widget child,
    RouteSettings? settings,
    bool settingsPage = false,
  }) : super(
          settings: settings,
          transitionDuration: Duration(
            milliseconds: settingsPage ? 175 : 220,
          ),
          reverseTransitionDuration: Duration(
            milliseconds: settingsPage ? 155 : 185,
          ),
          pageBuilder: (context, animation, secondaryAnimation) => child,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            final slide = Tween<Offset>(
              begin: Offset(settingsPage ? 0.012 : 0.02, 0),
              end: Offset.zero,
            ).animate(curved);

            if (settingsPage) {
              // These screens contain several cards/grids. Keep their static
              // subtree isolated and avoid an opacity save-layer during entry.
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
