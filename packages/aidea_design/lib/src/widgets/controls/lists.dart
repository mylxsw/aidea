import 'package:flutter/material.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../surface/materials.dart';

class AideaButtonListItem extends StatelessWidget implements AideaGroupedRow {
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
  double dividerInset(BuildContext context) {
    final m = context.aidea.metrics;
    return m.listInset + (leading == null ? 0 : m.leadingSlot + m.listGap);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final grouped = context.dependOnInheritedWidgetOfExactType<AideaGroupScope>() != null;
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
          horizontal: grouped
              ? t.metrics.listInset
              : t.touch
              ? 10
              : 8,
          vertical: grouped
              ? 10
              : subtitle == null
              ? 0
              : 6,
        ),
        child: Row(
          spacing: grouped ? t.metrics.listGap : 9,
          children: [
            if (leading != null)
              IconTheme(
                data: IconThemeData(size: t.metrics.icon, color: danger ? c.critical : c.icon),
                child: grouped
                    ? SizedBox(
                        width: t.metrics.leadingSlot,
                        child: Center(child: leading!),
                      )
                    : leading!,
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: t.typography.body.copyWith(
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : grouped
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                              color: color,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (subtitle != null)
                            Tooltip(
                              message: subtitle!,
                              child: Text(
                                subtitle!,
                                style: t.typography.caption,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (value != null)
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: constraints.maxWidth * .42),
                        child: Text(
                          value!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.typography.body.copyWith(
                            color: c.labelSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                  ],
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

class AideaButtonList extends StatelessWidget {
  const AideaButtonList({super.key, required this.items, this.grouped = true});
  final List<AideaButtonListItem> items;
  final bool grouped;
  @override
  Widget build(BuildContext context) => grouped
      ? AideaGroupedSurface(children: items)
      : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: items,
        );
}
