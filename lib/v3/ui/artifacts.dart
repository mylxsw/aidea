part of 'desktop.dart';

class _Preview {
  _Preview.file(this.path, [this.version]) : reply = null;
  _Preview.answer(AgentSession session, String runId)
    : path = 'AIdea.md',
      reply = (
        session: session,
        workspace: session.workspace.path,
        runId: runId,
      ),
      version = null;
  final String path;
  final ({AgentSession session, String workspace, String runId})? reply;

  String? replyBody(AgentSession session, String workspace) {
    final scope = reply;
    if (scope == null ||
        scope.session != session ||
        scope.workspace != workspace ||
        scope.workspace != session.workspace.path) {
      return null;
    }
    return session.conversation.replyBody(scope.runId);
  }

  VisibleReply? readReply(AgentSession session, String workspace) {
    final scope = reply;
    if (scope == null ||
        scope.session != session ||
        scope.workspace != workspace) {
      return null;
    }
    return session.readVisibleReply(workspace, scope.runId);
  }

  bool canCopyReplyCode(
    AgentSession session,
    String workspace,
    VisibleReply? displayed,
  ) {
    if (displayed == null) return false;
    try {
      return readReply(session, workspace) == displayed;
    } on StateError {
      return false;
    } on FileSystemException catch (error) {
      debugPrint('Could not verify the reply for code copy: $error');
      return false;
    } on FormatException catch (error) {
      debugPrint('Could not verify the reply for code copy: $error');
      return false;
    }
  }

  final ArtifactVersion? version;
  int diskRefresh = 0;
  _DatasetView datasetView = (chart: false, page: 0, metric: null);
  (ArtifactVersion?, String?)? _displayedRevision;

  void syncDisplayedRevision(ArtifactVersion? version, String? diskHash) {
    final revision = (version, version == null ? diskHash : null);
    if (revision != _displayedRevision) {
      _displayedRevision = revision;
      datasetView = (chart: false, page: 0, metric: null);
    }
  }

  _Preview reselect(_Preview next) {
    if (path != next.path || reply != next.reply) return next;
    if (version == next.version) {
      if (reply == null) diskRefresh++;
      return this;
    }
    // Keep the view until the next target's actual revision has been checked.
    next._displayedRevision = _displayedRevision;
    next.datasetView = datasetView;
    return next;
  }

  _Preview selectVersion(ArtifactVersion? version) =>
      reselect(_Preview.file(path, version));
}

Future<void> exportMarkdown(BuildContext context, String name, String body) =>
    _exportText(context, p.setExtension(name, '.md'), body);

// The native save panel writes UTF-8 to the selected filename, including
// extensions other than .md. Keep the existing channel contract.
Future<void> _exportText(BuildContext context, String name, String body) =>
    guard(context, () async {
      if (Platform.isIOS) {
        final completed = await MacSecretStore.channel.invokeMethod<bool>(
          'exportMarkdown',
          {'name': p.basename(name), 'body': body},
        );
        if (completed == true && context.mounted) {
          notify(context, '已导出', warning: false);
        }
        return;
      }
      if (context.aidea.touch) {
        // Mobile runners have no native save panel. Never write to a guessed
        // public path or put user content on the clipboard without consent.
        final copy = await modal<bool>(
          context,
          SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: gap,
              children: [
                Text(
                  p.basename(name),
                  style: context.type.heading,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const Text('暂不支持保存到文件，可复制内容后粘贴到其他应用。'),
                Wrap(
                  spacing: gap,
                  children: [
                    AideaButton(
                      '取消',
                      onPressed: () => Navigator.pop(context, false),
                    ),
                    AideaButton(
                      '复制内容',
                      role: AideaButtonRole.primary,
                      onPressed: () => Navigator.pop(context, true),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
        if (copy != true || !context.mounted) return;
        await Clipboard.setData(ClipboardData(text: body));
        if (context.mounted) AideaHudOverlay.of(context).show('已复制');
        return;
      }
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
  r'参考价|价格|重量|成本|延迟|耗时|price|cost|weight|latency|duration',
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

final _bareMetricValue = RegExp(r'^([+−-]?[\d,]+)(\.\d+)?([eE][+-]?\d+)?$');
final _thousands = RegExp(r'\B(?=(\d{3})+$)');

String _chartMetricValue(String header, String value) {
  final title = header.replaceAll('（', '(').replaceAll('）', ')').toLowerCase();
  final yuan = title == '参考价' || RegExp(r'[¥￥]|人民币|\bcny\b').hasMatch(title);
  final raw = value.trim();
  final number = _bareMetricValue.firstMatch(
    yuan ? raw.replaceFirst(RegExp(r'^[¥￥]\s*'), '') : raw,
  );
  if (number == null) return value;
  if (yuan) {
    final whole = number[1]!.replaceAll(',', '').replaceAll(_thousands, ',');
    return '¥$whole${number[2] ?? ''}${number[3] ?? ''}';
  }
  if (title.contains('分钟') || title.contains('(min)')) return '$raw 分钟';
  if (title.contains('小时') ||
      title.contains('(h)') ||
      title == '续航' ||
      title == 'battery') {
    return '$raw 小时';
  }
  if (title.contains('公斤') || title.contains('千克') || title.contains('(kg)')) {
    return '$raw kg';
  }
  return value;
}

class _DatasetMetric {
  _DatasetMetric(this.values, {required this.lowerBetter});

  final List<double> values;
  final bool lowerBetter;

  late final double best = values.reduce(lowerBetter ? math.min : math.max);
  late final List<int> order = List.generate(values.length, (i) => i)
    ..sort((a, b) {
      if (values[a] == values[b]) return a.compareTo(b);
      return lowerBetter
          ? values[a].compareTo(values[b])
          : values[b].compareTo(values[a]);
    });
}

class _TableThumbnail extends StatelessWidget {
  const _TableThumbnail(this.table);
  final AideaTableData table;
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final metric = _defaultMetric(table)!;
    final series = _DatasetMetric(
      table.metrics[metric]!,
      lowerBetter: _lowerBetterMetric(table.headers[metric]),
    );
    final max = series.values.map((value) => value.abs()).reduce(math.max);
    return ColoredBox(
      color: colors.page,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            for (final value
                in series.order.take(5).map((i) => series.values[i]))
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: math.max(.12, max == 0 ? 0.0 : value.abs() / max),
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: value == series.best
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

typedef _DatasetView = ({bool chart, int page, int? metric});

class _ArtifactDataset extends StatelessWidget {
  const _ArtifactDataset(
    this.table, {
    this.title,
    required this.view,
    required this.onChanged,
    required this.onQuote,
  });

  final AideaTableData table;
  final String? title;
  final _DatasetView view;
  final ValueChanged<_DatasetView> onChanged;
  final ValueChanged<String> onQuote;
  static const _pageSize = 30;

  @override
  Widget build(BuildContext context) {
    final (chart: chart, page: requestedPage, metric: selectedMetric) = view;
    final defaultMetric = _defaultMetric(table);
    final metricOrder = [
      ?defaultMetric,
      for (final column in table.metrics.keys)
        if (column != defaultMetric) column,
    ];
    final metric = table.metrics.containsKey(selectedMetric)
        ? selectedMetric
        : defaultMetric;
    final values = table.metrics[metric];
    final category = table.headers.indexed
        .where((item) => !table.metrics.containsKey(item.$1))
        .firstOrNull
        ?.$1;
    final series = values == null
        ? null
        : _DatasetMetric(
            values,
            lowerBetter: _lowerBetterMetric(table.headers[metric!]),
          );
    final best = series?.best;
    final min = values?.fold(0.0, math.min) ?? 0;
    final max = values?.fold(0.0, math.max) ?? 0;
    // Normalize before subtracting to avoid overflowing near double.maxFinite.
    final magnitude = math.max(min.abs(), max);
    final denominator = magnitude == 0 ? 1.0 : magnitude;
    final left = min / denominator;
    final span = max / denominator - left;
    double position(double value) =>
        span == 0 ? 0 : (value / denominator - left) / span;
    final count = table.rows.length - 1;
    final pageCount = (count + _pageSize - 1) ~/ _pageSize;
    final page = requestedPage.clamp(0, math.max(0, pageCount - 1)).toInt();
    final first = page * _pageSize;
    final order = chart && series != null
        ? series.order
        : List.generate(count, (i) => i);
    final visible = order.skip(first).take(_pageSize).toList();
    // The table recommendation follows its default metric and source order.
    final recommendations = table.metrics[defaultMetric];
    final recommended = chart || recommendations == null
        ? -1
        : recommendations.indexOf(
            recommendations.reduce(
              _lowerBetterMetric(table.headers[defaultMetric!])
                  ? math.min
                  : math.max,
            ),
          );

    void change({bool? showChart, int? nextPage, int? column}) => onChanged((
      chart: showChart ?? chart,
      page: nextPage ?? page,
      metric: column ?? metric,
    ));
    final tone = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text('数据表', style: context.type.caption),
            if (title case final title?)
              Text(
                title,
                style: context.type.title.copyWith(
                  fontFamily: 'Songti SC',
                  fontFamilyFallback: const [
                    'STSong',
                    'Noto Serif SC',
                    'Source Han Serif SC',
                    'serif',
                  ],
                  fontSize: 26,
                  height: 1.25,
                  letterSpacing: .26,
                ),
              ),
            Text(
              '$count 行 · ${table.headers.length} 列',
              style: context.type.caption,
            ),
          ],
        ),
        if (values != null)
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              AideaArtifactViewToggle(
                chart: chart,
                onChanged: (value) => change(showChart: value),
              ),
              if (chart)
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final column in metricOrder)
                      AideaArtifactMetricChip(
                        table.headers[column].isEmpty
                            ? '第 ${column + 1} 列'
                            : table.headers[column],
                        selected: metric == column,
                        onPressed: () => change(column: column),
                      ),
                  ],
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
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
              child: Column(
                spacing: 11,
                children: [
                  for (final row in visible)
                    _DatasetBar(
                      category == null
                          ? '第 ${row + 1} 项'
                          : table.rows[row + 1][category],
                      _chartMetricValue(
                        table.headers[metric!],
                        table.rows[row + 1][metric],
                      ),
                      position(values[row]),
                      zero: position(0),
                      best: values[row] == best,
                    ),
                  if (visible.isNotEmpty)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 10,
                      children: [
                        Expanded(
                          child: Text(
                            '${table.headers[metric!]} · ${series!.lowerBetter ? '越低越好' : '越高越好'}',
                            style: context.type.caption.copyWith(
                              color: tone.labelTertiary,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        Text(
                          visible.any((row) => values[row] == best)
                              ? (series.lowerBetter ? '最低已标出' : '最高已标出')
                              : (series.lowerBetter ? '最低值见其他页' : '最高值见其他页'),
                          style: context.type.caption.copyWith(
                            color: tone.labelTertiary,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          )
        else
          AideaQuoteSelection(
            onQuote: onQuote,
            child: AideaDataTable(
              data: table,
              startRow: first,
              rowCount: _pageSize,
              highlightedRows: {
                if (recommended >= first && recommended < first + _pageSize)
                  recommended - first,
              },
              highlightLabel: '推荐',
            ),
          ),
        if (table.metrics.isNotEmpty)
          Text(
            '自动识别出 ${table.metrics.length} 个数值列'
            '（${metricOrder.map((i) => table.headers[i].isEmpty ? '第 ${i + 1} 列' : table.headers[i]).join('、')}），可以直接切换成图表',
            style: context.type.caption.copyWith(
              color: tone.labelTertiary,
              fontSize: 11.5,
            ),
          ),
        if (pageCount > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AideaIconButton(
                LucideIcons.chevronLeft,
                tooltip: '上一页',
                onPressed: page == 0 ? null : () => change(nextPage: page - 1),
              ),
              Text('${page + 1} / $pageCount', style: context.type.caption),
              AideaIconButton(
                LucideIcons.chevronRight,
                tooltip: '下一页',
                onPressed: page + 1 >= pageCount
                    ? null
                    : () => change(nextPage: page + 1),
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final c = context.colors;
      final compact = constraints.maxWidth < 320;
      final valueWidth = math.min(constraints.maxWidth, compact ? 62.0 : 76.0);
      final remaining = constraints.maxWidth - valueWidth;
      final spacing = math.min(10.0, remaining / 4);
      final nameWidth = math.min(
        compact ? 92.0 : 132.0,
        math.max(0.0, remaining - 2 * spacing - 24),
      );
      final style = context.type.caption.copyWith(
        color: c.label,
        fontSize: compact ? 13 : 12.5,
        fontWeight: best ? FontWeight.w700 : FontWeight.w500,
      );
      return Row(
        spacing: spacing,
        children: [
          SizedBox(
            width: nameWidth,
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
          SizedBox(
            width: valueWidth,
            child: Tooltip(
              message: value,
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: constraints.maxWidth < 220 ? null : 1,
                overflow: constraints.maxWidth < 220
                    ? null
                    : TextOverflow.ellipsis,
                style: style.copyWith(
                  color: best ? c.label : c.labelSecondary,
                  fontFeatures: AideaTypography.tabularFigures,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

typedef _Disk = ({String? body, String? hash});

class _ArtifactPreview extends StatefulWidget {
  const _ArtifactPreview(
    this.root,
    this.target,
    this.session,
    this.select,
    this.onQuote,
    this.close, {
    super.key,
  });
  final String root;
  final _Preview target;
  final AgentSession session;
  Conversation get conversation => session.conversation;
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
  late (Artifact?, ArtifactVersion?) observedWrite;
  late int observedDiskRefresh;

  (Artifact?, ArtifactVersion?) get latestWrite => (
    widget.conversation.artifacts[path],
    widget.conversation.versions(path).lastOrNull,
  );

  @override
  void initState() {
    super.initState();
    observedWrite = latestWrite;
    observedDiskRefresh = widget.target.diskRefresh;
  }

  @override
  void didUpdateWidget(_ArtifactPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final write = latestWrite;
    final selectionChanged =
        !identical(widget.target, oldWidget.target) ||
        widget.target.diskRefresh != observedDiskRefresh;
    // A pinned version keeps its body but still compares it to the latest disk.
    if (write != observedWrite || selectionChanged) {
      disk = read();
    }
    observedWrite = write;
    observedDiskRefresh = widget.target.diskRefresh;
  }

  Future<_Disk> read() async {
    if (widget.target.reply != null) return (body: null, hash: null);
    final pinned = widget.target.version != null;
    final bytes = await File(
      resolve(),
    ).openRead(0, previewLimit + 1).expand((chunk) => chunk).toList();
    if (bytes.length > previewLimit) return (body: null, hash: null);
    final hash = sha256.convert(bytes).toString();
    if (!pinned && !bytes.contains(0)) {
      try {
        return (body: utf8.decode(bytes), hash: hash);
      } on FormatException {
        // Non-UTF8 files still have a verifiable disk version.
      }
    }
    return (body: null, hash: hash);
  }

  @override
  Widget build(BuildContext context) => widget.target.reply == null
      ? _buildPreview(context)
      : ListenableBuilder(
          listenable: widget.conversation,
          builder: (context, _) => _buildPreview(context),
        );

  Widget _buildPreview(BuildContext context) => Padding(
    padding:
        EdgeInsets.fromLTRB(
          AideaAppShell.edgeToEdge(context) ? 12 : 20,
          8,
          AideaAppShell.edgeToEdge(context) ? 12 : 20,
          0,
        ) +
        (AideaAppShell.edgeToEdge(context)
            ? EdgeInsets.zero
            : MediaQuery.paddingOf(context)),
    child: FutureBuilder<_Disk>(
      future: disk,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: AideaProgressRing());
        }
        final file = widget.target.reply == null;
        final data = snapshot.data;
        final c = widget.conversation;
        final artifact = file ? c.artifacts[path] : null;
        final history = file ? c.versions(path) : const <ArtifactVersion>[];
        final versions = {for (final (i, v) in history.indexed) 'v${i + 1}': v};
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
        final body = file
            ? version?.body ?? data?.body
            : widget.target.replyBody(widget.session, widget.root);
        String? currentBody() {
          if (!mounted) return null;
          if (file) return body;
          // A callback retained from an old local view is no longer active.
          final target = widget.target;
          if (target.replyBody(widget.session, widget.root) != body) {
            return null;
          }
          final current = target.readReply(widget.session, widget.root)?.body;
          return mounted && identical(target, widget.target) ? current : null;
        }

        final preview = widget.target;
        final reply = preview.reply;
        final revision = reply == null
            ? null
            : widget.session.visibleReply(reply.runId);
        if (file) {
          widget.target.syncDisplayedRevision(
            version ?? (match ? history.last : null),
            data?.hash,
          );
        }
        final hash = version?.hash ?? artifact?.summary;
        final changed = hash != null && hash.length == 64 && data?.hash != null
            ? hash != data?.hash
            : null;
        final status = switch (changed) {
          _ when !file => body == null ? '此回复已不可用' : '对话回复',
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
            body != null && markdown && (table == null || _isTimeSeries(table))
            ? ReportSeries.parse(body)
            : null;
        final dataset = series == null ? table : null;
        final heading = series == null || body == null
            ? null
            : RegExp(r'^# +([^\r\n]+)\r?\n').firstMatch(body);
        final copyLabel = dataset != null || markdown ? '复制为 Markdown' : '复制';
        final copied = dataset != null || markdown ? '已复制 Markdown' : '已复制';
        final title =
            dataset?.title ?? heading?[1] ?? (file ? p.basename(path) : '回复预览');
        final labels = [...versions.keys, if (!match && file) diskLabel];
        final scrollVersions =
            context.aidea.touch &&
            MediaQuery.sizeOf(context).shortestSide >= 600 &&
            labels.length > 2;
        void changeVersion(String v) =>
            widget.select(widget.target.selectVersion(versions[v]));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: gap,
          children: [
            AideaArtifactHeader(
              title: title,
              subtitle: file ? '$label · $status' : status,
              versions: scrollVersions ? const [] : labels,
              version: label,
              onVersionChanged: changeVersion,
              copyTooltip: copyLabel,
              onCopyMarkdown: body == null
                  ? null
                  : () => guard(context, () async {
                      final current = currentBody();
                      if (!context.mounted || current == null) return;
                      await Clipboard.setData(
                        ClipboardData(
                          text: markdown
                              ? current
                              : dataset?.toMarkdown() ?? current,
                        ),
                      );
                      if (context.mounted) {
                        AideaHudOverlay.of(context).show(copied);
                      }
                    }),
              exportFormats: dataset == null
                  ? const {}
                  : {
                      'CSV': () => guard(context, () async {
                        final current = currentBody();
                        if (!context.mounted || current == null) return;
                        final csv = file
                            ? (markdown ? dataset.toCsv() : current)
                            : parseArtifactTable(path, current)?.toCsv();
                        if (csv != null) {
                          await _exportText(
                            context,
                            p.setExtension(path, '.csv'),
                            csv,
                          );
                        }
                      }),
                      'Markdown': () => guard(context, () async {
                        final current = currentBody();
                        if (!context.mounted || current == null) return;
                        await exportMarkdown(
                          context,
                          path,
                          markdown ? current : dataset.toMarkdown(),
                        );
                      }),
                    },
              onExport: body == null || dataset != null
                  ? null
                  : () => guard(context, () async {
                      final current = currentBody();
                      if (!context.mounted || current == null) return;
                      if (markdown) {
                        await exportMarkdown(context, path, current);
                      } else {
                        await _exportText(context, path, current);
                      }
                    }),
              onClose: widget.close,
            ),
            Expanded(
              child: ListView(
                primary: false,
                padding: EdgeInsets.only(
                  bottom: AideaAppShell.edgeToEdge(context) ? 28 : 20,
                ),
                children: [
                  if (scrollVersions)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: AideaSegmentedControl<String>(
                        items: {for (final v in labels) v: v},
                        value: label,
                        onChanged: changeVersion,
                      ),
                    ),
                  if (body != null && body.isNotEmpty && language != null)
                    AideaQuoteSelection(
                      onQuote: widget.onQuote,
                      child: AideaCodeBlock(
                        body,
                        language,
                        lineNumbers: true,
                        filename: p.basename(path),
                      ),
                    )
                  else
                    AideaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: gap,
                        children: [
                          if (series != null && heading != null)
                            Text(title, style: context.type.title),
                          if (series != null) series.summary(context),
                          if (dataset != null)
                            _ArtifactDataset(
                              dataset,
                              title: dataset.title,
                              view: widget.target.datasetView,
                              onChanged: (value) => setState(
                                () => widget.target.datasetView = value,
                              ),
                              onQuote: widget.onQuote,
                            )
                          else if (body == null)
                            Text(
                              !file
                                  ? '当前没有可预览的回复'
                                  : snapshot.hasError
                                  ? '无法打开文件，请检查路径与权限'
                                  : '仅预览 256 KB 以内的 UTF-8 文本',
                            )
                          else if (body.isEmpty)
                            const Text('空文件')
                          else if (markdown)
                            AideaMarkdownBody(
                              series != null && heading != null
                                  ? body.substring(heading.end)
                                  : body,
                              onQuote: widget.onQuote,
                              canCopyCode: file
                                  ? null
                                  : () =>
                                        mounted &&
                                        identical(preview, widget.target) &&
                                        preview.canCopyReplyCode(
                                          widget.session,
                                          widget.root,
                                          revision,
                                        ),
                            )
                          else
                            AideaQuoteSelection(
                              onQuote: widget.onQuote,
                              child: Text(body, style: context.type.mono),
                            ),
                        ],
                      ),
                    ),
                  if (!AideaAppShell.edgeToEdge(context))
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
                        if (file && !context.aidea.touch)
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
                    Tooltip(
                      message: [
                        path,
                        if (hash != null) '记录版本 · $hash',
                      ].join('\n'),
                      child: SelectableText(
                        [
                          path,
                          if (hash != null)
                            '记录版本 · ${AideaAppShell.edgeToEdge(context) && hash.length > 16 ? '${hash.substring(0, 12)}…${hash.substring(hash.length - 4)}' : hash}',
                        ].join('\n'),
                        style: context.type.caption,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}
