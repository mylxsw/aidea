part of 'gallery.dart';

const _level = _Param('level', '思考级别', ['中', '高', '低', '关闭']);
const _thinking = _Param('thinking', '思考', [true, false]);
const _sendMode = _Param('sendMode', '发送快捷键', AideaSendMode.values);
const _busy = _Param('busy', '生成中', [false, true]);
const _listening = _Param('listening', '语音输入', [false, true]);
const _tools = _Param('tools', '工具', [true, false]);
const _drag = _Param('dragging', '拖拽高亮', [false, true]);
const _attachment = _Param('attachments', '附件', [true, false]);
const _quote = _Param('quote', '引用', [true, false]);
const _user = _Param('user', '用户消息', [false, true]);
const _decision = _Param('decision', '处理状态', AideaDecision.values);
const _updated = _Param('updated', '新更新', [true, false]);
const _prompts = _Param('starters', '提示卡', [4, 2, 1]);
const _calendarChecks = [
  AideaTaskStep(
    '整理行程',
    AideaTaskStatus.done,
    detail: '京都 · 5 天',
    description: '11 月 20 日至 24 日 · 京都站八条口酒店',
    tool: '地图',
    elapsed: Duration(seconds: 6),
  ),
  AideaTaskStep(
    '检查日程冲突',
    AideaTaskStatus.done,
    detail: '没有冲突',
    description: '已核对 11 月 20 日至 24 日的全天日程。',
    tool: '日历',
    elapsed: Duration(seconds: 2),
  ),
];
const _details = {'日历': '个人', '时间': '12 月 18 日至 22 日', '地点': '日本 · 京都'};
const _contractPrompt = '总结这份合同里的付款和违约条款';
const _suggestions = [
  AideaStarter(
    '整理本周周报',
    icon: LucideIcons.trendingUp,
    subtitle: '根据日历和提交记录生成',
    prompt: '根据这周的日历和提交记录，帮我写周报',
    color: AideaColors.starterReport,
  ),
  AideaStarter(
    '规划一次短途旅行',
    icon: LucideIcons.mapPin,
    subtitle: '周末带爸妈去杭州',
    prompt: '周末带爸妈去杭州，两天一夜，少走路，帮我排个行程',
    color: AideaColors.starterTravel,
  ),
  AideaStarter(
    '读文件并总结',
    icon: LucideIcons.fileText,
    subtitle: '找出合同里的付款与违约条款',
    prompt: _contractPrompt,
    color: AideaColors.starterFile,
  ),
  AideaStarter(
    '比较后给建议',
    icon: LucideIcons.sparkles,
    subtitle: '换一台适合出差的笔记本',
    prompt: '经常出差，预算 8000，笔记本怎么选？',
    color: AideaColors.starterCompare,
  ),
];
const _art = _MapPreview();
const _version = _Param('version', '版本', ['v2', 'v1']);
const _mini = _Param('mini', '缩略图', [false, true]);
const _crashes = [('周一', .21), ('周二', .19), ('周三', .16), ('周四', .14), ('周五', .12)];
String _percent(double v) => '${v.toStringAsFixed(2)}%';
AideaLineChart _chart({bool mini = false}) => AideaLineChart(
  label: '本周崩溃率趋势',
  points: _crashes,
  mini: mini,
  ticks: const [.12, .16, .20],
  minimum: .1,
  maximum: .22,
  formatValue: _percent,
);
final _agent = [
  _Demo('成果物预览', 'AideaArtifactHeader', LucideIcons.fileText, [_version], (context, a) {
    final version = a.get(_version);
    return (
      view: AideaArtifactHeader(
        title: '京都 5 日行程',
        subtitle: version == 'v2' ? 'v2 · 第 3 天已调整' : 'v1 · 初始行程',
        versions: const ['v1', 'v2'],
        version: version,
        onVersionChanged: (v) => a.set(_version, v),
        onCopyMarkdown: () => Clipboard.setData(ClipboardData(text: '# 京都 5 日行程 · $version')),
        onExport: () => _notice(context, '导出 $version'),
        onClose: () => _notice(context, '关闭预览'),
      ),
      code:
          "AideaArtifactHeader(title:'京都 5 日行程',subtitle:'$version',versions:const ['v1','v2'], version:'$version',onVersionChanged:(v){},onCopyMarkdown:(){},onExport:(){},onClose:(){})",
    );
  }),
  _Demo('趋势图', 'AideaLineChart', LucideIcons.chartLine, [_mini], (context, a) {
    final mini = a.get(_mini);
    return (
      view: SizedBox(
        width: mini ? 128 : 480,
        height: mini ? 84 : null,
        child: _chart(mini: mini),
      ),
      code:
          "AideaLineChart(label:'崩溃率',points:const [('周一',.21),('周二',.19),('周三',.16),('周四',.14),('周五',.12)],mini:$mini)",
    );
  }),
  _Demo('指标卡', 'AideaKpiCard', LucideIcons.trendingUp, [_selected], (context, a) {
    final selected = a.get(_selected);
    return (
      view: AideaKpiCard(label: '支付转化', value: '+3.1%', highlighted: selected),
      code: "AideaKpiCard(label:'支付转化',value:'+3.1%',highlighted:$selected)",
    );
  }),
  _Demo('工作目录', 'AideaWorkspacePill', LucideIcons.folder, const [], (context, a) {
    return (
      view: AideaWorkspacePill('Downloads', tooltip: '~/Downloads', onPressed: () {}),
      code: "AideaWorkspacePill('Downloads', tooltip: '~/Downloads', onPressed: () {})",
    );
  }),
  _Demo('模型选择', 'AideaModelPickerPill', LucideIcons.sparkles, [_provider, _level], (context, a) {
    final p = a.get(_provider), level = a.get(_level);
    return (
      view: Builder(
        builder: (anchor) => AideaModelPickerPill(
          provider: p,
          model: _modelName(p),
          thinking: level == '关闭' ? null : '思考 $level',
          onPressed: () async {
            final selected = await _pickModel(anchor, p, level);
            if (anchor.mounted && selected != null) {
              a.set(_provider, selected.provider);
              a.set(_level, selected.level);
            }
          },
        ),
      ),
      code:
          """AideaModelPickerPill(
  provider: AideaProvider.${p.name},
  model: '${_modelName(p)}',
  thinking: ${level == '关闭' ? "null" : "'思考 $level'"},
  onPressed: () {},
)""",
    );
  }),
  _Demo(
    '输入栏',
    'AideaComposer',
    LucideIcons.notebookPen,
    [_sendMode, _attachment, _quote, _tools, _thinking, _busy, _drag, _listening],
    (context, a) {
      final sendMode = a.get(_sendMode),
          busy = a.get(_busy),
          tools = a.get(_tools),
          think = a.get(_thinking),
          files = a.get(_attachment),
          quote = a.get(_quote),
          drag = a.get(_drag);
      return (
        view: AideaComposer(
          sendMode: sendMode,
          busy: busy,
          tools: tools,
          toolCount: tools ? 5 : 0,
          thinkingLevel: '中',
          listening: a.get(_listening),
          onVoice: () => a.set(_listening, !a.get(_listening)),
          thinking: think,
          attachments: files ? const ['京都行程.pdf'] : const [],
          quote: quote ? '第三天去岚山' : null,
          dragging: drag,
          onToolsMenu: (anchor) async {
            final value = await showAideaMenu<bool>(
              anchor,
              items: [AideaMenuEntry(tools ? '停用工具' : '启用工具', value: !tools, icon: LucideIcons.wrench)],
            );
            if (anchor.mounted && value != null) a.set(_tools, value);
          },
          onThinking: (v) => a.set(_thinking, v),
          onSend: (_) => a.set(_busy, true),
          onStop: () => a.set(_busy, false),
          onAttach: () => a.set(_attachment, true),
          onRemove: (_) => a.set(_attachment, false),
          onClearQuote: () => a.set(_quote, false),
        ),
        code:
            """AideaComposer(
  sendMode: AideaSendMode.${sendMode.name},
  attachments: ${files ? "const ['京都行程.pdf']" : "const []"},
  quote: ${quote ? "'第三天去岚山'" : "null"},
  tools: $tools, toolCount: ${tools ? 5 : 0}, listening: ${a.get(_listening)}, onVoice: () {}, thinkingLevel: '中', thinking: $think, busy: $busy, dragging: $drag,
  onToolsMenu: (anchor) {}, onThinking: (value) {},
  onAttach: () {}, onRemove: (name) {}, onClearQuote: () {},
  onSend: (text) {}, onStop: () {},
)""",
      );
    },
  ),
  _Demo('消息气泡', 'AideaMessageBubble', LucideIcons.messagesSquare, [_user, _thinking], (context, a) {
    final user = a.get(_user), think = a.get(_thinking) && !user;
    final text = user ? '把京都行程加入我的日历。' : '已整理好 5 天的行程，和现有日程没有冲突。确认后，我会写入你的个人日历。';
    return (
      view: AideaMessageBubble(text, user: user, thinking: think ? '核对了日期和现有日程。' : null),
      code:
          "AideaMessageBubble(\n  '$text',\n  user: $user,\n  thinking: ${think ? "'核对了日期和现有日程。'" : "null"},\n)",
    );
  }),
  _Demo('任务状态', 'AideaTaskStatusGlyph', LucideIcons.timer, [_status, _progress], (context, a) {
    final status = a.get(_status), p = a.get(_progress);
    return (
      view: AideaButtonList(
        items: [
          AideaButtonListItem(
            '京都五日行程',
            subtitle: status.label,
            leading: AideaTaskStatusGlyph(status, progress: p),
          ),
        ],
      ),
      code: 'AideaTaskStatusGlyph(AideaTaskStatus.${status.name}, progress: $p)',
    );
  }),
  _Demo('任务卡片', 'AideaTaskCard', LucideIcons.listChecks, [_status, _progress], (context, a) {
    final s = a.get(_status), p = a.get(_progress);
    final steps = [
      ..._calendarChecks,
      AideaTaskStep(
        '写入日历',
        s,
        tool: '日历',
        progress: p,
        detail: s == AideaTaskStatus.running ? '正在同步日程 · ${(p * 100).round()}%' : s.label,
      ),
    ];
    final overall = AideaTaskStep.overallProgress(steps);
    return (
      view: AideaTaskCard(
        title: '同步京都行程',
        status: s,
        progress: overall,
        steps: steps,
        onPause: () => a.set(_status, AideaTaskStatus.paused),
        onResume: () => a.set(_status, AideaTaskStatus.running),
      ),
      code:
          """AideaTaskCard(
  title: '同步京都行程',
  status: AideaTaskStatus.${s.name}, progress: $overall,
  onPause: () {}, onResume: () {},
  steps: const [
    AideaTaskStep('整理行程', AideaTaskStatus.done),
    AideaTaskStep('检查日程冲突', AideaTaskStatus.done, description: '没有冲突'),
    AideaTaskStep('写入日历', AideaTaskStatus.${s.name}, tool: '日历', progress: $p),
  ],
)""",
    );
  }),
  _Demo('授权确认', 'AideaConfirmCard', LucideIcons.shieldAlert, [_decision], (context, a) {
    final v = a.get(_decision);
    return (
      view: AideaConfirmCard(
        title: '将 5 个事项写入日历？',
        tool: '日历',
        safetyNote: '可在日历中随时删除',
        detailColors: {'日历': context.colors.accent, '时间': context.colors.blue, '地点': context.colors.positive},
        onApproveSession: () => a.set(_decision, AideaDecision.approved),
        decision: v,
        details: _details,
        onDecision: (d) => a.set(_decision, d),
      ),
      code:
          """AideaConfirmCard(
  title: '将 5 个事项写入日历？',tool:'日历',safetyNote:'可在日历中随时删除',
  decision: AideaDecision.${v.name},
  details: const {'日历': '个人', '时间': '12 月 18 日至 22 日', '地点': '日本 · 京都'},
  onDecision: (decision) {},
)""",
    );
  }),
  _Demo('成果物', 'AideaArtifactCard', LucideIcons.fileText, [_selected, _updated], (context, a) {
    final selected = a.get(_selected), updated = a.get(_updated);
    return (
      view: AideaArtifactCard(
        title: '京都五日行程',
        subtitle: '5 天 · 12 个地点',
        preview: _art,
        selected: selected,
        updated: updated,
        onPressed: () => a.set(_selected, !selected),
      ),
      code:
          """AideaArtifactCard(
  title: '京都五日行程', subtitle: '5 天 · 12 个地点',
  preview: const Icon(LucideIcons.map),
  selected: $selected, updated: $updated, onPressed: () {},
)""",
    );
  }),
  _Demo('欢迎页', 'AideaEmptyState', LucideIcons.lightbulb, [_prompts], (context, a) {
    final prompts = _suggestions.take(a.get(_prompts)).toList();
    return (
      view: AideaEmptyState(
        title: '下午好，林夏',
        subtitle: '今天想让我帮你做点什么？',
        starters: prompts,
        onPrompt: (v) => _notice(context, v),
      ),
      code: [
        'AideaEmptyState(',
        '  starters: const [',
        for (final (i, item) in prompts.indexed)
          "    AideaStarter('${item.title}', icon: LucideIcons.${['trendingUp', 'mapPin', 'fileText', 'sparkles'][i]}, subtitle: '${item.subtitle}', prompt: '${item.prompt}'),",
        '  ],',
        '  onPrompt: (text) {},',
        ')',
      ].join('\n'),
    );
  }, aliases: '空状态'),
];

class _MapPreview extends StatelessWidget {
  const _MapPreview({this.labels = false, this.day, this.trip = _Trip.v2});
  final _Trip trip;
  final int? day;
  final bool labels;
  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label:
        '京都行程示意图 · ${trip.name} · ${day == null ? trip.days.map((d) => d.title).join('、') : trip.days[day!].title}',
    child: ClipRRect(
      borderRadius: BorderRadius.circular(context.aidea.radii.menu),
      child: CustomPaint(painter: _TripMap(context.colors.isDark, labels, day, trip)),
    ),
  );
}

// Miniature of the itinerary in the HTML prototype. Coordinates are local
// illustration data, never a geographic or routing source.
class _TripMap extends CustomPainter {
  const _TripMap(this.dark, this.labels, this.day, this.trip);
  final _Trip trip;
  final int? day;
  final bool labels;
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 520, size.height / 330);
    final paint = Paint();
    canvas.drawPaint(paint..color = dark ? const Color(0xff262523) : const Color(0xfff5f1e9));
    paint.color = dark ? const Color(0xff2c3428) : const Color(0xffdce6d2);
    canvas.drawPath(
      Path()
        ..lineTo(176, 0)
        ..cubicTo(132, 80, 50, 100, 0, 190)
        ..close(),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(468, 0)
        ..lineTo(520, 0)
        ..lineTo(520, 330)
        ..lineTo(502, 330)
        ..cubicTo(416, 205, 500, 160, 468, 0),
      paint,
    );
    paint
      ..color = dark ? const Color(0x0fffffff) : const Color(0x1a786450)
      ..strokeWidth = 1.5;
    for (double x = 182; x <= 446; x += 24) {
      canvas.drawLine(Offset(x, 36), Offset(x, 318), paint);
    }
    for (double y = 44; y <= 316; y += 24) {
      canvas.drawLine(Offset(168, y), Offset(452, y), paint);
    }
    paint
      ..color = dark ? const Color(0xff2f4e66) : const Color(0xff9cc3df)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawPath(
      Path()
        ..moveTo(356, 0)
        ..cubicTo(360, 70, 366, 230, 388, 330)
        ..moveTo(30, 0)
        ..cubicTo(68, 124, 116, 268, 236, 330),
      paint,
    );
    for (final (index, d) in trip.days.indexed) {
      final points = d.route;
      final color = d.color;
      final selected = day == null || index == day;
      paint
        ..color = color.withValues(alpha: selected ? .95 : .12)
        ..strokeWidth = !labels
            ? 4
            : day == index
            ? 3.6
            : 2.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i < points.length; i++) {
        final delta = points[i] - points[i - 1];
        final off = (index.isOdd ? 1 : -1) * (.2 * delta.distance).clamp(0, 26);
        final mid =
            Offset.lerp(points[i - 1], points[i], .5)! + Offset(-delta.dy, delta.dx) * (off / delta.distance);
        path.quadraticBezierTo(mid.dx, mid.dy, points[i].dx, points[i].dy);
      }
      if (index == 0 || index == 4) {
        for (final metric in path.computeMetrics()) {
          for (double i = 0; i < metric.length; i += 7) {
            canvas.drawPath(metric.extractPath(i, i + 1), paint);
          }
        }
        continue;
      }
      canvas.drawPath(path, paint);
      if (!selected) continue;
      for (final point in points.skip(1)) {
        canvas.drawCircle(
          point,
          7,
          paint
            ..style = PaintingStyle.fill
            ..color = Colors.white,
        );
        canvas.drawCircle(
          point,
          7,
          paint
            ..style = PaintingStyle.stroke
            ..color = color,
        );
      }
    }
    canvas.drawCircle(
      _station,
      11,
      paint
        ..style = PaintingStyle.fill
        ..color = const Color(0xff1d1d1f),
    );
    canvas.drawCircle(_station, 4, paint..color = Colors.white);
    if (labels) {
      for (final (text, offset) in [
        ('京都站 · 酒店', Offset(214, 261)),
        for (final (i, d) in trip.days.indexed)
          if (day == null || day == i) ...d.labels,
      ]) {
        final label = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: text,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              fontFamily: 'PingFang SC',
              color: dark ? Colors.white : const Color(0xff333334),
            ),
          ),
        )..layout();
        label.paint(canvas, offset);
        label.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(_TripMap old) =>
      old.dark != dark || old.labels != labels || old.day != day || old.trip != trip;
}

String _modelName(AideaProvider p) => switch (p) {
  AideaProvider.claude => 'Claude Sonnet 5.5',
  AideaProvider.gpt => 'GPT-5',
  AideaProvider.gemini => 'Gemini 2.5 Pro',
  AideaProvider.deepSeek => 'DeepSeek V3.2',
  _ => p.label,
};

typedef _ModelChoice = ({AideaProvider provider, String level});

Future<_ModelChoice?> _pickModel(BuildContext anchor, AideaProvider current, String level) {
  Widget content(BuildContext context) => _ModelList(current: current, level: level);
  return MediaQuery.sizeOf(anchor).width < 640
      ? showAideaSheet<_ModelChoice>(anchor, title: '模型', builder: content)
      : showAideaPopover<_ModelChoice>(anchor, width: 380, builder: content);
}

class _ModelList extends StatefulWidget {
  const _ModelList({required this.current, required this.level});
  final String level;
  final AideaProvider current;
  @override
  State<_ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<_ModelList> {
  String query = '';
  late String level = widget.level;
  @override
  Widget build(BuildContext context) {
    final filtered = AideaProvider.values.where(
      (p) => ('${p.label} ${_modelName(p)}').toLowerCase().contains(query.trim().toLowerCase()),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        AideaTextField(
          placeholder: '搜索模型或服务商',
          leading: const Icon(LucideIcons.search),
          clearable: true,
          onChanged: (v) => setState(() => query = v),
        ),
        if (query.isEmpty) ...[
          Row(
            spacing: 6,
            children: [
              Icon(LucideIcons.gauge, size: 15, color: context.colors.labelSecondary),
              Text('思考级别', style: context.type.caption),
              Expanded(
                child: Text(
                  _modelName(widget.current),
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.type.caption,
                ),
              ),
            ],
          ),
          AideaSegmentedControl<String>(
            items: const {'关闭': '关闭', '低': '低', '中': '中', '高': '高'},
            expanded: true,
            style: AideaSegmentStyle.flat,
            value: level,
            onChanged: (v) => setState(() => level = v),
          ),
          Divider(height: 12, thickness: .5, color: context.colors.hairline),
        ],
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text('没有匹配的模型', style: context.type.caption),
          ),
        for (final p in filtered) ...[
          if (query.isEmpty && (p.index < 3 || p == AideaProvider.deepSeek || p == AideaProvider.grok))
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              child: Text(switch (p) {
                AideaProvider.claude => 'Anthropic',
                AideaProvider.gpt => 'OpenAI',
                AideaProvider.gemini => 'Google',
                AideaProvider.deepSeek => '更多服务商',
                _ => 'xAI',
              }, style: context.type.caption),
            ),
          AideaButtonListItem(
            _modelName(p),
            leading: AideaProviderMark(p, size: context.aidea.touch ? 32 : 28),
            subtitle: switch (p) {
              AideaProvider.claude => '均衡 · 200K · 看图 · 可调思考',
              AideaProvider.gpt => '通用旗舰 · 400K · 可调思考',
              AideaProvider.gemini => '长上下文 · 1M · 看图',
              AideaProvider.deepSeek => '快速响应 · 128K · 可调思考',
              _ => null,
            },
            selected: p == widget.current,
            checked: p == widget.current,
            onPressed: () => Navigator.pop(context, (provider: p, level: level)),
          ),
        ],
      ],
    );
  }
}
