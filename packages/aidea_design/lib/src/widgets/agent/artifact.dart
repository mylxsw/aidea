import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/colors.dart';
import '../../tokens/metrics.dart';
import '../controls/buttons.dart';
import '../controls/selection.dart';
import '../overlays/presentation.dart';
import 'message_parts.dart';

/// Version, clipboard and export actions belong to the host of the preview.
class AideaArtifactHeader extends StatelessWidget {
  const AideaArtifactHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onCopyMarkdown,
    required this.onExport,
    required this.onClose,
    this.versions = const [],
    this.version,
    this.onVersionChanged,
    this.copyTooltip = '复制为 Markdown',
    this.exportFormats = const {},
  });
  final String title, subtitle, copyTooltip;
  final Map<String, VoidCallback> exportFormats;
  final VoidCallback? onCopyMarkdown, onExport;
  final VoidCallback onClose;
  final List<String> versions;
  final String? version;
  final ValueChanged<String>? onVersionChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.typography.body.copyWith(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.typography.caption.copyWith(fontSize: 11.5, color: t.colors.labelTertiary),
        ),
      ],
    );
    final export = Builder(
      builder: (anchor) => AideaIconButton(
        LucideIcons.download,
        tooltip: '导出',
        iconSize: 15,
        onPressed: exportFormats.isEmpty
            ? onExport
            : () async {
                final format = await showAideaTrailingMenu(
                  anchor,
                  items: [
                    for (final name in exportFormats.keys)
                      AideaMenuEntry('导出 $name', icon: LucideIcons.download, value: name),
                  ],
                );
                if (anchor.mounted) exportFormats[format]?.call();
              },
      ),
    );
    if (t.touch && MediaQuery.sizeOf(context).shortestSide < 600) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AideaSpacing.s2,
        children: [
          Row(
            spacing: AideaSpacing.s2,
            children: [
              AideaIconButton.close(onPressed: onClose),
              Expanded(
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.typography.heading,
                ),
              ),
              export,
            ],
          ),
          if (versions.length > 1)
            Center(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: AideaSegmentedControl<String>(
                  items: {for (final v in versions) v: v},
                  value: version ?? versions.last,
                  onChanged: onVersionChanged,
                  style: AideaSegmentStyle.flat,
                ),
              ),
            ),
          Row(
            spacing: AideaSpacing.s2,
            children: [
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.typography.caption.copyWith(fontSize: 11.5, color: t.colors.labelTertiary),
                ),
              ),
              AideaIconButton(
                LucideIcons.copy,
                tooltip: copyTooltip,
                iconSize: 15,
                onPressed: onCopyMarkdown,
              ),
            ],
          ),
        ],
      );
    }
    final actions = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (versions.length > 1)
          AideaSegmentedControl<String>(
            items: {for (final v in versions) v: v},
            value: version ?? versions.last,
            onChanged: onVersionChanged,
            style: AideaSegmentStyle.flat,
          ),
        AideaIconButton(LucideIcons.copy, tooltip: copyTooltip, iconSize: 15, onPressed: onCopyMarkdown),
        export,
        AideaIconButton.close(onPressed: onClose),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final stacked =
            box.maxWidth < (t.touch ? 440 : 360) ||
            versions.length > 2 ||
            versions.any((v) => v.length > 4) ||
            MediaQuery.textScalerOf(context).scale(14) > 17;
        return stacked
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [label, actions])
            : Row(
                spacing: 8,
                children: [
                  Expanded(child: label),
                  actions,
                ],
              );
      },
    );
  }
}

/// Table and chart controls for an artifact dataset.
class AideaArtifactViewToggle extends StatelessWidget {
  const AideaArtifactViewToggle({super.key, required this.chart, required this.onChanged});

  final bool chart;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final c = t.colors;
    return DecoratedBox(
      decoration: BoxDecoration(color: c.fillSecondary, borderRadius: t.radii.pill),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (data, icon, label) in [
              (false, LucideIcons.table, '表格'),
              (true, LucideIcons.chartLine, '图表'),
            ])
              Flexible(
                child: AideaAction(
                  selected: chart == data,
                  onPressed: () => onChanged(data),
                  child: AnimatedContainer(
                    duration: t.motion.feedback,
                    constraints: const BoxConstraints(minHeight: 26),
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: chart == data ? (c.isDark ? Colors.white.withValues(alpha: .16) : c.card) : null,
                      border: Border.all(color: chart == data ? c.hairline : Colors.transparent, width: .5),
                      borderRadius: t.radii.pill,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        Icon(icon, size: 12, color: c.labelSecondary),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.typography.control.copyWith(
                              color: chart == data ? c.label : c.labelSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact metric selector for the artifact chart toolbar.
class AideaArtifactMetricChip extends StatelessWidget {
  const AideaArtifactMetricChip(this.label, {super.key, required this.selected, required this.onPressed});

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final c = t.colors;
    return AideaAction(
      selected: selected,
      onPressed: onPressed,
      child: AnimatedContainer(
        duration: t.motion.feedback,
        constraints: const BoxConstraints(minHeight: 24),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: t.radii.pill,
          color: selected ? c.label : c.fillSecondary,
          border: selected ? null : Border.all(color: c.hairline, width: .5),
        ),
        child: Align(
          widthFactor: 1,
          child: Text(
            label,
            style: t.typography.caption.copyWith(
              color: selected ? c.bg : c.label,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class AideaKpiCard extends StatelessWidget {
  const AideaKpiCard({super.key, required this.value, required this.label, this.highlighted = false});
  final String value, label;
  final bool highlighted;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: context.colors.bgSecondary, borderRadius: BorderRadius.circular(12)),
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: context.type.body.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: -.18,
            fontFeatures: AideaTypography.tabularFigures,
            color: highlighted ? context.colors.accent : null,
          ),
        ),
        Text(label, style: context.type.caption.copyWith(fontSize: 11, color: context.colors.labelTertiary)),
      ],
    ),
  );
}

/// Labels and values are ordered. Optional ticks specify the labelled horizontal guides.
/// The mini variant takes its aspect ratio from the thumbnail's constraints.
class AideaLineChart extends StatelessWidget {
  const AideaLineChart({
    super.key,
    required this.points,
    required this.label,
    this.mini = false,
    this.ticks = const [],
    this.formatValue,
    this.minimum,
    this.maximum,
  });
  final List<(String, double)> points;
  final List<double> ticks;
  final String label;
  final bool mini;
  final String Function(double)? formatValue;
  final double? minimum, maximum;

  @override
  Widget build(BuildContext context) {
    final data = points.where((p) => p.$2.isFinite).toList();
    if (data.isEmpty) return const SizedBox.shrink();
    final guides = ticks.where((v) => v.isFinite).toList();
    final values = [...data.map((p) => p.$2), ...guides];
    final min = values.reduce(math.min), max = values.reduce(math.max);
    final pad = max == min ? 1.0 : (max - min) * .1;
    final low = minimum != null && minimum! <= min && minimum!.isFinite ? minimum! : min - pad;
    final high = maximum != null && maximum! >= max && maximum!.isFinite ? maximum! : max + pad;
    String format(double n) => formatValue?.call(n) ?? n.toString();
    return Semantics(
      image: true,
      label: label,
      value: data.map((p) => '${p.$1} ${format(p.$2)}').join('，'),
      child: Container(
        decoration: BoxDecoration(
          color: mini ? context.colors.page : context.colors.bgSecondary,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: mini ? EdgeInsets.zero : const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: AspectRatio(
          aspectRatio: 420 / (mini ? 120 : 160),
          child: CustomPaint(
            painter: _LinePainter(
              context.colors,
              data,
              guides,
              low,
              high == low ? high + pad : high,
              mini,
              formatValue,
            ),
          ),
        ),
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.c, this.points, this.guides, this.low, this.high, this.mini, this.formatValue);
  final AideaColors c;
  final List<(String, double)> points;
  final List<double> guides;
  final double low, high;
  final bool mini;
  final String Function(double)? formatValue;
  String format(double n) => formatValue?.call(n) ?? n.toString();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Use the same viewBox and plot insets as crashChart in the prototype.
    final h = mini ? 120.0 : 160.0;
    final tickStyle = TextStyle(fontFamily: 'PingFang SC', fontSize: 10.5, color: c.labelSecondary);
    final labels = [
      if (!mini)
        for (final v in guides)
          TextPainter(
            text: TextSpan(text: format(v), style: tickStyle),
            textDirection: TextDirection.ltr,
          )..layout(),
    ];
    final left = labels.fold(38.0, (width, label) => math.max(width, label.width + 6));
    final plot = mini
        ? const Rect.fromLTRB(6, 10, 414, 110)
        : Rect.fromLTRB(math.min(left, 200), 16, 402, 132);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / 420, size.height / h);
    double y(double n) => plot.top + (high - n) / (high - low) * plot.height;
    final pts = [
      for (final (i, p) in points.indexed)
        Offset(
          points.length == 1 ? plot.center.dx : plot.left + i * plot.width / (points.length - 1),
          y(p.$2),
        ),
    ];
    void text(String value, Offset at, {bool bold = false}) {
      final painter = TextPainter(
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
        text: TextSpan(
          text: value,
          style: TextStyle(
            fontFamily: 'PingFang SC',
            fontSize: bold ? 11 : 10.5,
            color: bold ? c.label : c.labelSecondary,
            fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
          ),
        ),
      )..layout(maxWidth: bold ? 120 : math.min(90, plot.width / points.length));
      final x = (at.dx - painter.width / 2).clamp(0.0, 420 - painter.width);
      painter.paint(canvas, Offset(x, math.max(0, at.dy - painter.height / 2)));
      painter.dispose();
    }

    if (!mini) {
      for (final (i, v) in guides.indexed) {
        canvas.drawLine(
          Offset(plot.left, y(v)),
          Offset(plot.right, y(v)),
          Paint()
            ..color = c.separator
            ..strokeWidth = 1,
        );
        final label = labels[i];
        canvas.save();
        canvas.translate(plot.left - 6, y(v));
        canvas.scale(math.min(1.0, (plot.left - 6) / label.width), 1);
        label.paint(canvas, Offset(-label.width, -label.height / 2));
        canvas.restore();
        label.dispose();
      }
    }
    final line = Path()..addPolygon(pts, false);
    final fill = Path.from(line)
      ..lineTo(pts.last.dx, plot.bottom)
      ..lineTo(pts.first.dx, plot.bottom)
      ..close();
    if (!fill.getBounds().isEmpty) {
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c.accent.withValues(alpha: .22), c.accent.withValues(alpha: 0)],
          ).createShader(fill.getBounds()),
      );
    }
    final stroke = Paint()
      ..color = c.accent
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = mini ? 3 : 2.4;
    canvas.drawPath(line, stroke);
    stroke.strokeWidth = 2;
    for (final (i, p) in pts.indexed) {
      canvas.drawCircle(p, mini ? 3.5 : 3.2, Paint()..color = c.page);
      canvas.drawCircle(p, mini ? 3.5 : 3.2, stroke);
      if (!mini) {
        text(points[i].$1, Offset(p.dx, h - 11));
        if (i == 0 || i == pts.length - 1) text(format(points[i].$2), p - const Offset(0, 12), bold: true);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LinePainter oldDelegate) =>
      oldDelegate.c.brightness != c.brightness ||
      oldDelegate.mini != mini ||
      oldDelegate.low != low ||
      oldDelegate.high != high ||
      !listEquals(oldDelegate.points, points) ||
      !listEquals(oldDelegate.guides, guides) ||
      oldDelegate.formatValue != formatValue;
}
