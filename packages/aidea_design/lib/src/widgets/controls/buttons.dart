import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../foundation/action.dart';
import '../../foundation/glass_scope.dart';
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
    final joined = _Group.styleOf(context) == AideaButtonGroupStyle.joined;
    final toolbar = _Group.styleOf(context) == AideaButtonGroupStyle.glassToolbar;
    final r = joined ? BorderRadius.zero : t.radii.pill;
    final icon = t.metrics.smallIcon;
    Widget result = Container(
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
      decoration: BoxDecoration(
        color: toolbar && role == AideaButtonRole.secondary ? Colors.transparent : bg,
        borderRadius: r,
      ),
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
    );
    if (role == AideaButtonRole.glass && !joined && !AideaGlassScope.of(context)) {
      result = AideaGlassSurface(radius: r, child: result);
    }
    final primary = role == AideaButtonRole.primary;
    return AideaAction(
      onPressed: onPressed,
      busy: loading,
      label: loading ? label : null,
      disabled: disabled || (!loading && onPressed == null),
      radius: r,
      scale: !joined,
      hoverColor: primary ? const Color(0x13FFFFFF) : null,
      pressColor: primary ? const Color(0x20000000) : null,
      child: result,
    );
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
    this.iconSize,
    this.color,
    this.active = false,
    this.size = AideaSize.regular,
  });
  const AideaIconButton.close({super.key, required this.onPressed, this.tooltip = '关闭'})
    : iconSize = null,
      color = null,
      style = AideaIconButtonStyle.close,
      icon = LucideIcons.x,
      size = AideaSize.regular,
      active = false;
  final IconData icon;
  final double? iconSize;
  final Color? color;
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
    final joined = _Group.styleOf(context) == AideaButtonGroupStyle.joined;
    final toolbar = _Group.styleOf(context) == AideaButtonGroupStyle.glassToolbar;
    final r = joined ? BorderRadius.zero : t.radii.pill;
    final button = AideaAction(
      onPressed: onPressed,
      radius: r,
      selected: active,
      disabled: onPressed == null,
      hoverColor: close ? c.pressed : null,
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
          size: iconSize ?? (close || size == AideaSize.small ? t.metrics.smallIcon : t.metrics.icon),
          color: active
              ? c.accent
              : close
              ? c.labelSecondary
              : color ?? c.icon,
        ),
      ),
    );
    return Tooltip(
      message: tooltip,
      child: glass && !joined && !toolbar ? AideaGlassSurface(oval: true, child: button) : button,
    );
  }
}

enum AideaButtonGroupStyle { glassToolbar, joined, spaced }

class _Group extends InheritedWidget {
  const _Group({required this.style, required super.child});
  final AideaButtonGroupStyle style;
  static AideaButtonGroupStyle? styleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Group>()?.style;
  @override
  bool updateShouldNotify(_Group oldWidget) => style != oldWidget.style;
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
      crossAxisAlignment: joined || !horizontal && equalWidth
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.center,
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
              height: horizontal ? null : .5,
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
        child: _Group(style: style, child: group),
      );
    }
    if (joined) {
      final radius = horizontal ? r : BorderRadius.circular(context.aidea.radii.card);
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(borderRadius: radius),
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: context.colors.separator, width: .5),
        ),
        child: _Group(
          style: style,
          child: horizontal ? IntrinsicHeight(child: group) : IntrinsicWidth(child: group),
        ),
      );
    }
    return group;
  }
}
