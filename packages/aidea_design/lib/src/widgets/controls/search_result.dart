import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';

class AideaSearchResult extends StatelessWidget {
  const AideaSearchResult({
    super.key,
    required this.title,
    required this.icon,
    required this.onPressed,
    this.subtitle,
    this.when,
    this.match,
    this.selected = false,
  });

  final String title;
  final String? subtitle, when;
  final IconData icon;
  final Pattern? match;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = context.aidea;
    final colors = theme.colors;
    final radius = BorderRadius.circular(12);
    final caption = context.type.caption.copyWith(color: colors.labelTertiary, height: 1.3);
    return AideaAction(
      radius: radius,
      scale: false,
      hoverColor: colors.glassLens,
      selected: selected,
      onPressed: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
        decoration: BoxDecoration(color: selected ? colors.glassLens : null, borderRadius: radius),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 11,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: theme.metrics.smallIcon, color: colors.labelTertiary),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 1,
                children: [
                  _line(
                    context,
                    title,
                    context.type.body.copyWith(fontWeight: FontWeight.w600, height: 1.35),
                  ),
                  if (subtitle case final snippet?)
                    _line(context, snippet, caption.copyWith(fontSize: theme.touch ? 13 : 12)),
                ],
              ),
            ),
            if (when case final time?)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(time, style: caption.copyWith(fontSize: 11), maxLines: 1),
              ),
          ],
        ),
      ),
    );
  }

  Widget _line(BuildContext context, String value, TextStyle style) {
    final resolved = DefaultTextStyle.of(context).style.merge(style);
    final label = Text(value, style: resolved, maxLines: 1, overflow: TextOverflow.ellipsis);
    final hits = match?.allMatches(value).map((m) => TextSelection(baseOffset: m.start, extentOffset: m.end));
    if (hits == null || hits.isEmpty) return label;
    return CustomPaint(
      painter: _SearchMarks(
        TextSpan(text: value, style: resolved),
        hits.toList(),
        Directionality.of(context),
        MediaQuery.textScalerOf(context),
        Localizations.maybeLocaleOf(context),
        context.colors.accent.withValues(alpha: .22),
      ),
      child: label,
    );
  }
}

class _SearchMarks extends CustomPainter {
  const _SearchMarks(this.text, this.hits, this.direction, this.scaler, this.locale, this.color);

  final TextSpan text;
  final List<TextSelection> hits;
  final TextDirection direction;
  final TextScaler scaler;
  final Locale? locale;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final layout = TextPainter(
      text: text,
      textDirection: direction,
      textScaler: scaler,
      locale: locale,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: size.width);
    final paint = Paint()..color = color;
    final clip = Offset.zero & size;
    for (final hit in hits) {
      for (final box in layout.getBoxesForSelection(hit)) {
        // Fit the bounds before rounding so edge matches keep their corners.
        final bounds = Rect.fromLTRB(box.left - 1, box.top, box.right + 1, box.bottom).intersect(clip);
        if (!bounds.isEmpty) {
          canvas.drawRRect(RRect.fromRectAndRadius(bounds, const Radius.circular(3)), paint);
        }
      }
    }
    layout.dispose();
  }

  @override
  bool shouldRepaint(_SearchMarks oldDelegate) =>
      text != oldDelegate.text ||
      !listEquals(hits, oldDelegate.hits) ||
      direction != oldDelegate.direction ||
      scaler != oldDelegate.scaler ||
      locale != oldDelegate.locale ||
      color != oldDelegate.color;
}
