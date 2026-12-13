import 'package:flutter/material.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../surface/materials.dart';

class AideaButtonListItem extends StatelessWidget {
  const AideaButtonListItem(
    this.title, {
    super.key,
    this.subtitle,
    this.leading,
    this.value,
    this.trailing,
    this.selected = false,
    this.danger = false,
    this.checked = false,
    this.chevron = false,
    this.disabled = false,
    this.onPressed,
  });
  final String title;
  final String? subtitle, value;
  final Widget? leading, trailing;
  final bool selected, danger, checked, chevron, disabled;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final grouped = context.dependOnInheritedWidgetOfExactType<_Grouped>() != null;
    final r = BorderRadius.circular(grouped ? 0 : t.radii.row);
    final color = danger ? c.critical : c.label;
    return AideaAction(
      scale: false,
      // Announce one disabled item, without exposing actions on its trailing widgets.
      label: disabled ? [title, ?subtitle, ?value].join('，') : null,
      radius: r,
      selected: selected,
      disabled: disabled,
      onPressed: onPressed,
      child: Container(
        constraints: BoxConstraints(minHeight: grouped ? (t.touch ? 52 : 44) : t.metrics.control),
        decoration: BoxDecoration(color: selected ? c.glassLens : null, borderRadius: r),
        padding: EdgeInsets.symmetric(
          horizontal: grouped ? (t.touch ? 16 : 14) : (t.touch ? 10 : 8),
          vertical: grouped
              ? 10
              : subtitle == null
              ? 0
              : 6,
        ),
        child: Row(
          spacing: grouped || t.touch ? 12 : 9,
          children: [
            if (leading != null)
              IconTheme(
                data: IconThemeData(size: t.metrics.icon, color: danger ? c.critical : c.icon),
                child: leading!,
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: t.typography.body.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: color,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: t.typography.caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (value != null)
              Flexible(
                fit: FlexFit.tight,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.typography.caption,
                  ),
                ),
              ),
            ?trailing,
            if (checked) Icon(Icons.check_rounded, color: c.accent),
            if (chevron) Icon(Icons.chevron_right_rounded, size: t.metrics.smallIcon, color: c.labelTertiary),
          ],
        ),
      ),
    );
  }
}

class _Grouped extends InheritedWidget {
  const _Grouped({required super.child});
  @override
  bool updateShouldNotify(_Grouped oldWidget) => false;
}

class AideaButtonList extends StatelessWidget {
  const AideaButtonList({super.key, required this.items, this.grouped = true});
  final List<AideaButtonListItem> items;
  final bool grouped;
  @override
  Widget build(BuildContext context) => grouped
      ? _Grouped(child: AideaGroupedSurface(children: items))
      : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: items,
        );
}
