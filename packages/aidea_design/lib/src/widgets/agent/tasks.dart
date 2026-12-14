import 'package:flutter/material.dart';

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
          AideaTaskStatus.paused => Icon(Icons.pause_circle_outline_rounded, color: c.caution, size: 18),
          AideaTaskStatus.done => DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: c.positive.withValues(alpha: .14)),
            child: Icon(Icons.check_rounded, color: c.positive, size: 14),
          ),
          AideaTaskStatus.denied => Icon(Icons.block_rounded, color: c.caution, size: 18),
          AideaTaskStatus.failed => Icon(Icons.error_outline_rounded, color: c.critical, size: 18),
        },
      ),
    );
  }
}

class AideaTaskStep {
  const AideaTaskStep(this.title, this.status, {this.detail, this.tool, this.elapsed});
  final String title;
  final AideaTaskStatus status;
  final String? detail, tool;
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
                      leading: Icon(
                        status == AideaTaskStatus.running ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      ),
                      onPressed: status == AideaTaskStatus.running ? widget.onPause : widget.onResume,
                    ),
                  AnimatedRotation(
                    turns: expanded ? .5 : 0,
                    duration: t.motion.toggle,
                    child: Icon(Icons.expand_more, color: c.labelTertiary),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            alignment: Alignment.topCenter,
            curve: Curves.easeOutCubic,
            duration: t.motion.toggle,
            child: !expanded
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
                              Stack(
                                children: [
                                  if (i + 1 < widget.steps.length)
                                    Positioned(
                                      top: 0,
                                      left: 8.25,
                                      bottom: 0,
                                      child: Align(
                                        alignment: Alignment.bottomCenter,
                                        child: FractionallySizedBox(
                                          heightFactor: .5,
                                          child: Container(
                                            width: 1.5,
                                            color: step.status == AideaTaskStatus.done
                                                ? c.positive.withValues(alpha: .38)
                                                : c.separator,
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (i > 0)
                                    Positioned(
                                      top: 0,
                                      left: 8.25,
                                      bottom: 0,
                                      child: Align(
                                        alignment: Alignment.topCenter,
                                        child: FractionallySizedBox(
                                          heightFactor: .5,
                                          child: Container(
                                            width: 1.5,
                                            color: widget.steps[i - 1].status == AideaTaskStatus.done
                                                ? c.positive.withValues(alpha: .38)
                                                : c.separator,
                                          ),
                                        ),
                                      ),
                                    ),
                                  Container(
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
                                              Text(
                                                step.title,
                                                style: t.typography.body.copyWith(
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                              if (step.detail != null)
                                                Text(
                                                  step.detail!,
                                                  style: t.typography.caption.copyWith(
                                                    color: step.status == AideaTaskStatus.running
                                                        ? c.accentInk
                                                        : c.labelSecondary,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        if (step.elapsed != null)
                                          Text(
                                            '${step.elapsed!.inSeconds} 秒',
                                            style: t.typography.caption.copyWith(
                                              fontFeatures: AideaTypography.tabularFigures,
                                            ),
                                          ),
                                        if (step.tool != null)
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(maxWidth: 64),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: step.status == AideaTaskStatus.waitingConfirm
                                                    ? c.accentTint
                                                    : c.fillSecondary,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                step.tool!,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: t.typography.caption.copyWith(
                                                  fontSize: t.touch ? 12 : 11,
                                                  color: step.status == AideaTaskStatus.waitingConfirm
                                                      ? c.accentInk
                                                      : c.labelSecondary,
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      ?widget.footer,
                    ],
                  ),
          ),
        ],
      ),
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
    this.decision = AideaDecision.pending,
  });
  final String title;
  final Map<String, String> details;
  final Map<String, Color> detailColors;
  final ValueChanged<AideaDecision> onDecision;
  final AideaDecision decision;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, pending = decision == AideaDecision.pending;
    return AideaCard(
      tint: pending ? c.accent.withValues(alpha: .024) : null,
      shadows: pending
          ? [BoxShadow(color: c.accent.withValues(alpha: .1), offset: const Offset(0, 6), blurRadius: 24)]
          : null,
      border: pending ? Border.all(color: c.accent.withValues(alpha: .46)) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (pending)
            Row(
              spacing: 6,
              children: [
                Icon(Icons.shield_outlined, color: c.accent, size: t.metrics.smallIcon),
                Text(
                  '需要你的确认',
                  style: t.typography.caption.copyWith(color: c.accent, fontWeight: FontWeight.w600),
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
                    decision == AideaDecision.approved ? Icons.check_rounded : Icons.close_rounded,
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
                            width: 52,
                            child: Text(
                              e.key,
                              style: t.typography.caption.copyWith(
                                fontFeatures: AideaTypography.tabularFigures,
                              ),
                            ),
                          ),
                          Expanded(child: Text(e.value, style: t.typography.body)),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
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
              ),
            ),
          ],
        ],
      ),
    );
  }
}
