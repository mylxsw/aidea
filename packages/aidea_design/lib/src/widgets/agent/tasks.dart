import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../../foundation/action.dart';
import '../controls/indicators.dart';
import '../controls/buttons.dart';
import '../surface/materials.dart';

enum AideaTaskStatus {
  running('进行中'),
  waitingConfirm('等你确认'),
  paused('已暂停'),
  done('已完成'),
  denied('已拒绝'),
  failed('失败');

  const AideaTaskStatus(this.label);
  final String label;
}

class AideaTaskStatusGlyph extends StatelessWidget {
  const AideaTaskStatusGlyph(this.status, {super.key, this.progress});
  final AideaTaskStatus status;
  final double? progress;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      label: status.label,
      child: SizedBox.square(
        dimension: 18,
        child: switch (status) {
          AideaTaskStatus.running => AideaProgressRing(value: progress == 0 ? null : progress),
          AideaTaskStatus.waitingConfirm => DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: c.accentFill),
            child: Center(
              child: Text(
                '!',
                style: context.type.control.copyWith(
                  color: c.onAccent,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          AideaTaskStatus.paused => Icon(LucideIcons.circlePause, color: c.caution, size: 18),
          AideaTaskStatus.done => DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: c.positive.withValues(alpha: .14)),
            child: Icon(LucideIcons.check, color: c.positive, size: 14),
          ),
          AideaTaskStatus.denied => Icon(LucideIcons.ban, color: c.caution, size: 18),
          AideaTaskStatus.failed => Icon(LucideIcons.circleAlert, color: c.critical, size: 18),
        },
      ),
    );
  }
}

class AideaTaskStep {
  const AideaTaskStep(this.title, this.status, {this.detail, this.tool, this.elapsed, this.description});
  final String title;
  final AideaTaskStatus status;
  final String? detail, tool, description;
  final Duration? elapsed;
}

class AideaTaskCard extends StatefulWidget {
  const AideaTaskCard({
    super.key,
    required this.title,
    required this.status,
    required this.steps,
    required this.progress,
    this.initiallyExpanded,
    this.footer,
    this.onPause,
    this.onResume,
  });
  final String title;
  final AideaTaskStatus status;
  final List<AideaTaskStep> steps;
  final double progress;
  final bool? initiallyExpanded;
  final Widget? footer;
  final VoidCallback? onPause, onResume;
  @override
  State<AideaTaskCard> createState() => _TaskState();
}

class _TaskState extends State<AideaTaskCard> {
  late bool expanded = widget.initiallyExpanded ?? widget.status != AideaTaskStatus.done;
  @override
  void didUpdateWidget(AideaTaskCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initiallyExpanded != oldWidget.initiallyExpanded ||
        widget.status == AideaTaskStatus.done && widget.status != oldWidget.status) {
      expanded = widget.initiallyExpanded ?? false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final status = widget.status;
    final complete = widget.steps.where((s) => s.status == AideaTaskStatus.done).length;
    final details = !expanded
        ? const SizedBox.shrink()
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (status != AideaTaskStatus.done)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: AideaProgressBar(value: widget.progress),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                child: Column(
                  children: [
                    for (final (i, step) in widget.steps.indexed)
                      _StepRow(
                        key: ValueKey((i, step.title)),
                        step: step,
                        last: i + 1 == widget.steps.length,
                        progress: widget.progress,
                      ),
                  ],
                ),
              ),
              ?widget.footer,
            ],
          );
    return AideaCard(
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AideaAction(
            radius: BorderRadius.circular(t.radii.card),
            scale: false,
            onPressed: () => setState(() => expanded = !expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                spacing: 11,
                children: [
                  AideaTaskStatusGlyph(status, progress: widget.progress),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: t.typography.control,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${status.label} · $complete / ${widget.steps.length} 步',
                          style: t.typography.caption.copyWith(
                            color: status == AideaTaskStatus.waitingConfirm ? c.accent : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (status == AideaTaskStatus.running && widget.onPause != null ||
                      status == AideaTaskStatus.paused && widget.onResume != null)
                    AideaButton(
                      status == AideaTaskStatus.running ? '暂停' : '继续',
                      role: AideaButtonRole.text,
                      size: AideaSize.small,
                      leading: Icon(status == AideaTaskStatus.running ? LucideIcons.pause : LucideIcons.play),
                      onPressed: status == AideaTaskStatus.running ? widget.onPause : widget.onResume,
                    ),
                  AnimatedRotation(
                    turns: expanded ? .5 : 0,
                    duration: t.motion.toggle,
                    child: Icon(LucideIcons.chevronDown, color: c.labelTertiary),
                  ),
                ],
              ),
            ),
          ),
          if (t.reducedMotion)
            details
          else
            AnimatedSize(
              alignment: Alignment.topCenter,
              curve: Curves.easeOutCubic,
              duration: t.motion.toggle,
              child: details,
            ),
        ],
      ),
    );
  }
}

class _StepRow extends StatefulWidget {
  const _StepRow({super.key, required this.step, required this.last, required this.progress});
  final AideaTaskStep step;
  final bool last;
  final double progress;
  @override
  State<_StepRow> createState() => _StepRowState();
}

class _StepRowState extends State<_StepRow> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, step = widget.step;
    final waiting = step.status == AideaTaskStatus.waitingConfirm;
    final expandable = step.description != null;
    return Stack(
      children: [
        if (!widget.last)
          Positioned(
            left: 8.25,
            top: t.touch ? 31 : 26,
            bottom: 0,
            width: 1.5,
            child: ColoredBox(
              color: step.status == AideaTaskStatus.done
                  ? Color.alphaBlend(c.positive.withValues(alpha: .35), c.separator)
                  : c.separator,
            ),
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              expanded: expandable ? open : null,
              child: AideaAction(
                radius: BorderRadius.circular(10),
                scale: false,
                onPressed: expandable ? () => setState(() => open = !open) : null,
                child: Container(
                  constraints: BoxConstraints(minHeight: t.touch ? 44 : 34),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    spacing: 10,
                    children: [
                      ColoredBox(
                        color: c.card,
                        child: AideaTaskStatusGlyph(step.status, progress: widget.progress),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(step.title, style: t.typography.body.copyWith(fontWeight: FontWeight.w500)),
                            if (step.detail != null)
                              Text(
                                step.detail!,
                                style: t.typography.caption.copyWith(
                                  color: step.status == AideaTaskStatus.running ? c.accent : c.labelTertiary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (step.elapsed != null)
                        Text(
                          '${step.elapsed!.inSeconds} 秒',
                          style: t.typography.caption.copyWith(fontFeatures: AideaTypography.tabularFigures),
                        ),
                      if (step.tool != null)
                        Container(
                          constraints: const BoxConstraints(maxWidth: 72),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: waiting ? c.accentTint : c.fillSecondary,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            step.tool!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.typography.caption.copyWith(
                              fontSize: t.touch ? 12 : 11,
                              color: waiting ? c.accent : c.labelTertiary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (expandable && open)
              Container(
                margin: const EdgeInsets.fromLTRB(30, 2, 0, 8),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                decoration: BoxDecoration(color: c.bgSecondary, borderRadius: BorderRadius.circular(10)),
                child: SelectableText(step.description!, style: t.typography.caption.copyWith(height: 1.6)),
              ),
          ],
        ),
      ],
    );
  }
}

enum AideaDecision { pending, approved, rejected }

class AideaConfirmCard extends StatelessWidget {
  const AideaConfirmCard({
    super.key,
    required this.title,
    required this.details,
    required this.onDecision,
    this.detailColors = const {},
    this.tool,
    this.safetyNote,
    this.decision = AideaDecision.pending,
  });
  final String title;
  final String? tool, safetyNote;
  final Map<String, String> details;
  final Map<String, Color> detailColors;
  final ValueChanged<AideaDecision> onDecision;
  final AideaDecision decision;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, pending = decision == AideaDecision.pending;
    return AideaCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      shadows: pending
          ? [BoxShadow(color: c.accent.withValues(alpha: .1), offset: const Offset(0, 6), blurRadius: 24)]
          : null,
      border: pending ? Border.all(color: c.accent.withValues(alpha: .40)) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (pending)
            Row(
              spacing: 6,
              children: [
                Icon(LucideIcons.shieldAlert, color: c.accent, size: t.metrics.smallIcon),
                Flexible(
                  child: Text(
                    tool == null ? '需要你的确认' : '需要你确认 · $tool',
                    style: t.typography.caption.copyWith(color: c.accent, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: decision == AideaDecision.approved
                    ? c.positive.withValues(alpha: .10)
                    : c.fillSecondary,
              ),
              child: Row(
                spacing: 8,
                children: [
                  Icon(
                    decision == AideaDecision.approved ? LucideIcons.check : LucideIcons.x,
                    color: decision == AideaDecision.approved ? c.positive : c.labelSecondary,
                  ),
                  Text(decision == AideaDecision.approved ? '已批准' : '已拒绝', style: t.typography.control),
                ],
              ),
            ),
          Text(title, style: t.typography.heading),
          if (pending) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(color: c.bgSecondary, borderRadius: BorderRadius.circular(12)),
              child: Column(
                children: [
                  for (final (i, e) in details.entries.indexed) ...[
                    if (i > 0) Divider(height: .5, thickness: .5, color: c.separator),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        spacing: 10,
                        children: [
                          if (detailColors[e.key] case final color?)
                            Container(
                              width: 3,
                              height: 16,
                              decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), color: color),
                            ),
                          SizedBox(
                            width: t.touch ? 84 : 72,
                            child: Text(
                              e.key,
                              style: t.typography.caption.copyWith(
                                color: c.labelTertiary,
                                fontFeatures: AideaTypography.tabularFigures,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              e.value,
                              style: t.typography.body.copyWith(fontSize: t.touch ? 14 : 12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            LayoutBuilder(
              builder: (context, box) {
                final actions = Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    AideaButton('拒绝', onPressed: () => onDecision(AideaDecision.rejected)),
                    AideaButton(
                      '批准',
                      role: AideaButtonRole.primary,
                      onPressed: () => onDecision(AideaDecision.approved),
                    ),
                  ],
                );
                final note = Text(
                  safetyNote ?? '',
                  style: t.typography.caption.copyWith(color: c.labelTertiary),
                );
                if (safetyNote == null) return Align(alignment: Alignment.centerRight, child: actions);
                if (box.maxWidth < (t.touch ? 340 : 260) || MediaQuery.textScalerOf(context).scale(14) > 17) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [note, actions],
                  );
                }
                return Row(
                  spacing: 8,
                  children: [
                    Expanded(child: note),
                    actions,
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
