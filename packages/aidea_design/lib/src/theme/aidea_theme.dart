import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../tokens/colors.dart';
import '../tokens/metrics.dart';

@immutable
class AideaThemeData extends ThemeExtension<AideaThemeData> {
  const AideaThemeData({
    this.brightness = Brightness.light,
    this.density = AideaDensity.auto,
    this.reducedTransparency = false,
    this.reducedMotion = false,
  });
  final Brightness brightness;
  final AideaDensity density;
  final bool reducedTransparency, reducedMotion;
  bool get touch => density.resolve(defaultTargetPlatform) == AideaDensity.touch;
  AideaColors get colors => AideaColors(brightness);
  AideaRadii get radii => AideaRadii(touch);
  AideaControlMetrics get metrics => AideaControlMetrics(touch);
  AideaTypography get typography => AideaTypography(colors, touch);
  AideaMotion get motion => AideaMotion(reducedMotion);
  AideaGlassSpec glass(AideaGlassTier tier) => AideaGlassSpec(tier, colors);
  @override
  AideaThemeData copyWith({
    Brightness? brightness,
    AideaDensity? density,
    bool? reducedTransparency,
    bool? reducedMotion,
  }) => AideaThemeData(
    brightness: brightness ?? this.brightness,
    density: density ?? this.density,
    reducedTransparency: reducedTransparency ?? this.reducedTransparency,
    reducedMotion: reducedMotion ?? this.reducedMotion,
  );
  // Keep contrast pairs and input geometry atomic during host theme transitions.
  @override
  AideaThemeData lerp(AideaThemeData? other, double t) => other == null || t < .5 ? this : other;
  ThemeData toMaterialTheme() {
    final c = colors, t = typography;
    return ThemeData(
      brightness: brightness,
      extensions: [this],
      colorScheme: ColorScheme.fromSeed(seedColor: c.accent, brightness: brightness).copyWith(
        primary: c.accentFill,
        onPrimary: c.onAccent,
        surface: c.bg,
        onSurface: c.label,
        error: c.critical,
        outline: c.separator,
      ),
      textTheme: TextTheme(
        bodyMedium: t.body,
        bodyLarge: t.body,
        titleLarge: t.title,
        titleMedium: t.heading,
        labelLarge: t.control,
      ),
      scaffoldBackgroundColor: c.bg,
      dividerColor: c.separator,
      iconTheme: IconThemeData(color: c.icon, size: metrics.icon),
      splashFactory: NoSplash.splashFactory,
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.card,
        contentTextStyle: t.body.copyWith(color: c.label),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(width: .5, color: c.separator),
        ),
      ),
      hoverColor: c.hover,
      focusColor: c.accentTint,
      textSelectionTheme: TextSelectionThemeData(cursorColor: c.accent, selectionColor: c.accentTint),
    );
  }
}

class AideaTheme extends StatelessWidget {
  const AideaTheme({super.key, required this.data, required this.child});
  final AideaThemeData data;
  final Widget child;
  static AideaThemeData of(BuildContext context) {
    final host = Theme.of(context);
    final data = host.extension<AideaThemeData>() ?? AideaThemeData(brightness: host.brightness);
    return data.copyWith(
      density: data.density.resolve(host.platform),
      reducedMotion: data.reducedMotion || MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: data.toMaterialTheme(),
    child: DefaultTextStyle(
      style: data.typography.body,
      child: IconTheme(
        data: IconThemeData(size: data.metrics.icon, color: data.colors.icon),
        child: child,
      ),
    ),
  );
}

extension AideaContext on BuildContext {
  AideaThemeData get aidea => AideaTheme.of(this);
  AideaColors get colors => aidea.colors;
  AideaTypography get type => aidea.typography;
}
