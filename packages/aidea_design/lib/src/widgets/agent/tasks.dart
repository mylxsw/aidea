import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../../foundation/action.dart';
import '../controls/indicators.dart';
import '../controls/buttons.dart';
import '../surface/materials.dart';
import 'markdown_body.dart' show aideaPythonCodeSpan;

enum AideaTaskStatus {
  running('进行中'),
  waitingConfirm('等你确认'),
  paused('已暂停'),
  done('已完成'),
  denied('已拒绝'),
  skipped('已跳过'),
  cancelled('已取消'),
  interrupted('已中断'),
  failed('失败'),
  queued('排队中');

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
          AideaTaskStatus.queued => Icon(LucideIcons.circleDashed, color: c.labelTertiary, size: 16),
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
          AideaTaskStatus.skipped => Icon(LucideIcons.skipForward, color: c.labelTertiary, size: 16),
          AideaTaskStatus.cancelled => Icon(LucideIcons.circleStop, color: c.labelTertiary, size: 18),
          AideaTaskStatus.interrupted => Icon(LucideIcons.circleAlert, color: c.caution, size: 18),
          AideaTaskStatus.failed => Icon(LucideIcons.circleAlert, color: c.critical, size: 18),
        },
      ),
    );
  }
}

/// Compact task-list row; the status tile opens secondary actions.
class AideaTaskListItem extends StatelessWidget {
  const AideaTaskListItem({
    super.key,
    required this.title,
    required this.subtitle,
    required this.status,
    required this.leading,
    required this.onPressed,
    required this.action,
    this.source,
    this.onMore,
  });
  final String title, subtitle;
  final AideaTaskStatus status;
  final Widget leading, action;
  final Widget? source;
  final VoidCallback onPressed;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final color = switch (status) {
      AideaTaskStatus.waitingConfirm => c.accent,
      AideaTaskStatus.done || AideaTaskStatus.queued => c.positive,
      AideaTaskStatus.failed => c.critical,
      AideaTaskStatus.paused || AideaTaskStatus.denied || AideaTaskStatus.interrupted => c.caution,
      _ => c.labelSecondary,
    };
    final tile = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(10)),
      child: Semantics(
        label: status.label,
        child: IconTheme(
          data: IconThemeData(size: 20, color: color),
          child: leading,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        spacing: 12,
        children: [
          if (onMore == null)
            tile
          else
            Tooltip(
              message: '任务操作',
              child: AideaAction(
                label: '任务操作',
                onPressed: onMore,
                child: SizedBox.square(dimension: 44, child: Center(child: tile)),
              ),
            ),
          Expanded(
            child: AideaAction(
              scale: false,
              onPressed: onPressed,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    style: t.typography.body.copyWith(fontWeight: FontWeight.w600),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    subtitle,
                    style: t.typography.caption.copyWith(color: c.labelTertiary),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  ?source,
                ],
              ),
            ),
          ),
          action,
        ],
      ),
    );
  }
}

class AideaTaskStep {
  const AideaTaskStep(
    this.title,
    this.status, {
    this.detail,
    this.tool,
    this.toolLabel,
    this.elapsed,
    this.description,
    this.progress,
  });
  final String title;
  final AideaTaskStatus status;
  final String? detail, tool, toolLabel, description;
  final Duration? elapsed;

  /// Fraction of this step alone. The card tracks overall progress separately.
  final double? progress;

  /// Denied and skipped steps count as processed.
  static double overallProgress(List<AideaTaskStep> steps) {
    if (steps.isEmpty) return 0;
    final completed = steps
        .where(
          (s) => const {
            AideaTaskStatus.done,
            AideaTaskStatus.denied,
            AideaTaskStatus.skipped,
          }.contains(s.status),
        )
        .length;
    final active = steps
        .where((s) => s.status == AideaTaskStatus.running || s.status == AideaTaskStatus.paused)
        .firstOrNull;
    return (completed + (active?.progress ?? 0).clamp(0, 1)) / steps.length;
  }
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
    final current = widget.steps.indexWhere((step) => step.status == status);
    final position = '第 ${current + 1}/${widget.steps.length} 步';
    final summary = switch (status) {
      AideaTaskStatus.running when current >= 0 => '$position · ${widget.steps[current].title}',
      AideaTaskStatus.paused when current >= 0 => '${status.label} · $position',
      AideaTaskStatus.waitingConfirm ||
      AideaTaskStatus.cancelled ||
      AideaTaskStatus.interrupted ||
      AideaTaskStatus.denied ||
      AideaTaskStatus.skipped when current >= 0 => '${status.label} · ${widget.steps[current].title}',
      _ => '${status.label} · $complete / ${widget.steps.length} 步',
    };
    final details = !expanded
        ? const SizedBox.shrink()
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!const {
                AideaTaskStatus.done,
                AideaTaskStatus.denied,
                AideaTaskStatus.cancelled,
                AideaTaskStatus.interrupted,
                AideaTaskStatus.skipped,
              }.contains(status))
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
                          summary,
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
  const _StepRow({super.key, required this.step, required this.last});
  final AideaTaskStep step;
  final bool last;
  @override
  State<_StepRow> createState() => _StepRowState();
}

class _StepRowState extends State<_StepRow> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, step = widget.step;
    final waiting = step.status == AideaTaskStatus.waitingConfirm;
    final expandable = step.description != null || step.tool != null;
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
                        child: AideaTaskStatusGlyph(step.status, progress: step.progress),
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
                      if ((step.toolLabel ?? (step.tool == null ? null : '调用工具')) case final tool?)
                        Container(
                          constraints: const BoxConstraints(maxWidth: 100),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: waiting ? c.accentTint : c.fillSecondary,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            tool,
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    Text('技术详情', style: t.typography.caption.copyWith(fontWeight: FontWeight.w600)),
                    SelectableText(
                      step.description ?? step.tool!,
                      style: t.typography.mono.copyWith(height: 1.6),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

enum AideaDecision { pending, approved, rejected }

class AideaConfirmCard extends StatefulWidget {
  const AideaConfirmCard({
    super.key,
    required this.title,
    required this.details,
    required this.onDecision,
    this.detailColors = const {},
    this.longContent = const {},
    this.foldContent = true,
    this.highlightPythonContent = false,
    this.command,
    this.sessionScopeDetails,
    this.impact,
    this.undo,
    this.tool,
    this.safetyNote,
    this.onApproveSession,
    this.decision = AideaDecision.pending,
    this.resolution,
    this.outcome,
  });
  final String title;
  final String? tool, safetyNote;
  final VoidCallback? onApproveSession;
  final Map<String, String> details, longContent;
  final bool highlightPythonContent, foldContent;
  final String? command, sessionScopeDetails, impact, undo;
  final Map<String, Color> detailColors;
  final ValueChanged<AideaDecision> onDecision;
  final AideaDecision decision;

  /// The host supplies an actual tool receipt, never a predicted result.
  final String? resolution;
  final AideaTaskStatus? outcome;
  @override
  State<AideaConfirmCard> createState() => _ConfirmCardState();
}

class _ConfirmCardState extends State<AideaConfirmCard> {
  bool remember = false;

  @override
  void didUpdateWidget(AideaConfirmCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.decision != widget.decision ||
        oldWidget.title != widget.title ||
        oldWidget.tool != widget.tool ||
        oldWidget.command != widget.command ||
        oldWidget.sessionScopeDetails != widget.sessionScopeDetails ||
        !mapEquals(oldWidget.details, widget.details) ||
        !mapEquals(oldWidget.longContent, widget.longContent) ||
        widget.onApproveSession == null) {
      remember = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final pending = widget.decision == AideaDecision.pending;
    if (!pending) {
      final approved = widget.decision == AideaDecision.approved;
      final failed =
          approved &&
          const {
            AideaTaskStatus.failed,
            AideaTaskStatus.interrupted,
            AideaTaskStatus.cancelled,
            AideaTaskStatus.denied,
            AideaTaskStatus.skipped,
          }.contains(widget.outcome);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          spacing: 7,
          children: [
            Icon(
              failed
                  ? LucideIcons.circleAlert
                  : approved
                  ? LucideIcons.check
                  : LucideIcons.x,
              size: 16,
              color: failed
                  ? c.critical
                  : approved && widget.outcome == AideaTaskStatus.done
                  ? c.positive
                  : c.labelSecondary,
            ),
            Expanded(
              child: Text(
                '${approved ? '已批准' : '已拒绝'} · ${widget.resolution ?? widget.title}',
                style: t.typography.caption,
              ),
            ),
          ],
        ),
      );
    }
    final note = [
      ?widget.safetyNote,
      if (widget.impact != null) '影响 · ${widget.impact}',
      if (widget.undo != null) '撤销 · ${widget.undo}',
    ].join(' · ');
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
          Row(
            spacing: 6,
            children: [
              Icon(LucideIcons.shieldAlert, color: c.accent, size: t.metrics.smallIcon),
              Flexible(
                child: Text(
                  widget.tool == null ? '需要你确认' : '需要你确认 · ${widget.tool}',
                  style: t.typography.caption.copyWith(color: c.accent, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          Text(widget.title, style: t.typography.heading),
          if (pending) ...[
            if (widget.details.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(color: c.bgSecondary, borderRadius: BorderRadius.circular(12)),
                child: Column(
                  children: [
                    for (final (i, e) in widget.details.entries.indexed) ...[
                      if (i > 0) Divider(height: .5, thickness: .5, color: c.separator),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(
                          spacing: 10,
                          children: [
                            if (widget.detailColors[e.key] case final color?)
                              Container(
                                width: 3,
                                height: 16,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(2),
                                  color: color,
                                ),
                              ),
                            SizedBox(
                              width: t.touch ? 76 : 72,
                              child: Text(
                                e.key == '本会话放行范围' ? '放行范围' : e.key,
                                style: t.typography.caption.copyWith(
                                  color: c.isDark ? c.labelTertiary : c.labelSecondary,
                                  fontFeatures: AideaTypography.tabularFigures,
                                ),
                              ),
                            ),
                            Expanded(
                              child: SelectableText(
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
            for (final entry in widget.longContent.entries)
              _ApprovalArgument(
                key: ValueKey(entry.key),
                label: entry.key,
                showLabel: entry.key != '内容',
                value: entry.value,
                folded: widget.foldContent,
                highlightPython: widget.highlightPythonContent,
              ),
            if (widget.sessionScopeDetails case final scope?)
              _ApprovalArgument(label: '本会话放行范围', value: scope, expandLabel: '展开完整放行范围'),
            if (widget.command case final command?)
              _ApprovalArgument(label: '命令', value: command, command: true, folded: widget.foldContent),
            if (widget.onApproveSession != null)
              Semantics(
                checked: remember,
                child: AideaAction(
                  onPressed: () => setState(() => remember = !remember),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: t.touch ? 44 : 26),
                    child: Row(
                      spacing: 7,
                      children: [
                        Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: remember ? c.accentFill : null,
                            border: Border.all(color: remember ? c.accentFill : c.labelTertiary),
                          ),
                          child: remember ? Icon(LucideIcons.check, size: 13, color: c.onAccent) : null,
                        ),
                        Expanded(child: Text('这个对话里，同类操作不再询问', style: t.typography.caption)),
                      ],
                    ),
                  ),
                ),
              ),
            LayoutBuilder(
              builder: (context, box) {
                final actions = Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    AideaButton('拒绝', onPressed: () => widget.onDecision(AideaDecision.rejected)),
                    AideaButton(
                      '批准',
                      role: AideaButtonRole.primary,
                      onPressed: remember && widget.onApproveSession != null
                          ? widget.onApproveSession
                          : () => widget.onDecision(AideaDecision.approved),
                    ),
                  ],
                );
                final footer = Text(note, style: t.typography.caption.copyWith(color: c.labelSecondary));
                if (box.maxWidth < 210 || MediaQuery.textScalerOf(context).scale(13) > 18) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      if (note.isNotEmpty) footer,
                      Align(alignment: Alignment.centerRight, child: actions),
                    ],
                  );
                }
                return Row(
                  spacing: 8,
                  children: [
                    Expanded(child: footer),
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

class _ApprovalArgument extends StatefulWidget {
  const _ApprovalArgument({
    super.key,
    required this.label,
    required this.value,
    this.command = false,
    this.folded = true,
    this.expandLabel,
    this.highlightPython = false,
    this.showLabel = true,
  });
  final String label, value;
  final String? expandLabel;
  final bool command, highlightPython, folded, showLabel;
  @override
  State<_ApprovalArgument> createState() => _ApprovalArgumentState();
}

class _ApprovalArgumentState extends State<_ApprovalArgument> {
  late bool expanded = !widget.folded;

  @override
  void didUpdateWidget(_ApprovalArgument oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value || widget.folded != oldWidget.folded) {
      expanded = !widget.folded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final lines = widget.value.split('\n');
    final preview = widget.command ? lines.first + (lines.length > 1 ? ' …' : '') : lines.take(4).join('\n');
    return LayoutBuilder(
      builder: (context, box) {
        final style = t.typography.mono.copyWith(height: 1.6);
        final maxLines = widget.command ? 1 : 4;
        final previewSpan = widget.highlightPython
            ? aideaPythonCodeSpan(context, preview)
            : TextSpan(text: preview);
        final painter = TextPainter(
          text: TextSpan(style: style, children: [previewSpan]),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: maxLines,
        )..layout(maxWidth: (box.maxWidth - 24).clamp(0.0, double.infinity));
        final foldable = widget.expandLabel != null || lines.length > maxLines || painter.didExceedMaxLines;
        painter.dispose();
        final text = widget.highlightPython
            ? Text.rich(previewSpan, maxLines: maxLines, overflow: TextOverflow.clip, style: style)
            : Text(
                preview,
                maxLines: maxLines,
                overflow: widget.command ? TextOverflow.ellipsis : TextOverflow.clip,
                style: style,
              );
        return DecoratedBox(
          decoration: BoxDecoration(
            color: c.code,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.hairline, width: .5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.showLabel && (widget.expandLabel == null || expanded))
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Text(widget.label, style: t.typography.caption),
                ),
              if (widget.expandLabel == null || expanded)
                Padding(
                  padding: EdgeInsets.fromLTRB(12, widget.showLabel ? 4 : 10, 12, 8),
                  child: expanded || !foldable
                      ? ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 240),
                          child: SingleChildScrollView(
                            primary: false,
                            child: widget.highlightPython
                                ? SelectableText.rich(
                                    aideaPythonCodeSpan(context, widget.value),
                                    style: style,
                                  )
                                : SelectableText(widget.value, style: style),
                          ),
                        )
                      : widget.command
                      ? text
                      : ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (rect) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.white, Colors.transparent],
                            stops: [.55, 1],
                          ).createShader(rect),
                          child: text,
                        ),
                ),
              if (foldable) ...[
                if (widget.expandLabel == null || expanded)
                  Divider(height: .5, thickness: .5, color: c.separator),
                Semantics(
                  expanded: expanded,
                  child: AideaButton(
                    expanded
                        ? widget.showLabel
                              ? '收起${widget.label}'
                              : '收起'
                        : widget.expandLabel ?? (widget.command ? '展开完整命令' : '展开全部 ${lines.length} 行'),
                    trailing: Icon(expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown),
                    role: AideaButtonRole.text,
                    size: AideaSize.small,
                    onPressed: () => setState(() => expanded = !expanded),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
