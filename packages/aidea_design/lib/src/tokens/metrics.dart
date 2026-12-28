import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'colors.dart';

enum AideaDensity {
  auto,
  pointer,
  touch;

  AideaDensity resolve(TargetPlatform platform) => this != auto
      ? this
      : switch (platform) {
          TargetPlatform.iOS || TargetPlatform.android || TargetPlatform.fuchsia => touch,
          _ => pointer,
        };
}

enum AideaViewportClass {
  compact,
  medium,
  expanded;

  static AideaViewportClass fromWidth(double width) => width < 640
      ? compact
      : width < 1024
      ? medium
      : expanded;
}

abstract final class AideaSpacing {
  // Native controls start at x=24 and end at x=84 on macOS 27.
  static const double macWindowControls = 100;
  static const double sidebarIcon = 30, messageMaxWidth = 700;
  static const double attachmentGap = 6, messageInset = 28, sidebarToolbar = 40;
  static const double s1 = 4, s2 = 8, s3 = 12, s4 = 16, s5 = 20, s6 = 24, s8 = 32;
  static const values = [s1, s2, s3, s4, s5, s6, s8];
}

@immutable
class AideaRadii {
  const AideaRadii(this.touch);
  static const double subtleBadge = 6;
  final bool touch;
  double get control => 999;
  double get card => touch ? 22 : 16;
  double get sheet => 26;
  BorderRadius sheetBorder(double viewportWidth) => touch && viewportWidth < 640
      ? const BorderRadius.vertical(top: Radius.circular(38), bottom: Radius.circular(46))
      : BorderRadius.circular(sheet);
  double get composer => touch ? 28 : 24;
  double get menu => 14;
  double get multi => 20;
  double get row => touch ? 12 : 9;
  BorderRadius get pill => BorderRadius.circular(control);
}

enum AideaSize { regular, small }

@immutable
class AideaControlMetrics {
  const AideaControlMetrics(this.touch);
  final bool touch;
  double get control => touch ? 44 : 30;
  double get small => touch ? 34 : 24;
  double get fontSize => touch ? 15 : 13;
  double get listInset => touch ? 16 : 14;
  double get leadingSlot => 28;
  double get listGap => 12;
  double get hairline => .5;
  double get icon => touch ? 21 : 18;
  double get smallIcon => touch ? 17 : 15;
  double get menuFontSize => touch ? 16 : 13;
  double get menuSubtitleFontSize => touch ? 12.5 : 11;
  double menuRowHeight({required bool hasSubtitle}) => hasSubtitle ? (touch ? 50 : 38) : control;
  double height(AideaSize size) => size == AideaSize.small ? small : control;
}

@immutable
class AideaTypography {
  const AideaTypography(this.colors, this.touch);
  final AideaColors colors;
  final bool touch;
  static const tabularFigures = [FontFeature.tabularFigures()];
  TextStyle get body => TextStyle(
    fontFamily: switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'CupertinoSystemText',
      TargetPlatform.windows => 'Segoe UI',
      _ => null,
    },
    leadingDistribution: TextLeadingDistribution.even,
    fontFamilyFallback: const ['PingFang SC', 'Microsoft YaHei', 'Noto Sans SC', 'Noto Sans CJK SC'],
    fontSize: touch ? 15 : 13,
    color: colors.label,
    height: 1.45,
  );
  TextStyle get display =>
      body.copyWith(fontSize: touch ? 32 : 28, fontWeight: FontWeight.w700, letterSpacing: -.56, height: 1.2);
  TextStyle get sidebarBrand =>
      heading.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.15, height: 1.2);
  TextStyle get title => body.copyWith(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -.19);
  TextStyle get heading => body.copyWith(fontSize: touch ? 17 : 15, fontWeight: FontWeight.w600);
  TextStyle get control => body.copyWith(fontWeight: FontWeight.w600, height: 1.2);
  TextStyle get caption => body.copyWith(fontSize: touch ? 13 : 12, color: colors.labelSecondary);
  TextStyle get mono => body.copyWith(
    fontFamily: 'Menlo',
    fontFamilyFallback: const ['Consolas', 'PingFang SC', 'Microsoft YaHei', 'Noto Sans SC', 'monospace'],
    fontSize: touch ? 13 : 12,
    fontFeatures: tabularFigures,
    height: 1.6,
  );
}

@immutable
class AideaMotion {
  const AideaMotion(this.reduced);
  final bool reduced;
  Duration ms(int value) => reduced ? Duration.zero : Duration(milliseconds: value);
  Duration get feedback => ms(150);
  Duration get toggle => ms(250);
  Duration get lens => ms(420);
  Duration get sheet => ms(320);
  Duration get drawer => ms(380);
  static const lensCurve = Cubic(.3, 1.5, .5, 1);
  static const toggleCurve = Cubic(.3, 1.4, .5, 1);
  static const selectorCurve = Cubic(.3, 1.3, .5, 1);
  static const sheetCurve = Cubic(.3, 1.25, .5, 1);
  static const drawerCurve = Cubic(.3, 1.15, .5, 1);
}

enum AideaGlassTier { clear, regular, thick }

@immutable
class AideaGlassSpec {
  const AideaGlassSpec(this.tier, this.colors);
  final AideaGlassTier tier;
  final AideaColors colors;
  double get blur => tier == AideaGlassTier.thick ? 34 : 22;
  static const saturation = 1.9;
  Color get tint => switch (tier) {
    AideaGlassTier.clear => colors.glassClear,
    AideaGlassTier.regular => colors.glassRegular,
    AideaGlassTier.thick => colors.glassThick,
  };
  Color get solid => tier == AideaGlassTier.thick ? colors.glassSolidThick : colors.glassSolid;
  List<BoxShadow> get shadow => tier == AideaGlassTier.clear
      ? const [BoxShadow(color: Color.fromRGBO(0, 0, 0, .10), offset: Offset(0, 6), blurRadius: 20)]
      : colors.glassShadow;
}
