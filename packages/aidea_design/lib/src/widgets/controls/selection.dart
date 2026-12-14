import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../surface/materials.dart';

enum AideaSegmentStyle { glass, flat }

class AideaSegmentedControl<T> extends StatelessWidget {
  const AideaSegmentedControl({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.style = AideaSegmentStyle.glass,
    this.size = AideaSize.regular,
    this.expanded = false,
    this.disabled = const {},
  });
  final Map<T, String> items;
  final T value;
  final ValueChanged<T>? onChanged;
  final AideaSegmentStyle style;
  final AideaSize size;
  final bool expanded;
  final Set<T> disabled;
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final t = context.aidea, c = t.colors, flat = style == AideaSegmentStyle.flat;
    final small = size == AideaSize.small, r = t.radii.pill;
    final index = items.keys.toList().indexOf(value);
    final text = t.typography.control.copyWith(fontSize: small ? (t.touch ? 13 : 12) : (t.touch ? 14 : 13));
    final scale = MediaQuery.textScalerOf(context);
    double width = 0;
    for (final label in items.values) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: text),
        textDirection: Directionality.of(context),
        textScaler: scale,
      )..layout();
      width = math.max(width, painter.width);
      painter.dispose();
    }
    final unit =
        width +
        (small
            ? 18
            : t.touch
            ? 32
            : 26);
    final body = SizedBox(
      width: expanded ? double.infinity : unit * items.length,
      child: Stack(
        children: [
          if (index >= 0)
            Positioned.fill(
              child: AnimatedAlign(
                duration: t.motion.lens,
                curve: AideaMotion.lensCurve,
                alignment: AlignmentDirectional(
                  items.length == 1 ? 0 : index * 2 / (items.length - 1) - 1,
                  0,
                ),
                child: FractionallySizedBox(
                  widthFactor: 1 / items.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: r,
                      color: flat ? (c.isDark ? Colors.white.withValues(alpha: .16) : c.card) : null,
                      gradient: flat
                          ? null
                          : LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color.alphaBlend(c.sheen, c.glassLens), c.glassLens],
                            ),
                      border: Border.all(color: flat ? c.hairline : c.lensRim, width: .5),
                      boxShadow: const [
                        BoxShadow(offset: Offset(0, 1), blurRadius: 3, color: Color.fromRGBO(0, 0, 0, .12)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              for (final entry in items.entries)
                Expanded(
                  child: AideaAction(
                    selected: entry.key == value,
                    disabled: onChanged == null || disabled.contains(entry.key),
                    onPressed: () => onChanged?.call(entry.key),
                    child: Container(
                      constraints: BoxConstraints(
                        minHeight: small ? (t.touch ? 28 : 22) : (t.touch ? 34 : 26),
                      ),
                      child: Center(
                        heightFactor: 1,
                        child: Text(
                          entry.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.copyWith(
                            color: entry.key == value ? c.label : c.labelSecondary,
                            fontWeight: entry.key == value ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    const inset = EdgeInsets.all(3);
    return flat
        ? Container(
            padding: inset,
            decoration: BoxDecoration(color: c.fillSecondary, borderRadius: r),
            child: body,
          )
        : AideaGlassSurface(radius: r, padding: inset, child: body);
  }
}

class AideaSwitch extends StatelessWidget {
  const AideaSwitch({super.key, required this.value, required this.onChanged, this.label});
  final bool value;
  final String? label;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    return Semantics(
      toggled: value,
      child: AideaAction(
        label: label,
        disabled: onChanged == null,
        onPressed: () => onChanged?.call(!value),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: AnimatedContainer(
            duration: t.motion.ms(200),
            width: t.touch ? 51 : 42,
            height: t.touch ? 31 : 25,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(borderRadius: t.radii.pill, color: value ? c.positive : c.fill),
            child: AnimatedAlign(
              duration: t.motion.toggle,
              curve: AideaMotion.toggleCurve,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: AspectRatio(
                aspectRatio: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.onAccent,
                    shape: BoxShape.circle,
                    boxShadow: const [
                      BoxShadow(color: Color.fromRGBO(0, 0, 0, .25), offset: Offset(0, 1), blurRadius: 3),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AideaCheckbox extends StatelessWidget {
  final bool showLabel;
  const AideaCheckbox({
    super.key,
    this.showLabel = false,
    required this.value,
    required this.onChanged,
    this.label,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;
  @override
  Widget build(BuildContext context) => _Check(
    showLabel: showLabel,
    value: value,
    label: label,
    action: onChanged == null ? null : () => onChanged!(!value),
  );
}

class AideaRadio extends StatelessWidget {
  const AideaRadio({super.key, required this.selected, required this.onPressed, this.label});
  final bool selected;
  final VoidCallback? onPressed;
  final String? label;
  @override
  Widget build(BuildContext context) => _Check(value: selected, label: label, action: onPressed, radio: true);
}

class _Check extends StatelessWidget {
  const _Check({
    this.showLabel = false,
    required this.value,
    required this.label,
    required this.action,
    this.radio = false,
  });
  final bool value, radio, showLabel;
  final VoidCallback? action;
  final String? label;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final indicator = SizedBox.square(
      dimension: t.touch ? t.metrics.control : 18,
      child: Center(
        child: AnimatedContainer(
          duration: t.motion.feedback,
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: value && !radio ? c.accentFill : null,
            border: value && !radio
                ? null
                : Border.all(color: value ? c.accent : c.labelTertiary, width: value ? 5.5 : 1.5),
          ),
          child: radio
              ? null
              : AnimatedScale(
                  duration: t.motion.toggle,
                  curve: AideaMotion.toggleCurve,
                  scale: value ? 1 : 0,
                  child: Icon(Icons.check_rounded, size: 13, color: c.onAccent),
                ),
        ),
      ),
    );
    return Semantics(
      checked: value,
      inMutuallyExclusiveGroup: radio,
      child: AideaAction(
        label: label,
        onPressed: action,
        disabled: action == null,
        child: showLabel && label != null
            ? ConstrainedBox(
                constraints: BoxConstraints(minHeight: t.metrics.control),
                child: Row(
                  spacing: 8,
                  children: [
                    indicator,
                    Expanded(child: Text(label!, style: t.typography.body)),
                  ],
                ),
              )
            : indicator,
      ),
    );
  }
}

class AideaChip extends StatelessWidget {
  const AideaChip(this.label, {super.key, this.leading, this.selected = false, required this.onPressed});
  final String label;
  final Widget? leading;
  final bool selected;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, fg = selected ? c.accentInk : c.label;
    return AideaAction(
      onPressed: onPressed,
      disabled: onPressed == null,
      selected: selected,
      child: AnimatedContainer(
        duration: t.motion.feedback,
        constraints: BoxConstraints(minHeight: t.touch ? 36 : 30),
        padding: EdgeInsets.symmetric(horizontal: t.touch ? 15 : 13),
        decoration: BoxDecoration(
          borderRadius: t.radii.pill,
          color: selected ? c.accentTint : c.fillSecondary,
          border: Border.all(width: .5, color: selected ? c.accent.withValues(alpha: .48) : c.hairline),
        ),
        child: IconTheme(
          data: IconThemeData(color: fg, size: t.metrics.smallIcon),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              ?leading,
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: t.typography.body.copyWith(color: fg, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AideaChoiceGroup<T> extends StatelessWidget {
  const AideaChoiceGroup({super.key, required this.items, required this.value, required this.onChanged});
  final Map<T, String> items;
  final T value;
  final ValueChanged<T>? onChanged;
  @override
  Widget build(BuildContext context) {
    final c = context.colors, r = BorderRadius.circular(12);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final e in items.entries)
          AideaAction(
            radius: r,
            selected: e.key == value,
            disabled: onChanged == null,
            onPressed: () => onChanged?.call(e.key),
            child: AnimatedContainer(
              duration: context.aidea.motion.feedback,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: r,
                color: e.key == value ? c.accentTint : c.fillSecondary,
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: r,
                border: Border.all(
                  color: e.key == value ? c.accent : c.hairline,
                  width: e.key == value ? 2 : .5,
                ),
              ),
              child: Text(
                e.value,
                style: context.type.body.copyWith(
                  fontWeight: FontWeight.w500,
                  color: e.key == value ? c.accentInk : c.label,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
