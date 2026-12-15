part of 'desktop.dart';

class _Preview {
  const _Preview.file(this.path, [this.version]) : answer = null;
  _Preview.answer(Message message)
    : path = 'AIdea.md',
      answer = message.text,
      version = null;
  final String path;
  final String? answer;
  final ArtifactVersion? version;
}

Future<void> exportMarkdown(BuildContext context, String name, String body) =>
    _exportText(context, p.setExtension(name, '.md'), body);

// The native save panel writes UTF-8 to the selected filename, including
// extensions other than .md. Keep the existing channel contract.
Future<void> _exportText(BuildContext context, String name, String body) =>
    guard(context, () async {
      await MacSecretStore.channel.invokeMethod<bool>('exportMarkdown', {
        'name': p.basename(name),
        'body': body,
      });
    });

const _sourceLanguages = {
  '.py': 'Python',
  '.dart': 'Dart',
  '.swift': 'Swift',
  '.go': 'Go',
  '.rs': 'Rust',
  '.js': 'JavaScript',
  '.jsx': 'JSX',
  '.ts': 'TypeScript',
  '.tsx': 'TSX',
  '.sh': 'Shell',
  '.bash': 'Bash',
  '.zsh': 'Zsh',
  '.json': 'JSON',
  '.yaml': 'YAML',
  '.yml': 'YAML',
  '.toml': 'TOML',
  '.sql': 'SQL',
  '.html': 'HTML',
  '.xml': 'XML',
  '.css': 'CSS',
  '.java': 'Java',
  '.kt': 'Kotlin',
  '.c': 'C',
  '.h': 'C',
  '.cpp': 'C++',
  '.hpp': 'C++',
  '.rb': 'Ruby',
  '.php': 'PHP',
};

String? _sourceLanguage(String path) =>
    _sourceLanguages[p.extension(path).toLowerCase()];

bool _isMarkdown(String path) =>
    const {'.md', '.markdown'}.contains(p.extension(path).toLowerCase());

AideaTableData? parseArtifactTable(String path, String body) {
  final extension = p.extension(path).toLowerCase();
  if (_isMarkdown(path)) {
    return body.contains('|') ? AideaTableData.fromMarkdown(body) : null;
  }
  if (extension != '.csv') return null;

  final rows = <List<String>>[];
  var row = <String>[];
  var cell = StringBuffer();
  var quoted = false;
  var closedQuote = false;
  void endCell() {
    row.add(cell.toString());
    cell = StringBuffer();
    closedQuote = false;
  }

  // Preserve literal quotes, newlines, and leading zeros in CSV previews.
  for (var i = body.startsWith('\uFEFF') ? 1 : 0; i < body.length; i++) {
    final char = body[i];
    if (quoted) {
      if (char != '"') {
        cell.write(char);
      } else if (i + 1 < body.length && body[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
        closedQuote = true;
      }
    } else if (char == ',') {
      endCell();
    } else if (char == '\r' || char == '\n') {
      endCell();
      rows.add(row);
      row = [];
      if (char == '\r' && i + 1 < body.length && body[i + 1] == '\n') i++;
    } else if (closedQuote) {
      return null;
    } else if (char == '"') {
      if (cell.isNotEmpty) return null;
      quoted = true;
    } else {
      cell.write(char);
    }
  }
  if (quoted) return null;
  if (row.isNotEmpty || cell.isNotEmpty || closedQuote) {
    endCell();
    rows.add(row);
  }
  if (rows.length < 2 ||
      rows.first.length < 2 ||
      rows.any((row) => row.length != rows.first.length)) {
    return null;
  }
  return AideaTableData(rows);
}

class _FileCard extends StatelessWidget {
  const _FileCard(
    this.target, {
    required this.index,
    required this.selected,
    required this.onPressed,
  });
  final _Preview target;
  final int index;
  final bool selected;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final text = target.version?.body;
    final language = _sourceLanguage(target.path);
    final table = text == null ? null : parseArtifactTable(target.path, text);
    final markdown = _isMarkdown(target.path);
    final series =
        text != null && markdown && (table == null || _isTimeSeries(table))
        ? ReportSeries.parse(text)
        : null;
    final title = text == null || !markdown
        ? null
        : RegExp(r'^# +(.+)$', multiLine: true).firstMatch(text)?[1];
    return AideaArtifactCard(
      title: title ?? p.basename(target.path),
      kind: [
        if (language != null)
          '代码'
        else if (table != null && series == null)
          '数据表'
        else if (index < 0)
          '文件'
        else
          '文档',
        if (index >= 0) 'v${index + 1}',
      ].join(' · '),
      updated: index > 0,
      selected: selected && AideaAppShell.inspectorOpenOf(context),
      subtitle: series == null
          ? target.path
          : '${series.name} · ${series.points.length} 项 · 1 张图表',
      onPressed: onPressed,
      preview:
          series?.chart(mini: true) ??
          (table != null && table.metrics.isNotEmpty
              ? _TableThumbnail(table)
              : language != null && text != null
              ? ColoredBox(
                  color: context.colors.code,
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: Text(
                      const LineSplitter().convert(text).take(6).join('\n'),
                      maxLines: 6,
                      overflow: TextOverflow.clip,
                      softWrap: false,
                      style: context.type.mono.copyWith(
                        fontSize: 6.5,
                        height: 1.45,
                      ),
                    ),
                  ),
                )
              : null) ??
          ColoredBox(
            color: context.colors.bgSecondary,
            child: Center(
              child: Icon(
                language != null
                    ? LucideIcons.code
                    : table != null
                    ? LucideIcons.table
                    : LucideIcons.fileText,
                color: context.colors.accent,
                size: 30,
              ),
            ),
          ),
    );
  }
}

bool _lowerBetterMetric(String title) => RegExp(
  r'价格|重量|成本|延迟|耗时|price|cost|weight|latency|duration',
  caseSensitive: false,
).hasMatch(title);

int? _defaultMetric(AideaTableData table) =>
    table.metrics.keys
        .where(
          (i) => RegExp(
            r'续航|battery',
            caseSensitive: false,
          ).hasMatch(table.headers[i]),
        )
        .firstOrNull ??
    table.metrics.keys.firstOrNull;

class _TableThumbnail extends StatelessWidget {
  const _TableThumbnail(this.table);
  final AideaTableData table;
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final metric = _defaultMetric(table)!;
    final values = table.metrics[metric]!.take(5).toList();
    final max = values.map((value) => value.abs()).reduce(math.max);
    final best = values.reduce(
      _lowerBetterMetric(table.headers[metric]) ? math.min : math.max,
    );
    return ColoredBox(
      color: colors.page,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 3,
          children: [
            for (final value in values)
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: max == 0 ? 0 : value.abs() / max,
                child: Container(
                  height: 5,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    color: value == best
                        ? colors.accent
                        : colors.blue.withValues(alpha: .55),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A short Markdown table with a category column and one numeric series.
/// Reject partial rows and mixed units instead of silently graphing a subset.
class ReportSeries {
  ReportSeries(this.name, this.points, this.unit);
  final String name, unit;
  final List<(String, double)> points;

  static ReportSeries? parse(String body) {
    if (!body.contains('|')) return null;
    final lines = const LineSplitter().convert(body);
    List<String> cells(String line) => line
        .trim()
        .replaceAll(RegExp(r'^\||\|$'), '')
        .split('|')
        .map((s) => s.trim())
        .toList();
    bool fenced = false;
    for (var i = 1; i < lines.length - 2; i++) {
      if (RegExp(r'^\s*(```|~~~)').hasMatch(lines[i - 1])) fenced = !fenced;
      if (fenced || !lines[i].contains('|')) continue;
      final divider = cells(lines[i]);
      if (divider.length != 2 ||
          !divider.every((s) => RegExp(r'^:?-{2,}:?$').hasMatch(s))) {
        continue;
      }
      final header = cells(lines[i - 1]);
      if (header.length != 2 || header.last.isEmpty) continue;
      final points = <(String, double)>[];
      String? unit;
      for (var j = i + 1; j < lines.length && lines[j].contains('|'); j++) {
        final row = cells(lines[j]);
        if (row.length != 2 || row.first.isEmpty || points.length >= 14) {
          return null;
        }
        final match = RegExp(
          r'^([+-]?\d+(?:\.\d+)?)\s*(%?)$',
        ).firstMatch(row[1]);
        if (match == null) return null;
        unit ??= match[2];
        final value = double.tryParse(match[1]!);
        if (value == null ||
            !value.isFinite ||
            value.abs() > 1e100 ||
            unit != match[2]) {
          return null;
        }
        points.add((row.first, value));
      }
      if (points.length >= 2) return ReportSeries(header.last, points, unit!);
    }
    return null;
  }

  static final _number = NumberFormat('0.####');
  static final _percent = NumberFormat('0.00##');
  String format(double value) {
    final number = value != 0 && value.abs() < .0001
        ? value.toStringAsExponential(2)
        : (unit == '%' ? _percent : _number).format(value);
    return '$number$unit';
  }

  Widget chart({bool mini = false}) {
    final values = points.map((p) => p.$2).toList()..sort();
    final min = values.first, max = values.last;
    // Align guides to decimal steps without rounding the actual samples.
    final span = max - min;
    if (span < double.minPositive * 100) {
      return AideaLineChart(
        points: points,
        label: name,
        mini: mini,
        formatValue: format,
        ticks: [min],
      );
    }
    final magnitude = math
        .pow(10, (math.log(span / 2) / math.ln10).floor())
        .toDouble();
    final step = [5, 4, 2, 1]
        .map((n) => n * magnitude)
        .firstWhere((v) => v <= span / 2 * (1 + 1e-9), orElse: () => span / 2);
    final first = (min / step).round();
    final last = (max / step).round();
    return AideaLineChart(
      points: points,
      label: name,
      mini: mini,
      formatValue: format,
      ticks: [for (var i = first; i <= last; i++) i * step],
      minimum: (first - .5) * step,
      maximum: (last + .5) * step,
    );
  }

  Widget summary(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: gap,
    children: [
      Row(
        spacing: 8,
        children: [
          for (final point in [points.first, points.last])
            Expanded(
              child: AideaKpiCard(
                label: point.$1,
                value: format(point.$2),
                highlighted: point == points.last,
              ),
            ),
        ],
      ),
      Text(name, style: context.type.heading),
      chart(),
    ],
  );
}

bool _isTimeSeries(AideaTableData table) => {
  '日期',
  '时间',
  '周次',
  '月份',
  'date',
  'time',
}.contains(table.headers.first.toLowerCase());

class _ArtifactDataset extends StatefulWidget {
  const _ArtifactDataset(this.table, {this.title, super.key});
  final AideaTableData table;
  final String? title;
  @override
  State<_ArtifactDataset> createState() => _ArtifactDatasetState();
}

class _ArtifactDatasetState extends State<_ArtifactDataset> {
  static const _pageSize = 30;
  bool chart = false;
  int page = 0;
  late int? metric = _defaultMetric(widget.table);

  @override
  Widget build(BuildContext context) {
    final table = widget.table;
    final values = table.metrics[metric];
    final category = table.headers.indexed
        .where((item) => !table.metrics.containsKey(item.$1))
        .firstOrNull
        ?.$1;
    final lowerBetter =
        metric != null && _lowerBetterMetric(table.headers[metric!]);
    final best = values?.reduce(lowerBetter ? math.min : math.max);
    final min = values?.fold(0.0, math.min) ?? 0;
    final max = values?.fold(0.0, math.max) ?? 0;
    // Normalize before subtracting to avoid overflowing near double.maxFinite.
    final magnitude = math.max(min.abs(), max);
    final denominator = magnitude == 0 ? 1.0 : magnitude;
    final left = min / denominator;
    final span = max / denominator - left;
    double position(double value) =>
        span == 0 ? 0 : (value / denominator - left) / span;
    final visible = table.rows
        .skip(1 + page * _pageSize)
        .take(_pageSize)
        .toList();
    final first = page * _pageSize;
    final winners = {
      if (values != null)
        for (var i = 0; i < visible.length; i++)
          if (values[first + i] == best) i,
    };
    final tone = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (widget.title case final title?)
          Text(title, style: context.type.title),
        if (values != null)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AideaSegmentedControl<bool>(
                items: const {false: '表格', true: '图表'},
                value: chart,
                onChanged: (value) => setState(() => chart = value),
                style: AideaSegmentStyle.flat,
              ),
              if (chart)
                for (final column in table.metrics.keys)
                  AideaChip(
                    table.headers[column].isEmpty
                        ? '第 ${column + 1} 列'
                        : table.headers[column],
                    selected: metric == column,
                    onPressed: () => setState(() => metric = column),
                  ),
            ],
          ),
        if (chart && values != null)
          DecoratedBox(
            decoration: BoxDecoration(
              color: tone.bgSecondary,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: tone.hairline, width: .5),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
              child: Column(
                spacing: 10,
                children: [
                  for (final (i, row) in visible.indexed)
                    _DatasetBar(
                      category == null ? '第 ${first + i + 1} 项' : row[category],
                      row[metric!],
                      position(values[first + i]),
                      zero: position(0),
                      best: winners.contains(i),
                    ),
                  if (visible.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        lowerBetter ? '暖橙色 · 指标最低' : '暖橙色 · 指标最高',
                        style: context.type.caption,
                      ),
                    ),
                ],
              ),
            ),
          )
        else
          AideaQuoteSelection(
            child: AideaDataTable(
              data: table,
              startRow: first,
              rowCount: _pageSize,
              highlightedRows: winners,
            ),
          ),
        if (table.rows.length - 1 > _pageSize)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AideaIconButton(
                LucideIcons.chevronLeft,
                tooltip: '上一页',
                onPressed: page == 0 ? null : () => setState(() => page--),
              ),
              Text(
                '${page + 1} / ${((table.rows.length - 1) / _pageSize).ceil()}',
                style: context.type.caption,
              ),
              AideaIconButton(
                LucideIcons.chevronRight,
                tooltip: '下一页',
                onPressed: first + _pageSize >= table.rows.length - 1
                    ? null
                    : () => setState(() => page++),
              ),
            ],
          ),
      ],
    );
  }
}

class _DatasetBar extends StatelessWidget {
  const _DatasetBar(
    this.label,
    this.value,
    this.position, {
    required this.zero,
    required this.best,
  });
  final String label, value;
  final double position, zero;
  final bool best;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final style = context.type.caption.copyWith(
      color: best ? c.accentInk : c.labelSecondary,
      fontWeight: best ? FontWeight.w700 : FontWeight.w500,
      fontFeatures: AideaTypography.tabularFigures,
    );
    return Row(
      spacing: 8,
      children: [
        Expanded(
          flex: 3,
          child: Tooltip(
            message: label,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ),
        Expanded(
          flex: 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: SizedBox(
              height: 14,
              child: ColoredBox(
                color: c.fillSecondary,
                child: LayoutBuilder(
                  builder: (context, box) => Stack(
                    fit: StackFit.expand,
                    children: [
                      if (zero > 0 && zero < 1)
                        Positioned(
                          left: zero * box.maxWidth,
                          top: 0,
                          bottom: 0,
                          width: .5,
                          child: ColoredBox(color: c.labelTertiary),
                        ),
                      Positioned(
                        left: math.min(position, zero) * box.maxWidth,
                        width: (position - zero).abs() * box.maxWidth,
                        top: 0,
                        bottom: 0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: best
                                ? c.accent
                                : c.blue.withValues(alpha: .62),
                            borderRadius: BorderRadius.circular(7),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          flex: 2,
          child: Tooltip(
            message: value,
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ),
      ],
    );
  }
}

typedef _Disk = ({String? body, String? hash});

class _ArtifactPreview extends StatefulWidget {
  const _ArtifactPreview(
    this.root,
    this.target,
    this.conversation,
    this.select,
    this.onQuote,
    this.close, {
    super.key,
  });
  final String root;
  final _Preview target;
  final Conversation conversation;
  final ValueChanged<_Preview?> select;
  final ValueChanged<String> onQuote;
  final VoidCallback close;
  @override
  State<_ArtifactPreview> createState() => _ArtifactPreviewState();
}

class _ArtifactPreviewState extends State<_ArtifactPreview> {
  String get path => widget.target.path;
  String resolve() {
    if (!p.isRelative(path)) throw StateError('仅支持工作区内文件');
    final file = File(p.join(widget.root, path)).resolveSymbolicLinksSync();
    if (!p.isWithin(widget.root, file) ||
        FileSystemEntity.typeSync(file) != FileSystemEntityType.file) {
      throw StateError('文件不存在或不在工作区内');
    }
    return file;
  }

  late Future<_Disk> disk = read();

  @override
  void didUpdateWidget(_ArtifactPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    // History is immutable. Revalidate the live file on every return to 当前.
    if (oldWidget.target.version != null && widget.target.version == null) {
      disk = read();
    }
  }

  Future<_Disk> read() async {
    if (widget.target.answer case final body?) return (body: body, hash: null);
    final bytes = await File(
      resolve(),
    ).openRead(0, previewLimit + 1).expand((chunk) => chunk).toList();
    if (bytes.length > previewLimit) return (body: null, hash: null);
    final hash = sha256.convert(bytes).toString();
    if (!bytes.contains(0)) {
      try {
        return (body: utf8.decode(bytes), hash: hash);
      } on FormatException {
        // Non-UTF8 files still have a verifiable disk version.
      }
    }
    return (body: null, hash: hash);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: FutureBuilder<_Disk>(
        future: disk,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: AideaProgressRing());
          }
          final file = widget.target.answer == null;
          final data = snapshot.data;
          final c = widget.conversation;
          final artifact = file ? c.artifacts[path] : null;
          final history = file ? c.versions(path) : const <ArtifactVersion>[];
          final versions = {
            for (final (i, v) in history.indexed) 'v${i + 1}': v,
          };
          final match =
              history.lastOrNull?.hash == data?.hash && history.isNotEmpty;
          final diskLabel = match ? versions.keys.last : '当前';
          final target = widget.target.version;
          final initial = versions.entries
              .where(
                (e) =>
                    e.value.sequence == target?.sequence &&
                    e.value.runId == target?.runId,
              )
              .firstOrNull
              ?.key;
          final label = initial ?? diskLabel;
          final version = initial == null ? null : versions[initial];
          final body = version?.body ?? data?.body;
          final hash = version?.hash ?? artifact?.summary;
          final changed =
              hash != null && hash.length == 64 && data?.hash != null
              ? hash != data?.hash
              : null;
          final status = switch (changed) {
            _ when !file => '对话回复',
            _ when snapshot.hasError && version == null => '无法打开文件，请检查路径与权限',
            _ when version != null && !match && snapshot.hasError =>
              '历史版本 · 无法访问磁盘文件',
            true when version != null => '历史版本 · 与当前磁盘内容不同',
            true when body != null && body.trim().isNotEmpty =>
              '文件已在磁盘上更改，以下为当前内容',
            true => '文件已在磁盘上更改',
            false => '磁盘内容与记录版本一致',
            _ when version != null => '历史版本 · 未核对磁盘文件',
            _ => '当前磁盘文件 · 未核对版本',
          };
          final markdown = _isMarkdown(path);
          final language = _sourceLanguage(path);
          final table = body == null ? null : parseArtifactTable(path, body);
          final series =
              body != null &&
                  markdown &&
                  (table == null || _isTimeSeries(table))
              ? ReportSeries.parse(body)
              : null;
          final dataset = series == null ? table : null;
          final heading = !markdown || body == null
              ? null
              : RegExp(r'^# +([^\r\n]+)\r?\n').firstMatch(body);
          final copyLabel = dataset != null || markdown ? '复制为 Markdown' : '复制';
          final copied = dataset != null || markdown ? '已复制 Markdown' : '已复制';
          final title = heading?[1] ?? (file ? p.basename(path) : '回复预览');
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: gap,
            children: [
              AideaArtifactHeader(
                title: title,
                subtitle: file ? '$label · $status' : status,
                versions: [...versions.keys, if (!match && file) diskLabel],
                version: label,
                onVersionChanged: (v) =>
                    widget.select(_Preview.file(path, versions[v])),
                copyTooltip: copyLabel,
                onCopyMarkdown: body == null
                    ? null
                    : () => guard(context, () async {
                        await Clipboard.setData(
                          ClipboardData(
                            text: markdown
                                ? body
                                : dataset?.toMarkdown() ?? body,
                          ),
                        );
                        if (context.mounted) {
                          AideaHudOverlay.of(context).show(copied);
                        }
                      }),
                exportFormats: dataset == null
                    ? const {}
                    : {
                        'CSV': () => _exportText(
                          context,
                          p.setExtension(path, '.csv'),
                          markdown ? dataset.toCsv() : body!,
                        ),
                        'Markdown': () => exportMarkdown(
                          context,
                          path,
                          markdown ? body! : dataset.toMarkdown(),
                        ),
                      },
                onExport: body == null || dataset != null
                    ? null
                    : () => markdown
                          ? exportMarkdown(context, path, body)
                          : _exportText(context, path, body),
                onClose: widget.close,
              ),
              Expanded(
                child: ListView(
                  primary: false,
                  padding: const EdgeInsets.only(bottom: 20),
                  children: [
                    AideaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: gap,
                        children: [
                          if (heading != null && dataset == null)
                            Text(title, style: context.type.title),
                          if (series != null) series.summary(context),
                          if (dataset != null)
                            _ArtifactDataset(
                              dataset,
                              key: ValueKey((path, label, body)),
                              title: heading?[1],
                            )
                          else if (body == null)
                            Text(
                              snapshot.hasError
                                  ? '无法打开文件，请检查路径与权限'
                                  : '仅预览 256 KB 以内的 UTF-8 文本',
                            )
                          else if (body.isEmpty)
                            const Text('空文件')
                          else if (markdown)
                            AideaMarkdownBody(
                              heading == null
                                  ? body
                                  : body.substring(heading.end).trimLeft(),
                              onQuote: widget.onQuote,
                            )
                          else
                            AideaQuoteSelection(
                              onQuote: widget.onQuote,
                              child: language == null
                                  ? Text(body, style: context.type.mono)
                                  : AideaCodeBlock(
                                      body,
                                      language,
                                      lineNumbers: true,
                                      showCopy: false,
                                    ),
                            ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        AideaIconButton(
                          LucideIcons.chevronLeft,
                          tooltip: '返回任务详情',
                          onPressed: () => widget.select(null),
                        ),
                        Expanded(
                          child: Text('任务详情', style: context.type.caption),
                        ),
                        if (file)
                          AideaIconButton(
                            LucideIcons.folderOpen,
                            tooltip: '在访达中显示',
                            onPressed: () => guard(
                              context,
                              () => MacSecretStore.channel.invokeMethod<void>(
                                'reveal',
                                resolve(),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (file)
                      SelectableText(
                        [path, if (hash != null) '记录版本 · $hash'].join('\n'),
                        style: context.type.caption,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
