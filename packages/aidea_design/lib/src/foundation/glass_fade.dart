import 'package:flutter/material.dart';

/// On macOS, opacity above a backdrop puts the last filter in a saveLayer.
/// After a display gamut change Impeller may then blit a cached 8-bit target
/// to a 10-bit surface (or vice versa). Keep the filter in the root pass and
/// let the outermost glass surface fade its foreground separately.
class GlassFade extends InheritedWidget {
  const GlassFade({super.key, required this.opacity, required super.child});

  final Animation<double> opacity;

  static Animation<double>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassFade>()?.opacity;

  static Widget transition({required Animation<double> opacity, required Widget child}) => Builder(
    builder: (context) => Theme.of(context).platform == TargetPlatform.macOS
        ? GlassFade(opacity: opacity, child: child)
        : FadeTransition(opacity: opacity, child: child),
  );

  @override
  bool updateShouldNotify(GlassFade oldWidget) => opacity != oldWidget.opacity;
}
