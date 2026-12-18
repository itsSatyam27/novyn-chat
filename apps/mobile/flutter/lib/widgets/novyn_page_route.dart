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
          transitionDuration: Duration(
            milliseconds: chatPage ? 200 : (settingsPage ? 175 : 220),
          ),
          reverseTransitionDuration: Duration(
            milliseconds: chatPage ? 180 : (settingsPage ? 155 : 185),
          ),
          pageBuilder: (context, animation, secondaryAnimation) => child,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );

            if (chatPage) {
              final opacity = Tween<double>(
                begin: 0,
                end: 1,
              ).animate(curved);
              final scale = Tween<double>(
                begin: 0.98,
                end: 1,
              ).animate(curved);

              // Keep chat entry motion simple and avoid a second avatar morph.
              return FadeTransition(
                opacity: opacity,
                child: ScaleTransition(
                  scale: scale,
                  child: RepaintBoundary(child: child),
                ),
              );
            }

            final slide = Tween<Offset>(
              begin: Offset(settingsPage ? 0.012 : 0.02, 0),
              end: Offset.zero,
            ).animate(curved);

            if (settingsPage) {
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
