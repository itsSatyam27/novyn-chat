import 'package:flutter/material.dart';

/// A shared, fixed two-column player grid used in offline and online matches.
/// With the four-player Raja Mantri roster, this always renders exactly 2 rows.
class RajaMantriPlayerGrid extends StatelessWidget {
  const RajaMantriPlayerGrid({
    super.key,
    required this.children,
    this.spacing = 10,
    this.tileHeight,
  });

  final List<Widget> children;
  final double spacing;
  final double? tileHeight;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth = (constraints.maxWidth - spacing) / 2;
        final resolvedTileHeight = tileHeight ??
            (tileWidth / 1.55).clamp(104.0, 140.0).toDouble();
        return GridView.builder(
          key: const ValueKey('raja-mantri-player-grid'),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: children.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: spacing,
            mainAxisSpacing: spacing,
            mainAxisExtent: resolvedTileHeight,
          ),
          itemBuilder: (context, index) => children[index],
        );
      },
    );
  }
}
