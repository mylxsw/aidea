import 'package:flutter/material.dart';

import '../../theme/aidea_theme.dart';

/// The AIdea bulb as the prototype draws it in the sidebar, welcome, sign-in
/// and about screens: a 23% rounded square on a soft contact shadow.
class AideaAppIcon extends StatelessWidget {
  const AideaAppIcon({super.key, required this.size, this.hero = false});
  final double size;

  /// Uses the warmer, deeper shadow of the phone sign-in hero.
  final bool hero;

  @override
  Widget build(BuildContext context) {
    final c = context.aidea.colors, r = BorderRadius.circular(size * .23);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: r, boxShadow: hero ? c.heroIconShadow : c.appIconShadow),
      child: ClipRRect(
        borderRadius: r,
        child: Image.asset(
          'assets/aidea.webp',
          package: 'aidea_design',
          width: size,
          height: size,
          excludeFromSemantics: true,
        ),
      ),
    );
  }
}
