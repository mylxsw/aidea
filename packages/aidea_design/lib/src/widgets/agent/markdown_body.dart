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

TextStyle _bodyStyle(BuildContext context) => context.aidea.typography.body.copyWith(height: 1.72);

/// Renders the latest accumulated message synchronously. No HTML or network images.
class AideaMarkdownBody extends StatefulWidget {
  const AideaMarkdownBody(this.source, {super.key, this.onLink, this.onQuote, this.canCopyCode});
  final ValueChanged<String>? onQuote;
  final String source;
  final ValueChanged<String>? onLink;
  final bool Function()? canCopyCode;

  /// The height of one plain reply line, including the CJK fallback font.
  static double lineHeightOf(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: '文', style: DefaultTextStyle.of(context).style.merge(_bodyStyle(context))),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final height = painter.height.ceilToDouble();
    painter.dispose();
    return height;
  }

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
    final body = _bodyStyle(context);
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
        return AideaCodeBlock(
          code.textContent.replaceFirst(RegExp(r'\n$'), ''),
          code.attributes['class']?.replaceFirst('language-', '') ?? 'text',
          canCopy: widget.canCopyCode,
        );
      case 'table':
        final rows = _tableCells(node);
        return AideaDataTable(
          data: AideaTableData([
            for (final row in rows) [for (final cell in row) cell.textContent],
          ]),
          cellSpan: (row, column) => _span(rows[row][column]),
          alignments: [
            for (final cell in rows.first)
              switch (cell.attributes['style'] ?? cell.attributes['align']) {
                'text-align: right;' || 'right' => TextAlign.right,
                'text-align: center;' || 'center' => TextAlign.center,
                _ => TextAlign.start,
              },
          ],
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

List<List<md.Element>> _tableCells(md.Element table) => [
  for (final group in table.children!.whereType<md.Element>())
    for (final row in group.children!.whereType<md.Element>()) row.children!.whereType<md.Element>().toList(),
];

/// The same cell model drives alignment in chat, artifact exports and charts.
class AideaTableData {
  AideaTableData(List<List<String>> rows, {this.title})
    : rows = List.unmodifiable(rows.map(List<String>.unmodifiable));

  final List<List<String>> rows;
  final String? title;
  List<String> get headers => rows.first;

  static final _numeric = RegExp(
    r'^([¥￥$€£]?)\s*([+−-]?(?:\d{1,3}(?:,\d{3})+|\d+|(?=\.\d))(?:\.\d+)?(?:[eE][+-]?\d+)?)\s*([%％a-zA-Z\u4e00-\u9fff°]*)$',
  );

  static (double, String)? _number(String cell) {
    final match = _numeric.firstMatch(cell.trim());
    if (match == null) return null;
    final value = double.tryParse(match[2]!.replaceAll(',', '').replaceAll('−', '-'));
    if (value == null || !value.isFinite) return null;
    return (value, '${match[1]}${match[3]}'.replaceAll('％', '%').replaceAll('￥', '¥'));
  }

  late final Map<int, List<double>> metrics = Map.unmodifiable({
    for (var i = 0; i < headers.length; i++)
      if (_metric(i) case final values?) i: List<double>.unmodifiable(values),
  });

  List<double>? _metric(int column) {
    String? unit;
    final values = <double>[];
    for (final row in rows.skip(1)) {
      final number = _number(row[column]);
      if (number == null || (unit != null && number.$2 != unit)) return null;
      unit = number.$2;
      values.add(number.$1);
    }
    return values.isEmpty ? null : values;
  }

  static AideaTableData? fromMarkdown(String source) {
    final nodes = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored, encodeHtml: false).parse(source);
    // Only an optional leading H1 followed by a single table is a dataset.
    final table = switch (nodes) {
      [md.Element table] when table.tag == 'table' => table,
      [md.Element heading, md.Element table] when heading.tag == 'h1' && table.tag == 'table' => table,
      _ => null,
    };
    if (table == null) return null;
    final rows = _tableCells(table);
    if (rows.length < 2 || rows.first.length < 2) return null;
    return AideaTableData([
      for (final row in rows) [for (final cell in row) cell.textContent],
    ], title: nodes.length == 2 ? nodes.first.textContent : null);
  }

  String toCsv() {
    String escape(String value) =>
        value.contains(RegExp(r'[",\r\n]')) ? '"${value.replaceAll('"', '""')}"' : value;
    return '${rows.map((r) => r.map(escape).join(',')).join('\r\n')}\r\n';
  }

  String toMarkdown() {
    String escape(String value) => value
        .replaceAllMapped(RegExp(r'[\\|*_`~\[\]<>]'), (m) => '\\${m[0]}')
        .replaceAll(RegExp(r'\r\n?|\n'), '<br>');
    String row(Iterable<String> cells) => '| ${cells.join(' | ')} |';
    final output = [
      row(headers.map(escape)),
      row([for (var i = 0; i < headers.length; i++) metrics.containsKey(i) ? '---:' : '---']),
      for (final values in rows.skip(1)) row(values.map(escape)),
    ].join('\n');
    return '$output\n';
  }
}

class AideaDataTable extends StatelessWidget {
  const AideaDataTable({
    super.key,
    required this.data,
    this.cellSpan,
    this.alignments = const [],
    this.highlightedRows = const {},
    this.highlightLabel,
    this.startRow = 0,
    this.rowCount,
  });

  final AideaTableData data;
  final InlineSpan Function(int row, int column)? cellSpan;
  final List<TextAlign> alignments;
  final Set<int> highlightedRows;
  final String? highlightLabel;
  final int startRow;
  final int? rowCount;

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final border = (c.isDark ? Colors.white : Colors.black).withValues(alpha: c.isDark ? .16 : .10);
    final stripe = c.isDark ? const Color(0x08FFFFFF) : const Color(0x063C3228);
    final rows = data.rows.skip(startRow + 1).take(rowCount ?? data.rows.length);
    final phone = t.touch && MediaQuery.sizeOf(context).shortestSide < 600;
    final fitColumns = phone && data.headers.length <= 4;
    return LayoutBuilder(
      builder: (context, constraints) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: border, width: .5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            primary: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: constraints.hasBoundedWidth ? constraints.maxWidth : 0,
                maxWidth: fitColumns && constraints.hasBoundedWidth ? constraints.maxWidth : double.infinity,
              ),
              child: Table(
                defaultColumnWidth: fitColumns
                    ? const FlexColumnWidth()
                    : const IntrinsicColumnWidth(flex: 1),
                defaultVerticalAlignment: TableCellVerticalAlignment.top,
                border: TableBorder(horizontalInside: BorderSide(color: c.separator, width: .5)),
                children: [
                  for (final (i, row) in [data.headers, ...rows].indexed)
                    TableRow(
                      decoration: BoxDecoration(
                        color: switch (i) {
                          0 => c.isDark ? const Color(0xFF343437) : const Color(0xFFF3F1ED),
                          _ when highlightedRows.contains(i - 1) => c.accent.withValues(alpha: .07),
                          _ when i.isEven => stripe,
                          _ => c.card,
                        },
                      ),
                      children: [
                        for (final (j, cell) in row.indexed)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: _cell(context, cell, i, j, wrap: fitColumns),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, String cell, int row, int column, {bool wrap = false}) {
    final t = context.aidea;
    final text = Text.rich(
      cellSpan?.call(row == 0 ? 0 : row + startRow, column) ?? TextSpan(text: cell),
      softWrap: wrap || column != 0,
      textAlign: data.metrics.containsKey(column)
          ? TextAlign.right
          : column < alignments.length
          ? alignments[column]
          : TextAlign.start,
      style: (row == 0 ? t.typography.caption : t.typography.body).copyWith(
        height: 1.45,
        fontSize: (row == 0 ? 12 : 13) + (t.touch ? 1 : 0),
        fontWeight: row == 0 || column == 0 ? FontWeight.w600 : null,
        fontFeatures: AideaTypography.tabularFigures,
      ),
    );
    final label = highlightLabel;
    if (column != 0 || !highlightedRows.contains(row - 1) || label == null) return text;
    final children = <Widget>[
      text,
      SelectionContainer.disabled(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(color: t.colors.accentTint, borderRadius: BorderRadius.circular(5)),
          child: Text(
            label,
            style: t.typography.caption.copyWith(
              color: t.colors.accentInk,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    ];
    // Fixed-width phone columns must wrap the badge instead of overflowing.
    if (wrap) {
      return Wrap(
        spacing: 6,
        runSpacing: 3,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children,
      );
    }
    // Preserve intrinsic widths for wider, horizontally scrolling tables.
    return Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: children);
  }
}

class AideaCodeBlock extends StatefulWidget {
  const AideaCodeBlock(
    this.source,
    this.language, {
    super.key,
    this.lineNumbers = false,
    this.showCopy = true,
    this.filename,
    this.canCopy,
  });
  final bool lineNumbers, showCopy;
  final String source, language;
  final String? filename;
  final bool Function()? canCopy;
  @override
  State<AideaCodeBlock> createState() => _CodeState();
}

const _codeStringsAndComments = r'''//[^\n]*|#[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|''';
const _codeKeywordsAndNumbers =
    r'\b(?:async|await|import|from|return|const|let|var|final|void|def|class|if|else|for|while|function|func|int|String|true|false|null|print|\d+(?:\.\d+)?)\b';
const _functionCall = r'|(\b[A-Za-z_]\w*)(?=[ \t]*\()';
final _markdownTokens = RegExp(_codeStringsAndComments + _codeKeywordsAndNumbers);
final _sourceTokens = RegExp(
  _markdownTokens.pattern +
      r'|\b(?:in|elif|with|as|not|and|or|None|True|False|try|except|raise|continue|break|lambda|pass)\b' +
      _functionCall,
);
const _pythonDocStrings =
    r'"""[\s\S]*?(?:"""|$)|'
    r"'{3}[\s\S]*?(?:'{3}|$)|";
final _pythonTokens = RegExp(
  '$_pythonDocStrings$_codeStringsAndComments'
  r'\b(?:import|from|def|return|for|in|if|elif|else|with|as|not|and|or|None|True|False|try|except|raise|continue|break|lambda|while|class|pass|const|let|function|await|async|\d+(?:\.\d+)?)\b'
  '$_functionCall',
);

/// Source and confirmation previews share the Python palette and preserve the raw text.
TextSpan aideaPythonCodeSpan(BuildContext context, String source) =>
    _highlightCode(context, source, tokens: _pythonTokens, sourcePreview: true);

TextSpan _highlightCode(
  BuildContext context,
  String source, {
  required RegExp tokens,
  required bool sourcePreview,
}) {
  final c = context.colors;
  final spans = <TextSpan>[];
  var end = 0;
  for (final match in tokens.allMatches(source)) {
    if (match.start > end) {
      spans.add(TextSpan(text: source.substring(end, match.start)));
    }
    final token = match[0]!;
    final comment = token.startsWith('/') || token.startsWith('#');
    final color = switch (token[0]) {
      '/' || '#' => sourcePreview ? c.labelTertiary : c.labelSecondary,
      '"' || "'" => c.isDark ? const Color(0xFFFF8A70) : const Color(0xFFB8401B),
      _ when double.tryParse(token) != null =>
        c.isDark ? const Color(0xFFD9C97C) : (sourcePreview ? const Color(0xFF1C5FCF) : c.blue),
      _ when sourcePreview && match[1] != null =>
        c.isDark ? const Color(0xFF6BD1C6) : const Color(0xFF2F7D86),
      _ => c.isDark ? const Color(0xFFFF7AB2) : (sourcePreview ? const Color(0xFFAD3DA4) : c.purple),
    };
    spans.add(
      TextSpan(
        text: token,
        style: TextStyle(color: color, fontStyle: sourcePreview && comment ? FontStyle.italic : null),
      ),
    );
    end = match.end;
  }
  if (end < source.length) spans.add(TextSpan(text: source.substring(end)));
  return TextSpan(children: spans);
}

class _CodeState extends State<AideaCodeBlock> {
  Timer? reset;
  String label = '复制';

  @override
  void dispose() {
    reset?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(AideaCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      reset?.cancel();
      label = '复制';
    }
  }

  Future<void> copy() async {
    if (!mounted || widget.canCopy?.call() == false) return;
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
    final lineCount = '\n'.allMatches(widget.source).length + 1;
    final sourcePreview = widget.filename != null;
    final codeStyle = sourcePreview
        ? t.typography.mono.copyWith(fontSize: 12, height: 1.7)
        : t.typography.mono;
    final highlighted = sourcePreview && widget.language == 'Python'
        ? aideaPythonCodeSpan(context, widget.source)
        : _highlightCode(
            context,
            widget.source,
            tokens: sourcePreview ? _sourceTokens : _markdownTokens,
            sourcePreview: sourcePreview,
          );
    return Container(
      clipBehavior: widget.filename == null ? Clip.none : Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.code,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: .5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            color: widget.filename == null ? null : c.page,
            padding: widget.filename == null
                ? const EdgeInsets.fromLTRB(14, 6, 6, 6)
                : const EdgeInsets.fromLTRB(16, 8, 10, 8),
            child: Row(
              children: [
                if (widget.filename case final filename?) ...[
                  Icon(LucideIcons.code, size: t.metrics.smallIcon),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      filename,
                      style: t.typography.mono.copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${widget.language} · $lineCount 行', style: t.typography.caption),
                  if (widget.showCopy)
                    AideaIconButton(
                      label == '已复制' ? LucideIcons.check : LucideIcons.copy,
                      tooltip: label == '复制' ? '复制代码' : label,
                      onPressed: copy,
                    ),
                ] else ...[
                  Expanded(
                    child: Text(
                      widget.language,
                      style: t.typography.caption,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.showCopy)
                    AideaButton(
                      label,
                      leading: Icon(label == '已复制' ? LucideIcons.check : LucideIcons.copy),
                      role: AideaButtonRole.text,
                      size: AideaSize.small,
                      onPressed: copy,
                    ),
                ],
              ],
            ),
          ),
          Divider(height: .5, color: c.hairline),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.lineNumbers)
                  SelectionContainer.disabled(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: Text(
                        List.generate(lineCount, (i) => '${i + 1}').join('\n'),
                        textAlign: TextAlign.right,
                        style: codeStyle.copyWith(color: c.labelTertiary),
                      ),
                    ),
                  ),
                Text.rich(highlighted, style: codeStyle),
              ],
            ),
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
