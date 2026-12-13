import 'package:flutter/material.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../surface/materials.dart';
import 'indicators.dart';

enum AideaButtonRole { primary, secondary, glass, text, danger }

class AideaButton extends StatelessWidget {
  const AideaButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.role = AideaButtonRole.secondary,
    this.size = AideaSize.regular,
    this.leading,
    this.trailing,
    this.loading = false,
    this.disabled = false,
    this.expanded = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final AideaButtonRole role;
  final AideaSize size;
  final Widget? leading, trailing;
  final bool loading, disabled, expanded;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, small = size == AideaSize.small;
    final (bg, fg) = switch (role) {
      AideaButtonRole.primary => (c.accentFill, c.onAccent),
      AideaButtonRole.secondary => (c.fill, c.label),
      AideaButtonRole.glass => (c.glassLens, c.label),
      AideaButtonRole.text => (Colors.transparent, c.accent),
      AideaButtonRole.danger => (c.critical.withValues(alpha: .12), c.critical),
    };
    final joined = _Joined.of(context);
    final r = joined ? BorderRadius.zero : t.radii.pill;
    final icon = t.metrics.smallIcon;
    Widget result = AideaAction(
      onPressed: onPressed,
      busy: loading,
      label: loading ? label : null,
      disabled: disabled || (!loading && onPressed == null),
      radius: r,
      child: Container(
        width: expanded ? double.infinity : null,
        constraints: BoxConstraints(minHeight: t.metrics.height(size)),
        padding: EdgeInsets.symmetric(
          horizontal: small
              ? 12
              : role == AideaButtonRole.text
              ? (t.touch ? 16 : 12)
              : t.touch
              ? 20
              : 16,
        ),
        decoration: BoxDecoration(color: bg, borderRadius: r),
        child: IconTheme(
          data: IconThemeData(size: icon, color: fg),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 6,
            children: [
              if (loading) AideaProgressRing(size: icon, color: fg) else ?leading,
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.typography.control.copyWith(
                    color: fg,
                    fontSize: small ? (t.touch ? 13 : 12) : t.metrics.fontSize,
                    fontWeight: role == AideaButtonRole.text ? FontWeight.w500 : FontWeight.w600,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
    if (role == AideaButtonRole.glass && !joined) {
      result = AideaGlassSurface(radius: r, padding: const EdgeInsets.all(3), child: result);
    }
    return result;
  }
}

enum AideaIconButtonStyle { glass, subtle, ghost, close }

class AideaIconButton extends StatelessWidget {
  const AideaIconButton(
    this.icon, {
    super.key,
    required this.onPressed,
    required this.tooltip,
    this.style = AideaIconButtonStyle.ghost,
    this.active = false,
    this.size = AideaSize.regular,
  });
  const AideaIconButton.close({super.key, required this.onPressed, this.tooltip = '关闭'})
    : style = AideaIconButtonStyle.close,
      icon = Icons.close_rounded,
      size = AideaSize.regular,
      active = false;
  final IconData icon;
  final AideaIconButtonStyle style;
  final AideaSize size;
  final bool active;
  final String tooltip;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final glass = style == AideaIconButtonStyle.glass;
    final close = style == AideaIconButtonStyle.close;
    final joined = _Joined.of(context);
    final r = joined ? BorderRadius.zero : t.radii.pill;
    final button = AideaAction(
      onPressed: onPressed,
      radius: r,
      selected: active,
      disabled: onPressed == null,
      child: Container(
        width: t.metrics.height(size),
        height: t.metrics.height(size),
        decoration: BoxDecoration(
          borderRadius: r,
          color: active
              ? c.glassLens
              : close
              ? c.fill
              : style == AideaIconButtonStyle.subtle
              ? c.fillSecondary
              : null,
        ),
        child: Icon(
          icon,
          size: size == AideaSize.small ? t.metrics.smallIcon : t.metrics.icon,
          color: active
              ? c.accent
              : close
              ? c.labelSecondary
              : c.icon,
        ),
      ),
    );
    return Tooltip(
      message: tooltip,
      child: glass && !joined ? AideaGlassSurface(oval: true, child: button) : button,
    );
  }
}

enum AideaButtonGroupStyle { glassToolbar, joined, spaced }

class _Joined extends InheritedWidget {
  const _Joined({required super.child});
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Joined>() != null;
  @override
  bool updateShouldNotify(_Joined oldWidget) => false;
}

class AideaButtonGroup extends StatelessWidget {
  const AideaButtonGroup({
    super.key,
    required this.children,
    this.style = AideaButtonGroupStyle.spaced,
    this.direction = Axis.horizontal,
    this.equalWidth = false,
    this.spacing = AideaSpacing.s2,
  });
  final List<Widget> children;
  final AideaButtonGroupStyle style;
  final Axis direction;
  final bool equalWidth;
  final double spacing;
  @override
  Widget build(BuildContext context) {
    final horizontal = direction == Axis.horizontal;
    final joined = style == AideaButtonGroupStyle.joined;
    final glass = style == AideaButtonGroupStyle.glassToolbar;
    final group = Flex(
      direction: direction,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: !horizontal && equalWidth ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
      spacing: joined
          ? 0
          : glass
          ? 2
          : spacing,
      children: [
        for (final (i, w) in children.indexed) ...[
          if (joined && i > 0)
            Container(
              width: horizontal ? 0.5 : null,
              height: horizontal ? context.aidea.metrics.small : .5,
              color: context.colors.separator,
            ),
          if (horizontal && equalWidth) Expanded(child: w) else w,
        ],
      ],
    );
    final r = context.aidea.radii.pill;
    if (glass) {
      return AideaGlassSurface(
        radius: horizontal ? r : BorderRadius.circular(20),
        padding: const EdgeInsets.all(3),
        child: group,
      );
    }
    if (joined) {
      return ClipRRect(
        borderRadius: horizontal ? r : BorderRadius.circular(context.aidea.radii.card),
        child: _Joined(child: group),
      );
    }
    return group;
  }
}
