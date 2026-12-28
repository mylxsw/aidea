import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../surface/materials.dart';

class AideaSettingIcon extends StatelessWidget {
  const AideaSettingIcon(this.icon, {super.key, required this.color});
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 28,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
    child: Icon(icon, size: 16, color: Colors.white),
  );
}

class AideaButtonListItem extends StatelessWidget implements AideaGroupedRow {
  const AideaButtonListItem(
    this.title, {
    super.key,
    this.subtitle,
    this.titleSpan,
    this.wrapTitle = false,
    this.subtitleSpan,
    this.leading,
    this.value,
    this.trailing,
    this.selected = false,
    this.danger = false,
    this.checked = false,
    this.chevron = false,
    this.disabled = false,
    this.onPressed,
  }) : _menu = false;

  const AideaButtonListItem.menu(
    this.title, {
    super.key,
    this.subtitle,
    this.leading,
    this.trailing,
    this.checked = false,
    this.danger = false,
    this.disabled = false,
    required this.onPressed,
  }) : _menu = true,
       titleSpan = null,
       wrapTitle = false,
       subtitleSpan = null,
       value = null,
       selected = false,
       chevron = false;

  final bool _menu;
  final String title;
  final String? subtitle, value;

  /// Optional search emphasis while keeping the plain title/snippet available
  /// to tooltips, accessibility and clients of this shared row.
  final InlineSpan? titleSpan, subtitleSpan;
  final bool wrapTitle;
  final Widget? leading, trailing;
  final bool selected, danger, checked, chevron, disabled;
  final VoidCallback? onPressed;
  @override
  double dividerInset(BuildContext context) {
    final m = context.aidea.metrics;
    return m.listInset + (leading == null ? 0 : m.leadingSlot + m.listGap);
  }

  Widget _titleWithWrapSpacing(Text text) => LayoutBuilder(
        builder: (context, constraints) {
          var style = DefaultTextStyle.of(context).style.merge(text.style);
          if (MediaQuery.boldTextOf(context)) {
            style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
          }
          final painter = TextPainter(
            text: TextSpan(style: style, children: [text.textSpan!]),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
            maxLines: 1,
          )..layout(maxWidth: constraints.maxWidth);
          final wraps = painter.didExceedMaxLines;
          painter.dispose();
          return wraps
              ? Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: text)
              : text;
        },
      );

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final grouped = !_menu && context.dependOnInheritedWidgetOfExactType<AideaGroupScope>() != null;
    final r = BorderRadius.circular(grouped ? 0 : t.radii.row);
    final color = danger ? c.critical : c.label;
    final titleText = Text.rich(
      titleSpan ?? TextSpan(text: title),
      style: t.typography.body.copyWith(
        fontWeight: selected
            ? FontWeight.w600
            : grouped
            ? FontWeight.w500
            : FontWeight.w400,
        color: color,
        fontSize: _menu ? t.metrics.menuFontSize : null,
        height: _menu ? 1.3 : null,
      ),
      maxLines: wrapTitle ? null : 1,
      overflow: wrapTitle ? null : TextOverflow.ellipsis,
    );
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        wrapTitle ? _titleWithWrapSpacing(titleText) : titleText,
        if (subtitle != null)
          Tooltip(
            message: subtitle!,
            child: Text.rich(
              subtitleSpan ?? TextSpan(text: subtitle!),
              style: t.typography.caption.copyWith(
                color: _menu || grouped && c.isDark ? c.labelTertiary : c.labelSecondary,
                fontSize: _menu ? t.metrics.menuSubtitleFontSize : null,
                height: _menu ? 1.3 : null,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
    return AideaAction(
      scale: false,
      // Announce one disabled item, without exposing actions on its trailing widgets.
      label: disabled ? [title, ?subtitle, ?value].join('，') : null,
      radius: r,
      selected: _menu ? checked : selected,
      disabled: disabled,
      hoverColor: _menu ? c.menuHover : null,
      onPressed: onPressed,
      child: Container(
        constraints: BoxConstraints(
          minHeight: _menu
              ? t.metrics.menuRowHeight(hasSubtitle: subtitle != null)
              : grouped
              ? (t.touch ? 52 : 44)
              : t.metrics.control,
        ),
        decoration: BoxDecoration(color: selected ? c.glassLens : null, borderRadius: r),
        padding: EdgeInsets.symmetric(
          horizontal: grouped
              ? t.metrics.listInset
              : _menu || t.touch
              ? 10
              : 8,
          vertical: grouped
              ? 10
              : subtitle == null
              ? 0
              : _menu
              ? 5
              : 6,
        ),
        child: Row(
          spacing: _menu
              ? 10
              : grouped
              ? t.metrics.listGap
              : 9,
          children: [
            if (leading != null)
              IconTheme(
                data: IconThemeData(
                  size: _menu ? t.metrics.smallIcon : t.metrics.icon,
                  color: _menu
                      ? color
                      : danger
                      ? c.critical
                      : c.icon,
                ),
                child: grouped
                    ? SizedBox(
                        width: t.metrics.leadingSlot,
                        child: Center(child: leading!),
                      )
                    : leading!,
              ),
            Expanded(
              child: _menu
                  ? label
                  : LayoutBuilder(
                      builder: (context, constraints) => Row(
                        spacing: 8,
                        children: [
                          Expanded(child: label),
                          if (value != null)
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: constraints.maxWidth * .42),
                              child: Text(
                                value!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.typography.body.copyWith(
                                  color: grouped && c.isDark ? c.labelTertiary : c.labelSecondary,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
            ?trailing,
            if (checked) Icon(LucideIcons.check, color: c.accent, size: _menu ? t.metrics.smallIcon : null),
            if (chevron) Icon(LucideIcons.chevronRight, size: t.metrics.smallIcon, color: c.labelTertiary),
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
