import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../controls/buttons.dart';
import '../surface/materials.dart';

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
        AideaGlassSurface(
          tier: AideaGlassTier.clear,
          radius: t.radii.pill,
          child: AideaAction(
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
                  Icon(Icons.speed, size: 14, color: ink),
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
                    child: Icon(Icons.keyboard_arrow_down, size: 14, color: ink),
                  ),
                ],
              ),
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
  copy('复制', Icons.copy_rounded),
  retry('重新生成', Icons.refresh),
  edit('编辑', Icons.edit_outlined),
  quote('引用', Icons.format_quote),
  delete('删除', Icons.delete_outline),
  export('导出', Icons.ios_share);

  const AideaMessageAction(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Wrap the whole message so moving from the text to the toolbar retains hover.
class AideaMessageActions extends StatefulWidget {
  const AideaMessageActions({
    super.key,
    required this.child,
    required this.actions,
    this.alwaysVisible = false,
  });
  final Widget child;
  final Map<AideaMessageAction, VoidCallback> actions;
  final bool alwaysVisible;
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
            IgnorePointer(
              ignoring: !visible,
              child: AnimatedOpacity(
                alwaysIncludeSemantics: true,
                opacity: visible ? 1 : 0,
                duration: t.motion.feedback,
                child: Wrap(
                  children: [
                    for (final e in widget.actions.entries)
                      AideaIconButton(e.key.icon, onPressed: e.value, tooltip: e.key.label),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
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
                          ? const Icon(Icons.code, size: 18, color: Colors.white)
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
                    child: Icon(Icons.close, size: 10, color: c.bg),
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
