import 'package:flutter/material.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/colors.dart';
import '../../tokens/metrics.dart';

class AideaBadge extends StatelessWidget {
  const AideaBadge(this.label, {super.key, this.subtle = false});
  final bool subtle;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 18, minWidth: 18),
    padding: const EdgeInsets.symmetric(horizontal: 6),
    decoration: BoxDecoration(
      color: subtle ? context.colors.accentTint : context.colors.accentFill,
      borderRadius: subtle ? BorderRadius.circular(AideaRadii.subtleBadge) : context.aidea.radii.pill,
    ),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: context.type.control.copyWith(
        fontSize: subtle ? 10.5 : 11,
        height: 1.62,
        color: subtle ? context.colors.accent : context.colors.onAccent,
        fontFeatures: AideaTypography.tabularFigures,
      ),
    ),
  );
}

/// Fixed-contrast caption paired with the iOS launch storyboard.
class AideaLaunchCaption extends StatelessWidget {
  const AideaLaunchCaption({super.key, required this.fontSize});

  static const initialFontSize = 14.0;
  static const padding = EdgeInsets.symmetric(horizontal: AideaSpacing.s2, vertical: AideaSpacing.s1);

  /// Already resolved against Dynamic Type by the launch handoff.
  final double fontSize;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AideaColors.launchCaptionBacking,
      borderRadius: BorderRadius.circular(AideaRadii.subtleBadge),
    ),
    child: Padding(
      padding: padding,
      child: Text(
        'LOADING',
        textScaler: TextScaler.noScaling,
        style: context.type.control.copyWith(
          color: AideaColors.launchCaptionInk,
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
  );
}

enum AideaStatus { ok, bad, mid, idle }

class AideaStatusBadge extends StatelessWidget {
  const AideaStatusBadge(this.label, {super.key, required this.status});
  final AideaStatus status;
  final String label;
  @override
  Widget build(BuildContext context) {
    final c = context.colors,
        color = switch (status) {
          AideaStatus.ok => c.positive,
          AideaStatus.bad => c.critical,
          AideaStatus.mid => c.caution,
          AideaStatus.idle => c.labelTertiary,
        };
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: const SizedBox.square(dimension: 7),
        ),
        Flexible(
          child: Text(
            label,
            style: context.type.caption.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class AideaCountPill extends StatelessWidget {
  const AideaCountPill(this.count, {super.key});
  final int count;
  @override
  Widget build(BuildContext context) => Text(
    '$count',
    style: context.type.caption.copyWith(
      color: context.colors.labelTertiary,
      fontFeatures: AideaTypography.tabularFigures,
      fontSize: context.aidea.touch ? 14 : 12,
    ),
  );
}

class AideaKeycap extends StatelessWidget {
  const AideaKeycap(this.keys, {super.key});
  final String keys;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: context.colors.fillSecondary,
      borderRadius: BorderRadius.circular(5),
      border: Border.all(width: .5, color: context.colors.hairline),
    ),
    child: Text(
      keys,
      style: context.type.caption.copyWith(
        fontSize: 11,
        letterSpacing: .22,
        height: 1.25,
        color: context.colors.labelSecondary,
      ),
    ),
  );
}

class AideaProgressBar extends StatelessWidget {
  const AideaProgressBar({super.key, required this.value});
  final double value;
  @override
  Widget build(BuildContext context) => Semantics(
    value: '${(value.clamp(0, 1) * 100).round()}%',
    child: ClipRRect(
      borderRadius: context.aidea.radii.pill,
      child: ColoredBox(
        color: context.colors.fill,
        child: Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: value.clamp(0, 1).toDouble()),
            duration: context.aidea.motion.ms(300),
            builder: (context, v, _) => FractionallySizedBox(
              widthFactor: v,
              child: Container(height: 2, color: context.colors.accent),
            ),
          ),
        ),
      ),
    ),
  );
}

class AideaProgressRing extends StatelessWidget {
  const AideaProgressRing({super.key, this.value, this.size = 18, this.color});
  final double? value;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: TweenAnimationBuilder<double>(
      duration: context.aidea.motion.ms(300),
      tween: Tween(end: value?.clamp(0, 1).toDouble() ?? .72),
      builder: (context, progress, _) => CircularProgressIndicator(
        value: value == null && !context.aidea.reducedMotion ? null : progress,
        color: color ?? context.colors.accent,
        backgroundColor: context.colors.fill,
        strokeCap: StrokeCap.round,
        strokeWidth: size < 16 ? 1.5 : 2,
        strokeAlign: -1,
        padding: EdgeInsets.zero,
      ),
    ),
  );
}
