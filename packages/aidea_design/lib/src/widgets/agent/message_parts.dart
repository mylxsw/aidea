import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../foundation/action.dart';
import '../../foundation/glass_fade.dart';
import '../../foundation/provider_mark.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../controls/buttons.dart';
import '../controls/indicators.dart';
import '../controls/lists.dart';
import '../controls/selection.dart';
import '../overlays/presentation.dart';

class AideaThinkingBlock extends StatefulWidget {
  const AideaThinkingBlock(this.text, {super.key, required this.elapsed, this.live = false, this.summary});
  final String text;
  final String? summary;
  final Duration elapsed;
  final bool live;
  @override
  State<AideaThinkingBlock> createState() => _ThinkingState();
}

class _ThinkingState extends State<AideaThinkingBlock> with SingleTickerProviderStateMixin {
  late final pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
    lowerBound: .5,
    upperBound: 1,
    value: 1,
  );
  late bool open = widget.live;
  @override
  void didUpdateWidget(AideaThinkingBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.live != oldWidget.live) open = widget.live;
  }

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    if (widget.live && !t.reducedMotion) {
      if (!pulse.isAnimating) pulse.repeat(reverse: true);
    } else {
      pulse.stop();
      pulse.value = 1;
    }
    final label = [
      widget.live ? '思考中' : '已思考 ${max(1, (widget.elapsed.inMilliseconds / 1000).round())} 秒',
      if (widget.live) '${widget.elapsed.inSeconds} 秒',
      ?widget.summary,
    ].join(' · ');
    final ink = widget.live ? c.accentInk : c.labelSecondary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AideaAction(
          radius: t.radii.pill,
          onPressed: () => setState(() => open = !open),
          child: Container(
            constraints: BoxConstraints(minHeight: t.touch ? 44 : 26),
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: c.fillSecondary,
              borderRadius: t.radii.pill,
              border: Border.all(color: c.hairline, width: .5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Icon(LucideIcons.gauge, size: 14, color: ink),
                Flexible(
                  child: FadeTransition(
                    opacity: pulse,
                    child: Text(
                      label,
                      style: t.typography.caption.copyWith(color: ink, fontSize: t.touch ? 14 : 12.5),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: t.motion.feedback,
                  child: Icon(LucideIcons.chevronDown, size: 14, color: ink),
                ),
              ],
            ),
          ),
        ),
        if (open)
          Container(
            margin: const EdgeInsets.only(top: 10, bottom: 2),
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: c.separator, width: 2)),
            ),
            child: SelectionArea(
              child: Text(
                widget.text,
                style: t.typography.caption.copyWith(height: 1.65, fontSize: t.touch ? 14 : 12.5),
              ),
            ),
          ),
        const SizedBox(height: 10),
      ],
    );
  }
}

enum AideaMessageAction {
  copy('复制', LucideIcons.copy),
  retry('重试', LucideIcons.rotateCcw),
  edit('编辑', LucideIcons.pencil),
  quote('引用', LucideIcons.quote),
  delete('删除', LucideIcons.trash2),
  export('导出', LucideIcons.download),
  more('更多', LucideIcons.ellipsis);

  const AideaMessageAction(this.label, this.icon);
  final String label;
  final IconData icon;
}

class AideaMessageMeta extends StatelessWidget {
  const AideaMessageMeta({
    super.key,
    required this.provider,
    required this.model,
    this.thinking,
    this.cost,
    this.byok = false,
  });
  final AideaProvider provider;
  final String model;
  final String? thinking;
  final int? cost;
  final bool byok;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final label = [
      model,
      if (thinking != null) '思考 $thinking',
      if (byok) '自有 Key' else if (cost != null) '$cost 智慧果',
    ].join(' · ');
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        AideaProviderMark(provider),
        Flexible(
          child: Tooltip(
            message: label,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.typography.caption.copyWith(
                fontSize: t.touch ? 12.5 : 11.5,
                color: t.colors.labelTertiary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Wrap the whole message so moving from the text to the toolbar retains hover.
class AideaMessageActions extends StatefulWidget {
  const AideaMessageActions({
    super.key,
    required this.child,
    required this.actions,
    this.alwaysVisible = false,
    this.onMoreMenu,
    this.meta,
    this.suggestions = const {},
  });
  final Widget child;
  final Map<AideaMessageAction, VoidCallback> actions;
  final bool alwaysVisible;
  final ValueChanged<BuildContext>? onMoreMenu;
  final AideaMessageMeta? meta;
  final Map<String, VoidCallback> suggestions;
  @override
  State<AideaMessageActions> createState() => _ActionsState();
}

class _ActionsState extends State<AideaMessageActions> {
  bool hover = false, focus = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final visible = t.touch || widget.alwaysVisible || hover || focus;
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (v) => setState(() => focus = v),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            widget.child,
            const SizedBox(height: 8),
            IgnorePointer(
              ignoring: !visible,
              child: AnimatedOpacity(
                alwaysIncludeSemantics: true,
                opacity: visible ? 1 : 0,
                duration: t.motion.feedback,
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 1,
                  children: [
                    for (final e in widget.actions.entries)
                      SizedBox.square(
                        dimension: t.touch ? 36 : 28,
                        child: AideaIconButton(
                          e.key.icon,
                          onPressed: e.value,
                          tooltip: e.key.label,
                          iconSize: t.touch ? 17 : 15,
                          color: t.colors.labelTertiary,
                        ),
                      ),
                    if (widget.onMoreMenu case final open?)
                      SizedBox.square(
                        dimension: t.touch ? 36 : 28,
                        child: Builder(
                          builder: (anchor) => AideaIconButton(
                            AideaMessageAction.more.icon,
                            onPressed: () => open(anchor),
                            tooltip: AideaMessageAction.more.label,
                            iconSize: t.touch ? 17 : 15,
                            color: t.colors.labelTertiary,
                          ),
                        ),
                      ),
                    if (widget.meta != null)
                      Padding(padding: const EdgeInsets.only(left: 5), child: widget.meta),
                  ],
                ),
              ),
            ),
            if (widget.suggestions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in widget.suggestions.entries)
                      AideaChip(
                        entry.key,
                        leading: Icon(LucideIcons.sparkles, color: t.colors.accent, size: 12),
                        onPressed: entry.value,
                        labelColor: t.colors.labelSecondary,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// AppKit-style trailing placement for a message's contextual actions.
Future<T?> showAideaTrailingMenu<T>(
  BuildContext anchor, {
  required List<AideaMenuEntry<T>> items,
  Map<T, AideaProvider> providers = const {},
}) {
  final navigator = Navigator.of(anchor);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final box = anchor.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  final theme = anchor.aidea;
  final captured = InheritedTheme.capture(from: anchor, to: navigator.context);
  return showGeneralDialog<T>(
    context: anchor,
    useRootNavigator: false,
    barrierLabel: '关闭',
    barrierDismissible: true,
    barrierColor: Colors.transparent,
    transitionDuration: theme.motion.feedback,
    pageBuilder: (context, _, _) => captured.wrap(
      Material(
        type: MaterialType.transparency,
        child: CustomSingleChildLayout(
          delegate: _TrailingMenuLayout(rect, MediaQuery.paddingOf(context)),
          child: providers.isEmpty
              ? AideaMenu<T>(items: items, onSelected: (value) => Navigator.of(context).pop(value))
              : _ProviderActionMenu<T>(
                  items: items,
                  providers: providers,
                  onSelected: (value) => Navigator.of(context).pop(value),
                ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) => GlassFade.transition(
      opacity: animation,
      child: ScaleTransition(
        alignment: Alignment(
          (2 * rect.right / overlay.size.width - 1).clamp(-1.0, 1.0),
          (2 * rect.bottom / overlay.size.height - 1).clamp(-1.0, 1.0),
        ),
        scale: Tween(begin: .96, end: 1.0).animate(animation),
        child: child,
      ),
    ),
  );
}

// Provider branding belongs to reply actions. The other menu entry points
// keep the shared menu renderer.
class _ProviderActionMenu<T> extends AideaMenu<T> {
  const _ProviderActionMenu({
    required super.items,
    required super.onSelected,
    required this.providers,
  });

  final Map<T, AideaProvider> providers;

  @override
  Widget build(BuildContext context) => AideaOverlaySurface(
    tier: AideaGlassTier.thick,
    radius: BorderRadius.circular(context.aidea.radii.menu),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in items)
            if (entry.divider)
              Divider(indent: 8, endIndent: 8, thickness: .5, height: 10, color: context.colors.separator)
            else if (entry.value == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                child: Text(
                  entry.label,
                  style: context.aidea.typography.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: context.aidea.touch ? 13 : 11,
                  ),
                ),
              )
            else
              AideaButtonListItem(
                entry.label,
                subtitle: entry.subtitle,
                leading: switch (providers[entry.value]) {
                  final provider? => AideaProviderMark(provider, size: 16),
                  null => Icon(entry.icon ?? LucideIcons.circle),
                },
                trailing: entry.shortcut == null ? null : AideaKeycap(entry.shortcut!),
                danger: entry.danger,
                disabled: entry.disabled,
                checked: entry.checked,
                onPressed: () => onSelected(entry.value as T),
              ),
        ],
      ),
    ),
  );
}

class _TrailingMenuLayout extends SingleChildLayoutDelegate {
  const _TrailingMenuLayout(this.anchor, this.padding);
  final Rect anchor;
  final EdgeInsets padding;
  static const double _gap = 6;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final available = max(anchor.top - padding.top, constraints.maxHeight - padding.bottom - anchor.bottom);
    final width = (constraints.maxWidth - padding.horizontal - 2 * _gap).clamp(0.0, 196.0);
    return BoxConstraints.tightFor(width: width).copyWith(maxHeight: max(0, available - _gap * 2));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = padding.left + _gap;
    final right = max(left, size.width - padding.right - _gap - childSize.width);
    final bottom = size.height - padding.bottom - _gap;
    final below = anchor.bottom + _gap;
    return Offset(
      (anchor.right - childSize.width).clamp(left, right),
      below + childSize.height <= bottom
          ? below
          : max(padding.top + _gap, anchor.top - childSize.height - _gap),
    );
  }

  @override
  bool shouldRelayout(_TrailingMenuLayout oldDelegate) =>
      oldDelegate.anchor != anchor || oldDelegate.padding != padding;
}

class AideaAttachmentBar extends StatelessWidget {
  const AideaAttachmentBar(this.children, {super.key});
  final List<AideaAttachmentChip> children;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 6, runSpacing: 6, children: children);
}

class AideaAttachmentChip extends StatelessWidget {
  const AideaAttachmentChip(
    this.name, {
    super.key,
    this.detail,
    this.thumbnail,
    this.onPreview,
    this.onRemove,
  });
  final String name;
  final String? detail;
  final ImageProvider? thumbnail;
  final VoidCallback? onPreview, onRemove;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, ext = name.split('.').last.toUpperCase();
    final radius = BorderRadius.circular(14);
    final card = Container(
      constraints: const BoxConstraints(maxWidth: 240),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: radius,
        border: Border.all(color: c.hairline, width: .5),
        boxShadow: const [BoxShadow(color: Color(0x0a000000), offset: Offset(0, 1), blurRadius: 3)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: AideaAction(
              onPressed: onPreview,
              radius: radius,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(7, 7, 9, 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 9,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: switch (ext) {
                          'PDF' => const Color(0xffe0533d),
                          'XLS' || 'XLSX' => const Color(0xff1f8f55),
                          'DOC' || 'DOCX' => const Color(0xff3c6fd1),
                          _ => c.purple,
                        },
                        image: thumbnail == null
                            ? null
                            : DecorationImage(image: thumbnail!, fit: BoxFit.cover),
                      ),
                      child: thumbnail != null
                          ? null
                          : ext.length > 4 || !name.contains('.')
                          ? const Icon(LucideIcons.code, size: 18, color: Colors.white)
                          : Text(
                              ext,
                              style: t.typography.control.copyWith(color: Colors.white, fontSize: 10),
                            ),
                    ),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: t.typography.control.copyWith(fontSize: t.touch ? 14 : 12.5),
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (detail != null)
                            Text(
                              detail!,
                              style: t.typography.caption.copyWith(fontSize: 11),
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (onRemove == null) return card;
    // Keep the entire hit target inside the Stack, even above the card rim.
    final hit = t.touch ? 44.0 : 24.0;
    final inset = hit / 2 - 4;
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(top: inset, right: inset),
          child: card,
        ),
        Positioned(
          top: 0,
          right: 0,
          child: Tooltip(
            message: '移除 $name',
            child: AideaAction(
              label: '移除 $name',
              onPressed: onRemove,
              child: SizedBox.square(
                dimension: hit,
                child: Center(
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.label,
                      boxShadow: [BoxShadow(color: c.card, spreadRadius: 2)],
                    ),
                    child: Icon(LucideIcons.x, size: 10, color: c.bg),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
