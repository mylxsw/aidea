import 'package:flutter/material.dart';

import '../../theme/aidea_theme.dart';
import '../../foundation/action.dart';
import '../controls/indicators.dart';
import '../controls/buttons.dart';
import '../surface/materials.dart';

enum AideaTaskStatus {
  running('进行中'),
  waitingConfirm('等你确认'),
  paused('已暂停'),
  done('已完成'),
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
          AideaTaskStatus.running => AideaProgressRing(value: progress),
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
          AideaTaskStatus.done => Icon(Icons.check_circle_outline_rounded, color: c.positive, size: 18),
          AideaTaskStatus.failed => Icon(Icons.error_outline_rounded, color: c.critical, size: 18),
        },
      ),
    );
  }
}

class AideaTaskStep {
  const AideaTaskStep(this.title, this.status, {this.detail});
  final String title;
  final AideaTaskStatus status;
  final String? detail;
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
  });
  final String title;
  final AideaTaskStatus status;
  final List<AideaTaskStep> steps;
  final double progress;
  final bool? initiallyExpanded;
  final Widget? footer;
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
                          maxLines: 1,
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
                  Icon(expanded ? Icons.expand_less : Icons.expand_more, color: c.labelTertiary),
                ],
              ),
            ),
          ),
          if (expanded) ...[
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
                            top: 18,
                            left: 8.25,
                            bottom: 0,
                            child: Container(width: 1.5, color: c.separator),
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
                                    Text(step.title, style: t.typography.body),
                                    if (step.detail != null) Text(step.detail!, style: t.typography.caption),
                                  ],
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
    this.decision = AideaDecision.pending,
  });
  final String title;
  final Map<String, String> details;
  final ValueChanged<AideaDecision> onDecision;
  final AideaDecision decision;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, pending = decision == AideaDecision.pending;
    return AideaCard(
      border: pending ? Border.all(color: c.accent.withValues(alpha: .4)) : null,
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
            AideaStatusBadge(
              decision == AideaDecision.approved ? '已批准' : '已拒绝',
              status: decision == AideaDecision.approved ? AideaStatus.ok : AideaStatus.idle,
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
                          SizedBox(width: 52, child: Text(e.key, style: t.typography.caption)),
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
