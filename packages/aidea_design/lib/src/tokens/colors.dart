import 'package:flutter/material.dart';

/// Semantic palette from .app and .app.dark in the V3 design.
@immutable
class AideaColors {
  const AideaColors(this.brightness);
  static const light = AideaColors(Brightness.light);
  static const dark = AideaColors(Brightness.dark);
  final Brightness brightness;
  bool get isDark => brightness == Brightness.dark;
  Color get bg => isDark ? const Color(0xff1E1E1F) : const Color(0xffFFFFFF);
  Color get bgSecondary => isDark ? const Color(0xff161617) : const Color(0xffF6F5F2);
  Color get card => isDark ? const Color(0xff272729) : const Color(0xffFFFFFF);
  Color get page => isDark ? const Color(0xff222224) : const Color(0xffFFFFFF);
  Color get bubble => isDark ? const Color(0xff2E2D2C) : const Color(0xffF3EFEA);
  Color get code => isDark ? const Color(0xff18181A) : const Color(0xffF6F5F2);
  Color get label => isDark ? const Color(0xffF5F5F7) : const Color(0xff1D1D1F);
  Color get labelSecondary => isDark ? const Color(0xffAEAEB2) : const Color(0xff636366);
  Color get labelTertiary => isDark ? const Color(0xff8A8A8E) : const Color(0xff8E8E93);
  Color get icon => isDark ? const Color(0xffE5E5EA) : const Color(0xff3A3A3C);
  Color get separator =>
      isDark ? const Color.fromRGBO(84, 84, 88, .5) : const Color.fromRGBO(60, 60, 67, .12);
  Color get hairline =>
      isDark ? const Color.fromRGBO(255, 255, 255, .09) : const Color.fromRGBO(0, 0, 0, .08);
  Color get fill =>
      isDark ? const Color.fromRGBO(118, 118, 128, .24) : const Color.fromRGBO(120, 120, 128, .12);
  Color get fillSecondary =>
      isDark ? const Color.fromRGBO(118, 118, 128, .14) : const Color.fromRGBO(120, 120, 128, .07);
  Color get hover => isDark ? const Color.fromRGBO(255, 255, 255, .06) : const Color.fromRGBO(0, 0, 0, .045);
  Color get pressed => isDark ? const Color.fromRGBO(255, 255, 255, .12) : const Color.fromRGBO(0, 0, 0, .08);
  static const starterReport = Color(0xff4c7bb5);
  static const starterTravel = Color(0xff3e8e6e);
  static const starterFile = Color(0xffc9962b);
  static const starterCompare = Color(0xff8a64b0);
  Color get accent => isDark ? const Color(0xffF0703F) : const Color(0xffD4572C);
  Color get accentFill => const Color(0xffB8461F);
  Color get accentTint =>
      isDark ? const Color.fromRGBO(240, 112, 63, .20) : const Color.fromRGBO(212, 87, 44, .12);
  Color get onAccent => const Color(0xffffffff);
  Color get positive => isDark ? const Color(0xff30D158) : const Color(0xff248A3D);
  Color get caution => isDark ? const Color(0xffFF9F0A) : const Color(0xffC93400);
  Color get critical => isDark ? const Color(0xffFF453A) : const Color(0xffD70015);
  Color get blue => isDark ? const Color(0xff0A84FF) : const Color(0xff007AFF);
  Color get purple => isDark ? const Color(0xffBF5AF2) : const Color(0xffAF52DE);
  // Keep both colors opaque and fixed across appearance changes at launch.
  // The backing uses the light subtle-badge tint strength; the ink mixes the
  // same purple into the high-contrast primary label.
  static final launchCaptionBacking = Color(
    Color.alphaBlend(light.purple.withValues(alpha: light.accentTint.a), light.bg).toARGB32(),
  );
  static final launchCaptionInk = Color(
    Color.alphaBlend(light.purple.withValues(alpha: .30), light.label).toARGB32(),
  );
  Color get scrim => isDark ? const Color.fromRGBO(0, 0, 0, .42) : const Color.fromRGBO(0, 0, 0, .18);
  Color get glassClear =>
      isDark ? const Color.fromRGBO(30, 30, 32, .30) : const Color.fromRGBO(255, 255, 255, .28);
  Color get glassRegular =>
      isDark ? const Color.fromRGBO(44, 44, 47, .58) : const Color.fromRGBO(255, 255, 255, .60);
  Color get glassThick =>
      isDark ? const Color.fromRGBO(36, 36, 38, .86) : const Color.fromRGBO(250, 249, 247, .86);
  Color get glassRim =>
      isDark ? const Color.fromRGBO(255, 255, 255, .22) : const Color.fromRGBO(255, 255, 255, .95);
  Color get glassRimSecondary =>
      isDark ? const Color.fromRGBO(255, 255, 255, .05) : const Color.fromRGBO(255, 255, 255, .40);
  Color get glassEdge => isDark ? const Color.fromRGBO(0, 0, 0, .55) : const Color.fromRGBO(0, 0, 0, .075);
  Color get glassLens =>
      isDark ? const Color.fromRGBO(255, 255, 255, .13) : const Color.fromRGBO(120, 120, 128, .15);
  Color get menuHover => isDark ? const Color.fromRGBO(255, 255, 255, .10) : glassLens;
  Color get menuSeparator => isDark ? const Color.fromRGBO(255, 255, 255, .12) : separator;
  Color get workspaceMenuIcon => isDark ? const Color(0xff8FB3E6) : starterReport;
  Color get overlayRim => isDark ? const Color.fromRGBO(255, 255, 255, .10) : glassRim;
  Color get overlayInnerEdge => isDark ? const Color.fromRGBO(255, 255, 255, .13) : Colors.transparent;
  Color get overlayEdge => isDark ? const Color.fromRGBO(0, 0, 0, .70) : glassEdge;
  Color get glassSolidEdge => isDark ? const Color(0x40FFFFFF) : const Color(0x30000000);
  Color get lensRim => const Color.fromRGBO(255, 255, 255, .4);
  Color get sheen => Colors.white.withValues(alpha: isDark ? .045 : .13);
  Color get accentInk => isDark ? accent : accentFill;
  BoxShadow get focusHalo => BoxShadow(color: accentTint, spreadRadius: 3, blurRadius: 2);
  Color get glassSolid => isDark ? const Color(0xff2C2C2E) : const Color(0xffF7F6F4);
  Color get glassSolidThick => isDark ? const Color(0xff262628) : const Color(0xffFBFAF9);
  Map<String, Color> get swatches => {
    'bg': bg,
    'bgSecondary': bgSecondary,
    'card': card,
    'page': page,
    'bubble': bubble,
    'code': code,
    'label': label,
    'labelSecondary': labelSecondary,
    'labelTertiary': labelTertiary,
    'icon': icon,
    'separator': separator,
    'hairline': hairline,
    'fill': fill,
    'fillSecondary': fillSecondary,
    'hover': hover,
    'pressed': pressed,
    'accent': accent,
    'accentFill': accentFill,
    'accentTint': accentTint,
    'onAccent': onAccent,
    'positive': positive,
    'caution': caution,
    'critical': critical,
    'blue': blue,
    'purple': purple,
    'scrim': scrim,
    'glassClear': glassClear,
    'glassRegular': glassRegular,
    'glassThick': glassThick,
    'glassRim': glassRim,
    'glassRimSecondary': glassRimSecondary,
    'glassEdge': glassEdge,
    'glassLens': glassLens,
    'glassSolid': glassSolid,
    'glassSolidThick': glassSolidThick,
  };
  List<BoxShadow> get cardShadow => [
    if (isDark)
      const BoxShadow(color: Color.fromRGBO(255, 255, 255, .06), spreadRadius: .5)
    else
      const BoxShadow(offset: Offset(0, 1), blurRadius: 2, color: Color.fromRGBO(0, 0, 0, .05)),
    BoxShadow(
      offset: const Offset(0, 6),
      blurRadius: 18,
      color: isDark ? const Color.fromRGBO(0, 0, 0, .28) : const Color.fromRGBO(40, 30, 20, .06),
    ),
  ];

  /// The prototype's `drop-shadow` filter under the AIdea bulb.
  List<BoxShadow> get appIconShadow => isDark
      ? const [BoxShadow(offset: Offset(0, 4), blurRadius: 12, color: Color.fromRGBO(0, 0, 0, .4))]
      : const [
          BoxShadow(blurRadius: .5, color: Color.fromRGBO(0, 0, 0, .28)),
          BoxShadow(offset: Offset(0, 3), blurRadius: 8, color: Color.fromRGBO(60, 40, 20, .10)),
        ];

  /// The phone sign-in hero floats the bulb on a warm glow in light mode.
  List<BoxShadow> get heroIconShadow => isDark
      ? appIconShadow
      : const [BoxShadow(offset: Offset(0, 12), blurRadius: 24, color: Color.fromRGBO(200, 80, 40, .25))];
  List<BoxShadow> get glassShadow => [
    BoxShadow(
      offset: const Offset(0, 10),
      blurRadius: 30,
      color: isDark ? const Color.fromRGBO(0, 0, 0, .42) : const Color.fromRGBO(20, 16, 12, .10),
    ),
    BoxShadow(
      offset: const Offset(0, 1),
      blurRadius: 3,
      color: isDark ? const Color.fromRGBO(0, 0, 0, .30) : const Color.fromRGBO(20, 16, 12, .06),
    ),
  ];
}
