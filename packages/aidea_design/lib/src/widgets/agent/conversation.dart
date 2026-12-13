import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../controls/buttons.dart';
import '../controls/indicators.dart';
import '../surface/materials.dart';

class AideaMessageBubble extends StatefulWidget {
  const AideaMessageBubble(this.text, {super.key, this.user = false, this.thinking});
  final String text;
  final bool user;
  final String? thinking;
  @override
  State<AideaMessageBubble> createState() => _MessageState();
}

class _MessageState extends State<AideaMessageBubble> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    if (widget.user) {
      return LayoutBuilder(
        builder: (context, box) => Align(
          alignment: Alignment.centerRight,
          child: Container(
            constraints: BoxConstraints(maxWidth: math.min(520, box.maxWidth * .86)),
            padding: EdgeInsets.symmetric(vertical: t.touch ? 10 : 9, horizontal: t.touch ? 16 : 15),
            decoration: BoxDecoration(
              color: c.bubble,
              borderRadius: BorderRadius.circular(t.radii.multi)
                  .copyWith(bottomRight: const Radius.circular(6)),
            ),
            child: SelectableText(widget.text, style: t.typography.body.copyWith(height: 1.6)),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        if (widget.thinking != null) ...[
          AideaButton(
            '思考过程',
            size: AideaSize.small,
            leading: const Icon(Icons.auto_awesome_outlined),
            trailing: Icon(open ? Icons.expand_less : Icons.expand_more),
            onPressed: () => setState(() => open = !open),
          ),
          if (open)
            Container(
              padding: const EdgeInsets.only(left: 12),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(width: 2, color: c.separator)),
              ),
              child: SelectableText(widget.thinking!, style: t.typography.caption),
            ),
        ],
        SelectableText(widget.text, style: t.typography.body.copyWith(height: 1.72)),
      ],
    );
  }
}

class AideaArtifactCard extends StatelessWidget {
  const AideaArtifactCard({
    super.key,
    required this.title,
    required this.preview,
    this.subtitle,
    this.updated = false,
    this.selected = false,
    required this.onPressed,
  });
  final String title;
  final String? subtitle;
  final Widget preview;
  final bool updated, selected;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => AideaCard(
    selected: selected,
    onPressed: onPressed,
    padding: const EdgeInsets.all(8),
    child: LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < 330;
        final image = ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(width: small ? double.infinity : 128, height: small ? 124 : 84, child: preview),
        );
        final info = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [
            Row(
              spacing: 6,
              children: [
                Text('成果物', style: context.type.caption),
                if (updated) const AideaBadge('新更新'),
              ],
            ),
            Text(title, style: context.type.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (subtitle != null) Text(subtitle!, style: context.type.caption),
          ],
        );
        return small
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [image, info])
            : Row(
                spacing: 14,
                children: [
                  image,
                  Expanded(child: info),
                  const Icon(Icons.chevron_right_rounded),
                ],
              );
      },
    ),
  );
}

class AideaEmptyState extends StatelessWidget {
  const AideaEmptyState({
    super.key,
    this.title = '今天想做点什么？',
    this.subtitle,
    required this.prompts,
    required this.onPrompt,
  });
  final String title;
  final String? subtitle;
  final List<String> prompts;
  final ValueChanged<String> onPrompt;
  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 600),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Image.asset('assets/aidea.webp', package: 'aidea_design', width: 56, height: 56),
          Text(title, textAlign: TextAlign.center, style: context.type.display.copyWith(fontSize: 26)),
          if (subtitle != null) Text(subtitle!, textAlign: TextAlign.center, style: context.type.caption),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) => Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final prompt in prompts)
                  SizedBox(
                    width: box.maxWidth < 480 ? box.maxWidth : (box.maxWidth - 10) / 2,
                    child: AideaCard(
                      elevated: false,
                      onPressed: () => onPrompt(prompt),
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        spacing: 12,
                        children: [
                          Icon(Icons.auto_awesome_outlined, color: context.colors.accent),
                          Expanded(child: Text(prompt, style: context.type.control)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
