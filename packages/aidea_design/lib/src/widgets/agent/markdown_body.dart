import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:markdown/markdown.dart' as md;

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../controls/buttons.dart';
import '../surface/materials.dart';

/// Renders the latest accumulated message synchronously. No HTML or network images.
class AideaMarkdownBody extends StatefulWidget {
  const AideaMarkdownBody(this.source, {super.key, this.onLink, this.onQuote});
  final ValueChanged<String>? onQuote;
  final String source;
  final ValueChanged<String>? onLink;
  @override
  State<AideaMarkdownBody> createState() => _MarkdownState();
}

class _MarkdownState extends State<AideaMarkdownBody> {
  List<md.Node> parse() =>
      md.Document(extensionSet: md.ExtensionSet.gitHubFlavored, encodeHtml: false).parse(widget.source);
  late List<md.Node> blocks = parse();
  @override
  void didUpdateWidget(AideaMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) blocks = parse();
  }

  @override
  Widget build(BuildContext context) => AideaQuoteSelection(onQuote: widget.onQuote, child: _blocks(blocks));

  Widget _blocks(List<md.Node> nodes) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [for (final node in nodes) _block(node)],
  );

  Widget _block(md.Node node) {
    final t = context.aidea, c = t.colors;
    final body = t.typography.body.copyWith(height: 1.72);
    if (node is! md.Element) return Text(node.textContent, style: body);
    final children = node.children ?? [];
    switch (node.tag) {
      case 'hr':
        return Divider(height: 1, color: c.separator);
      case 'blockquote':
        return Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(width: 2, color: c.separator)),
          ),
          padding: const EdgeInsets.only(left: 12),
          child: _blocks(children),
        );
      case 'pre':
        final code = children.first as md.Element;
        return _CodeCard(
          code.textContent.replaceFirst(RegExp(r'\n$'), ''),
          code.attributes['class']?.replaceFirst('language-', '') ?? 'text',
        );
      case 'table':
        final rows = children.whereType<md.Element>().expand(
          (group) => group.children!.whereType<md.Element>(),
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder(horizontalInside: BorderSide(color: c.separator, width: .5)),
            children: [
              for (final row in rows)
                TableRow(
                  children: [
                    for (final cell in row.children!.whereType<md.Element>())
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        child: Text.rich(
                          _span(cell),
                          style: cell.tag == 'th'
                              ? t.typography.caption.copyWith(fontWeight: FontWeight.w600)
                              : body,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
      case 'ul':
      case 'ol':
        final start = int.tryParse(node.attributes['start'] ?? '') ?? 1;
        return Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 3,
          children: [
            for (final (i, item) in children.indexed)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    constraints: const BoxConstraints(minWidth: 20),
                    child: Text(node.tag == 'ol' ? '${start + i}. ' : ' • ', style: body),
                  ),
                  Expanded(child: _block(item)),
                ],
              ),
          ],
        );
      case 'li':
        // Tight list items have inline children, loose items contain paragraphs.
        if (children.any((n) => n is md.Element && {'p', 'ol', 'ul', 'pre', 'blockquote'}.contains(n.tag))) {
          final leading = children
              .takeWhile((n) => n is! md.Element || !{'p', 'ol', 'ul', 'pre', 'blockquote'}.contains(n.tag))
              .toList();
          return _blocks([
            if (leading.isNotEmpty) md.Element('p', leading),
            ...children.skip(leading.length),
          ]);
        }
    }
    return Text.rich(
      _span(node),
      style: switch (node.tag) {
        'h1' => t.typography.title,
        'h2' || 'h3' || 'h4' || 'h5' || 'h6' => t.typography.heading,
        _ => body,
      },
    );
  }

  InlineSpan _span(md.Node node) {
    if (node is! md.Element) return TextSpan(text: node.textContent);
    final t = context.aidea, c = t.colors;
    if (node.tag == 'br') return const TextSpan(text: '\n');
    if (node.tag == 'a' && widget.onLink != null) {
      return WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: Size.zero,
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: () => widget.onLink!(node.attributes['href']!),
          child: Text(
            node.textContent,
            style: t.typography.body.copyWith(color: c.accentInk, decoration: TextDecoration.underline),
          ),
        ),
      );
    }
    final style = switch (node.tag) {
      'strong' => const TextStyle(fontWeight: FontWeight.w600),
      'em' => const TextStyle(fontStyle: FontStyle.italic),
      'del' => const TextStyle(decoration: TextDecoration.lineThrough),
      'code' => t.typography.mono.copyWith(backgroundColor: c.code),
      _ => null,
    };
    return TextSpan(style: style, children: node.children?.map(_span).toList());
  }
}

class _CodeCard extends StatefulWidget {
  const _CodeCard(this.source, this.language);
  final String source, language;
  @override
  State<_CodeCard> createState() => _CodeState();
}

class _CodeState extends State<_CodeCard> {
  Timer? reset;
  String label = '复制';
  static final tokens = RegExp(
    r'''//[^\n]*|#[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\b(?:async|await|import|from|return|const|let|var|final|void|def|class|if|else|for|while|function|func|int|String|true|false|null|print|\d+(?:\.\d+)?)\b''',
  );
  @override
  void dispose() {
    reset?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(_CodeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      reset?.cancel();
      label = '复制';
    }
  }

  Future<void> copy() async {
    final source = widget.source;
    var result = '已复制';
    try {
      await Clipboard.setData(ClipboardData(text: source));
    } on PlatformException {
      result = '复制失败';
    }
    if (!mounted || source != widget.source) return;
    reset?.cancel();
    setState(() => label = result);
    reset = Timer(const Duration(seconds: 2), () => setState(() => label = '复制'));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final spans = <InlineSpan>[];
    widget.source.splitMapJoin(
      tokens,
      onMatch: (match) {
        final token = match[0]!;
        final color = switch (token[0]) {
          '/' || '#' => c.labelSecondary,
          '"' || "'" => c.positive,
          _ => c.purple,
        };
        spans.add(
          TextSpan(
            text: token,
            style: TextStyle(color: color),
          ),
        );
        return '';
      },
      onNonMatch: (s) {
        spans.add(TextSpan(text: s));
        return '';
      },
    );
    return Container(
      decoration: BoxDecoration(
        color: c.code,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: .5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(widget.language, style: t.typography.caption, overflow: TextOverflow.ellipsis),
                ),
                AideaButton(
                  label,
                  leading: Icon(label == '已复制' ? LucideIcons.check : LucideIcons.copy),
                  role: AideaButtonRole.text,
                  size: AideaSize.small,
                  onPressed: copy,
                ),
              ],
            ),
          ),
          Divider(height: .5, color: c.hairline),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(14),
            child: Text.rich(TextSpan(children: spans), style: t.typography.mono),
          ),
        ],
      ),
    );
  }
}

/// Show follow-up actions next to a mouse selection. Keep the platform menu
/// for keyboard, secondary-click and touch selection.
class AideaQuoteSelection extends StatefulWidget {
  const AideaQuoteSelection({super.key, required this.child, this.onQuote});
  final Widget child;
  final ValueChanged<String>? onQuote;
  @override
  State<AideaQuoteSelection> createState() => _QuoteSelectionState();
}

class _QuoteSelectionState extends State<AideaQuoteSelection> {
  final area = GlobalKey<SelectionAreaState>();
  ScrollPosition? scroll;
  late final ContextMenuController menu = ContextMenuController(
    onRemove: () {
      scroll?.removeListener(menu.remove);
      scroll = null;
    },
  );
  int? primaryPointer;
  String selected = '';

  @override
  void dispose() {
    menu.remove();
    super.dispose();
  }

  void showActions(PointerUpEvent event) {
    if (event.pointer != primaryPointer || widget.onQuote == null || selected.isEmpty) return;
    final region = area.currentState!.selectableRegion;
    final text = selected;
    final anchors = region.contextMenuAnchors;
    void finish(VoidCallback action) {
      menu.remove();
      region.clearSelection();
      action();
    }

    menu.remove();
    scroll = Scrollable.maybeOf(context)?.position;
    scroll?.addListener(menu.remove);
    menu.show(
      context: context,
      contextMenuBuilder: (context) {
        final t = context.aidea;
        final actionHeight = t.touch ? 40.0 : 32.0;
        Widget action(String label, IconData icon, VoidCallback onPressed) => AideaAction(
          onPressed: () => finish(onPressed),
          child: Container(
            height: actionHeight,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Icon(icon, size: t.touch ? 17 : 15, color: t.colors.label),
                Text(label, style: t.typography.control.copyWith(fontWeight: FontWeight.w500)),
              ],
            ),
          ),
        );
        return TextSelectionToolbar(
          toolbarBuilder: (context, child) => AideaGlassSurface(
            radius: t.radii.pill,
            padding: const EdgeInsets.all(4),
            child: Material(type: MaterialType.transparency, child: child),
          ),
          anchorAbove: anchors.primaryAnchor,
          anchorBelow: anchors.secondaryAnchor ?? event.position,
          children: [
            action('引用追问', LucideIcons.quote, () => widget.onQuote?.call(text)),
            SizedBox(
              height: actionHeight,
              child: Center(
                widthFactor: 1,
                child: Container(
                  width: .5,
                  height: 18,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  color: t.colors.separator,
                ),
              ),
            ),
            action('复制', LucideIcons.copy, () => Clipboard.setData(ClipboardData(text: text))),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onQuote == null) return SelectionArea(child: widget.child);
    return Listener(
      onPointerDown: (e) {
        primaryPointer = e.kind == PointerDeviceKind.mouse && e.buttons == kPrimaryButton ? e.pointer : null;
      },
      onPointerUp: showActions,
      child: SelectionArea(
        key: area,
        onSelectionChanged: (value) {
          menu.remove();
          selected = value?.plainText.trim() ?? '';
        },
        contextMenuBuilder: (context, region) {
          final text = selected;
          return AdaptiveTextSelectionToolbar.buttonItems(
            anchors: region.contextMenuAnchors,
            buttonItems: [
              if (text.isNotEmpty)
                ContextMenuButtonItem(
                  label: '引用追问',
                  onPressed: () {
                    region.clearSelection();
                    widget.onQuote?.call(text);
                  },
                ),
              ...region.contextMenuButtonItems,
            ],
          );
        },
        child: widget.child,
      ),
    );
  }
}
