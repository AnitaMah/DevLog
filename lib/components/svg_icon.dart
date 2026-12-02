import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Renders one of the hand-authored icons under `assets/icons/<name>.svg` -
/// real SVG files (exported/matched to the approved mockup) rendered by
/// flutter_svg, rather than a font glyph or a hand-translated [CustomPainter]
/// path. [color] re-tints the SVG's own stroke via a [ColorFilter], so the
/// files themselves can use any placeholder stroke color.
class SvgIcon extends StatelessWidget {
  final String asset;
  final double size;
  final Color? color;

  const SvgIcon(this.asset, {super.key, this.size = 16, this.color});

  @override
  Widget build(BuildContext context) {
    final tint = color ?? IconTheme.of(context).color ?? Colors.black;
    return SvgPicture.asset(
      'assets/icons/$asset.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
    );
  }
}
