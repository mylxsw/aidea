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
    guard(context, () async {
      await MacSecretStore.channel.invokeMethod<bool>('exportMarkdown', {
        'name': p.setExtension(p.basename(name), '.md'),
        'body': body,
      });
    });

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
    final series = text == null ? null : ReportSeries.parse(text);
    final title = text == null
        ? null
        : RegExp(r'^# +(.+)$', multiLine: true).firstMatch(text)?[1];
    return AideaArtifactCard(
      title: title ?? p.basename(target.path),
      kind: index < 0 ? '文件' : '文档 · v${index + 1}',
      updated: index > 0,
      selected: selected && AideaAppShell.inspectorOpenOf(context),
      subtitle: series == null
          ? target.path
          : '${series.name} · ${series.points.length} 项 · 1 张图表',
      onPressed: onPressed,
      preview:
          series?.chart(mini: true) ??
          ColoredBox(
            color: context.colors.bgSecondary,
            child: Center(
              child: Icon(
                LucideIcons.fileText,
                color: context.colors.accent,
                size: 30,
              ),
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
          final markdown = [
            '.md',
            '.markdown',
          ].contains(p.extension(path).toLowerCase());
          final series = body == null || !markdown
              ? null
              : ReportSeries.parse(body);
          final heading = series == null
              ? null
              : RegExp(r'^# +([^\r\n]+)\r?\n').firstMatch(body!);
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
                onCopyMarkdown: body == null
                    ? null
                    : () => guard(context, () async {
                        await Clipboard.setData(ClipboardData(text: body));
                        if (context.mounted) {
                          AideaHudOverlay.of(context).show('已复制 Markdown');
                        }
                      }),
                onExport: body == null
                    ? null
                    : () => exportMarkdown(context, path, body),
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
                          if (heading != null)
                            Text(title, style: context.type.title),
                          if (series != null) series.summary(context),
                          if (body == null)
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
                              child: Text(body, style: context.type.mono),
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
