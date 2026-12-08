import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Shared current Novyn wings logo used across branded app surfaces.
class NovynBrandMark extends StatelessWidget {
  final double size;
  const NovynBrandMark({super.key, this.size = 96});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * .24),
        child: SvgPicture.asset(
          'assets/icons/novyn_icon.svg',
          width: size,
          height: size,
          fit: BoxFit.cover,
          semanticsLabel: 'Novyn wings',
        ),
      );
}
