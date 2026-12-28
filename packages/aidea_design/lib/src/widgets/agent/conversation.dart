import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/aidea_theme.dart';

import '../../foundation/action.dart';
import '../controls/indicators.dart';
import '../surface/app_icon.dart';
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
    final thought = open && widget.thinking != null
        ? Container(
            padding: const EdgeInsets.only(left: 12),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(width: 2, color: c.separator)),
            ),
            child: SelectableText(widget.thinking!, style: t.typography.caption.copyWith(height: 1.62)),
          )
        : const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 0,
      children: [
        if (widget.thinking != null) ...[
          Semantics(
            expanded: open,
            child: AideaAction(
              onPressed: () => setState(() => open = !open),
              child: Container(
                constraints: BoxConstraints(minHeight: t.touch ? 30 : 26),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(color: c.fillSecondary, borderRadius: t.radii.pill),
                child: IconTheme(
                  data: IconThemeData(size: 14, color: c.labelSecondary),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      const Icon(LucideIcons.gauge),
                      Text('思考过程', style: t.typography.caption.copyWith(fontSize: t.touch ? 13.5 : 12.5)),
                      AnimatedRotation(
                        turns: open ? .5 : 0,
                        duration: t.motion.toggle,
                        child: const Icon(LucideIcons.chevronDown),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
        if (widget.thinking != null) const SizedBox(height: 10),
        if (t.reducedMotion)
          thought
        else
          AnimatedSize(
            alignment: Alignment.topLeft,
            duration: t.motion.toggle,
            curve: Curves.easeOutCubic,
            child: thought,
          ),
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
    this.kind = '成果物',
    this.icon = LucideIcons.fileText,
    this.selected = false,
    required this.onPressed,
  });
  final String title;
  final String? subtitle;
  final Widget preview;
  final String kind;
  final IconData icon;
  final bool updated, selected;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => AideaCard(
    selected: selected,
    onPressed: onPressed,
    padding: const EdgeInsets.all(8),
    child: LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < 260 || MediaQuery.textScalerOf(context).scale(15) > 22;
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
                Icon(icon, size: 12, color: context.colors.labelTertiary),
                Flexible(
                  child: Text(
                    kind,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.type.caption.copyWith(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: context.colors.labelTertiary,
                    ),
                  ),
                ),
                if (updated) const AideaBadge('新'),
              ],
            ),
            Text(title, style: context.type.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (subtitle != null && subtitle != title)
              Text(subtitle!, style: context.type.caption, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        );
        return small
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [image, info])
            : Row(
                spacing: 14,
                children: [
                  image,
                  Expanded(child: info),
                  Icon(LucideIcons.chevronRight, size: 16, color: context.colors.labelTertiary),
                ],
              );
      },
    ),
  );
}

class AideaStarter {
  const AideaStarter(this.title, {required this.icon, this.subtitle, this.color, this.prompt});
  final String title;
  final String? subtitle, prompt;
  final IconData icon;
  final Color? color;
}

class AideaEmptyState extends StatelessWidget {
  const AideaEmptyState({
    super.key,
    this.title = '今天想做点什么？',
    this.subtitle,
    this.prompts = const [],
    this.starters = const [],
    this.modeControl,
    required this.onPrompt,
  });
  final String title;
  final String? subtitle;
  final List<String> prompts;
  final List<AideaStarter> starters;

  /// Optional Chat/Work selector used by the new-conversation welcome page.
  final Widget? modeControl;
  final ValueChanged<String> onPrompt;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final mode = modeControl;
    // Phones enlarge the bulb and use tighter starter spacing.
    final phone = t.touch && MediaQuery.sizeOf(context).width < 640;
    final gap = phone ? 8.0 : 10.0;
    final items = [
      ...starters,
      for (final (i, prompt) in prompts.indexed)
        AideaStarter(
          prompt,
          icon: const [
            LucideIcons.trendingUp,
            LucideIcons.mapPin,
            LucideIcons.fileText,
            LucideIcons.sparkles,
          ][i % 4],
        ),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AideaAppIcon(size: phone ? 64 : 56),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: t.typography.display.copyWith(fontSize: 26, height: 1.45, letterSpacing: -.52),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: t.typography.body.copyWith(color: c.labelSecondary),
              ),
            ],
            if (mode != null) ...[const SizedBox(height: 18), mode],
            SizedBox(height: phone ? 20 : 26),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: mode == null ? 600 : 400),
              child: LayoutBuilder(
                builder: (context, box) {
                  final large = MediaQuery.textScalerOf(context).scale(13) > 24;
                  final single = mode == null ? phone || box.maxWidth < 480 : large || box.maxWidth < 260;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final item in items)
                        SizedBox(
                          width: single ? box.maxWidth : (box.maxWidth - gap) / 2,
                          child: AideaCard(
                            radius: 16,
                            shadows: const [
                              BoxShadow(color: Color(0x08000000), offset: Offset(0, 1), blurRadius: 2),
                            ],
                            onPressed: () => onPrompt(item.prompt ?? item.title),
                            padding: phone && mode != null
                                ? const EdgeInsets.all(9)
                                : const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                            child: Row(
                              crossAxisAlignment: mode == null
                                  ? CrossAxisAlignment.start
                                  : CrossAxisAlignment.center,
                              spacing: phone && mode != null ? 6 : 12,
                              children: [
                                Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: item.color ?? c.accentFill,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(item.icon, color: Colors.white, size: t.metrics.smallIcon),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    spacing: 1,
                                    children: [
                                      Text(
                                        item.title,
                                        style: t.typography.body.copyWith(
                                          fontSize: phone && mode != null ? 13 : null,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      if (item.subtitle != null)
                                        Text(
                                          item.subtitle!,
                                          style: t.typography.caption.copyWith(color: c.labelTertiary),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
