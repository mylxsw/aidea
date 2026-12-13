part of 'gallery.dart';

const _width = _Param('maxWidth', '内容宽度', [340.0, 520.0, 700.0]);
const _split = _Param('initialWidth', '面板宽度', [140.0, 180.0, 240.0]);
const _side = _Param('sidebar', '侧栏', [true, false]);
const _panel = _Param('inspector', '检视面板', [true, false]);
const _dock = _Param('dock', '输入栏', [true, false]);

final _layout = [
  _Demo(
    '布局沙盒',
    'AideaAppShell',
    Icons.space_dashboard_outlined,
    [_side, _panel, _dock],
    (context, a) {
      final side = a.get(_side), panel = a.get(_panel), dock = a.get(_dock);
      return (
        view: _Sandbox(side: side, panel: panel, dock: dock),
        code:
            """AideaAppShell(
  sidebar: ${side ? "const AideaSidebar(child: Text('对话'))" : 'null'},
  toolbar: const Center(child: Text('京都之旅')),
  inspector: ${panel ? "const AideaPageContainer(child: Text('京都五日行程'))" : 'null'},
  dock: ${dock ? 'AideaComposer(onSend: (text) {})' : 'null'},
  child: const AideaPageContainer(
    child: AideaMessageBubble('已整理好行程。'),
  ),
)""",
      );
    },
    full: true,
    aliases: 'Layout Shell 侧栏 工具栏 分栏',
  ),
  _Demo('侧栏导航', 'AideaSidebar', Icons.view_sidebar_outlined, [_index], (context, a) {
    final index = a.get(_index);
    return (
      view: SizedBox(
        width: 236,
        height: 220,
        child: AideaSidebar(
          header: const Text('任务'),
          child: Column(
            children: [
              for (final e in _segments.entries)
                AideaNavItem(
                  e.value,
                  icon: Icons.inbox_outlined,
                  selected: index == e.key,
                  onPressed: () => a.set(_index, e.key),
                ),
            ],
          ),
        ),
      ),
      code:
          """SizedBox(
  width: 236, height: 220,
  child: AideaSidebar(
    header: const Text('任务'),
    child: Column(children: [
      for (final e in $_segmentsCode.entries)
        AideaNavItem(e.value, icon: Icons.inbox_outlined,
          selected: e.key == $index, onPressed: () {}),
    ]),
  ),
)""",
    );
  }, aliases: 'AideaNavItem'),
  _Demo('悬浮工具栏', 'AideaFloatingToolbar', Icons.more_horiz_rounded, [_selected, _disabled], (context, a) {
    final selected = a.get(_selected), disabled = a.get(_disabled);
    return (
      view: AideaFloatingToolbar(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AideaIconButton(
              Icons.star_outline,
              active: selected,
              tooltip: '收藏',
              onPressed: disabled ? null : () => a.set(_selected, !selected),
            ),
            AideaIconButton(Icons.share_outlined, tooltip: '分享', onPressed: () => _notice(context, '分享')),
          ],
        ),
      ),
      code:
          """AideaFloatingToolbar(
  child: Row(mainAxisSize: MainAxisSize.min, children: [
    AideaIconButton(Icons.star_outline, active: $selected,
      tooltip: '收藏', onPressed: ${_callback(disabled)}),
    AideaIconButton(Icons.share_outlined, tooltip: '分享', onPressed: () {}),
  ]),
)""",
    );
  }),
  _Demo('可调分栏', 'AideaSplitPane', Icons.vertical_split_outlined, [_split], (context, a) {
    final width = a.get(_split);
    return (
      view: SizedBox(
        height: 160,
        child: AideaCard(
          padding: EdgeInsets.zero,
          child: AideaSplitPane(
            key: ValueKey(width),
            initialWidth: width,
            minWidth: 84,
            minContentWidth: 84,
            panel: const Center(child: Text('检视')),
            child: const Center(child: Text('对话')),
          ),
        ),
      ),
      code:
          """SizedBox(
  height: 160,
  child: AideaSplitPane(
    initialWidth: $width, minWidth: 84, minContentWidth: 84,
    panel: const Center(child: Text('检视')),
    child: const Center(child: Text('对话')),
  ),
)""",
    );
  }),
  _Demo(
    '响应式页面',
    'AideaPageContainer',
    Icons.aspect_ratio_outlined,
    [_width],
    (context, a) {
      final width = a.get(_width);
      return (
        view: AideaPageContainer(
          maxWidth: width,
          child: AideaResponsiveBuilder(
            builder: (context, view, density) =>
                AideaCard(child: Text('${view.name} · ${density.name}', textAlign: TextAlign.center)),
          ),
        ),
        code:
            """AideaPageContainer(
  maxWidth: $width,
  child: AideaResponsiveBuilder(
    builder: (context, view, density) => AideaCard(
      child: Text('\${view.name} · \${density.name}', textAlign: TextAlign.center),
    ),
  ),
)""",
      );
    },
    full: true,
    aliases: 'AideaResponsiveBuilder AideaViewportClass 断点',
  ),
];

class _Sandbox extends StatefulWidget {
  const _Sandbox({required this.side, required this.panel, required this.dock, this.fullscreen = false});
  final bool side, panel, dock, fullscreen;
  @override
  State<_Sandbox> createState() => _SandboxState();
}

class _SandboxState extends State<_Sandbox> {
  AideaDecision decision = AideaDecision.pending;
  final shell = GlobalKey<AideaAppShellState>();
  final messages = List.generate(titles.length, (_) => <String>[]);
  String level = '中';
  bool tools = false, paused = false;
  void _open(int page) {
    shell.currentState!.closeDrawer();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      thread = page;
      attached = false;
    });
  }

  int thread = 0;
  AideaProvider provider = AideaProvider.claude;
  bool attached = false;
  String filter = "";
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _artifact({
    required String title,
    required String subtitle,
    required Widget preview,
    bool updated = false,
  }) => Builder(
    builder: (context) => AideaArtifactCard(
      title: title,
      subtitle: subtitle,
      preview: preview,
      updated: updated,
      selected: AideaAppShell.inspectorOpenOf(context),
      onPressed: AideaAppShell.of(context).toggleInspector,
    ),
  );

  static const titles = ['京都五日行程', '本周工作周报', '整理发票', '调整京都行程', '新对话'];
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final running = thread == 3 && !paused;
    final calendar = switch (decision) {
      AideaDecision.pending => _steps.last,
      AideaDecision.approved => const AideaTaskStep('写入日历', AideaTaskStatus.done),
      AideaDecision.rejected => const AideaTaskStep('未写入日历', AideaTaskStatus.paused, detail: '已拒绝授权'),
    };
    return AideaAppShell(
      key: shell,
      initialSidebarWidth: widget.fullscreen ? 244 : 208,
      sidebar: widget.side
          ? AideaSidebar(
              header: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 6, 4, 0),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.asset('assets/aidea.webp', package: 'aidea_design', width: 30),
                        ),
                        const SizedBox(width: 8),
                        Text('AIdea', style: t.typography.heading),
                        const SizedBox(width: 6),
                        Text(
                          'V3',
                          style: t.typography.caption.copyWith(
                            color: t.colors.accentInk,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        if (widget.fullscreen && MediaQuery.sizeOf(context).width < 640)
                          AideaIconButton(
                            Icons.close_fullscreen_rounded,
                            tooltip: '退出全屏',
                            onPressed: () => Navigator.pop(context),
                          ),
                      ],
                    ),
                  ),
                  AideaTextField(
                    placeholder: '搜索对话',
                    leading: const Icon(Icons.search_rounded),
                    clearable: true,
                    onChanged: (v) => setState(() => filter = v.trim()),
                  ),
                ],
              ),
              footer: AideaButtonListItem(
                '林夏',
                subtitle: '1,280 智慧果',
                leading: CircleAvatar(
                  radius: 15,
                  backgroundColor: t.colors.accentFill,
                  child: Text('林', style: t.typography.control.copyWith(color: t.colors.onAccent)),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.fullscreen && filter.isEmpty) ...[
                    AideaNavItem(
                      '新对话',
                      icon: Icons.edit_square,
                      selected: thread == 4,
                      onPressed: () => _open(4),
                    ),
                    AideaNavItem(
                      '任务',
                      icon: Icons.checklist_rounded,
                      selected: thread == 3,
                      trailing: AideaTaskStatusGlyph(
                        paused ? AideaTaskStatus.paused : AideaTaskStatus.running,
                        progress: .56,
                      ),
                      onPressed: () => _open(3),
                    ),
                    const SizedBox(height: 12),
                  ],
                  AideaSection(
                    title: '最近对话',
                    child: Column(
                      children: [
                        if (!titles.take(3).any((title) => title.contains(filter)))
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text('没有匹配的对话', style: t.typography.caption),
                          ),
                        for (final (i, title) in titles.take(3).indexed)
                          if (title.contains(filter))
                            AideaNavItem(
                              title,
                              icon: const [
                                Icons.map_outlined,
                                Icons.article_outlined,
                                Icons.receipt_long_outlined,
                              ][i],
                              trailing: i == 0 && decision == AideaDecision.pending
                                  ? const AideaTaskStatusGlyph(AideaTaskStatus.waitingConfirm)
                                  : null,
                              selected: thread == i,
                              onPressed: () => _open(i),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : null,
      wrapToolbar: false,
      toolbar: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          if (widget.fullscreen && (!widget.side || MediaQuery.sizeOf(context).width >= 640))
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: AideaIconButton(
                Icons.close_fullscreen_rounded,
                style: AideaIconButtonStyle.glass,
                tooltip: '退出全屏',
                onPressed: () => Navigator.pop(context),
              ),
            ),
          Flexible(
            child: Builder(
              builder: (anchor) => AideaModelPickerPill(
                provider: provider,
                model: MediaQuery.sizeOf(context).width < 360 ? provider.label : _modelName(provider),
                thinking: level != '关闭' && !t.touch ? '思考 $level' : null,
                onPressed: () async {
                  final picked = await _pickModel(anchor, provider, level);
                  if (mounted && picked != null) {
                    setState(() {
                      provider = picked.provider;
                      level = picked.level;
                    });
                  }
                },
              ),
            ),
          ),
        ],
      ),
      dock: widget.dock
          ? AideaComposer(
              key: ValueKey(thread),
              onAttach: () => setState(() => attached = true),
              attachments: attached ? const ['京都行程.pdf'] : const [],
              onRemove: (_) => setState(() => attached = false),
              onSend: (v) {
                setState(() {
                  messages[thread].add(v.isEmpty ? '京都行程.pdf' : v);
                  attached = false;
                });
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _scroll.hasClients) {
                    _scroll.animateTo(
                      _scroll.position.maxScrollExtent,
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                    );
                  }
                });
              },
              tools: tools,
              thinking: level != '关闭',
              busy: running,
              placeholder: running ? '任务进行中，可以先写下一条' : '给 AIdea 发送消息',
              onStop: () => setState(() => paused = true),
              onThinking: (v) => setState(() => level = v ? '中' : '关闭'),
              onTools: (v) => setState(() => tools = v),
            )
          : null,
      inspector: widget.panel && thread != 4
          ? AideaPageContainer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  Text(thread == 1 ? '周报 · 11/09 – 11/13' : '成果物', style: t.typography.caption),
                  Text(
                    thread == 0 || thread == 3
                        ? '京都 5 日 · 带爸妈看红叶'
                        : thread == 1
                        ? '第 46 周工作周报'
                        : titles[thread],
                    style: t.typography.title,
                  ),
                  if (thread == 0 || thread == 3) ...[
                    Text('11 月 20 – 24 日   ·   3 人   ·   京都站 八条口酒店', style: t.typography.caption),
                    const _ReportNumbers(
                      values: {'每日步行': '4,320', '最多一天': '5,600', '红叶景点': '4 处', '预算余额': '¥1,880'},
                    ),
                    const _Itinerary(),
                  ] else if (thread == 1) ...[
                    const _ReportNumbers(
                      values: {'版本发布': '2', '修复缺陷': '14', '崩溃率': '0.12%', '支付转化': '+3.1%'},
                    ),
                    Text('本周结果', style: t.typography.heading),
                    const Text('•  支付页改版全量上线，转化率提升 3.1%。\n•  修复 14 个缺陷，崩溃率降至 0.12%。'),
                    Text('崩溃率 · 本周每日', style: t.typography.control),
                    const AspectRatio(aspectRatio: 2, child: _Trend()),
                    Text('风险', style: t.typography.heading),
                    const Text('安卓 14 通知权限变更，需验证离线任务的提醒是否能正常送达。'),
                    Text('下周计划', style: t.typography.heading),
                    const Text('完成 3.2 版本灰度与数据回访。'),
                  ] else
                    const Text('上传发票后，可在这里核对明细。'),
                ],
              ),
            )
          : null,
      child: AideaPageContainer(
        controller: _scroll,
        child: Column(
          key: ValueKey(thread),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            if (thread == 0) ...[
              const AideaMessageBubble('把这次旅行安排到日历里。', user: true),
              const AideaMessageBubble('行程已经整理好，现有日程没有冲突。'),
              AideaTaskCard(
                title: '同步京都行程',
                status: calendar.status,
                progress: decision == AideaDecision.approved ? 1 : .67,
                steps: [..._steps.take(2), calendar],
                initiallyExpanded: false,
              ),
              if (widget.fullscreen && widget.panel && !t.touch)
                _artifact(
                  title: '京都 5 日 · 带爸妈看红叶',
                  subtitle: '5 天 · 平均 4,320 步 · 预算 ¥18,120',
                  updated: true,
                  preview: _art,
                ),
              AideaConfirmCard(
                title: !widget.fullscreen
                    ? '将 5 个事项写入日历？'
                    : MediaQuery.sizeOf(context).width < 360
                    ? '将 5 个日程写入家庭日历？'
                    : '写入 5 个全天日程到「家庭」日历',
                details: widget.fullscreen ? {for (final d in _days) d.date: '京都 · ${d.title}'} : _details,
                detailColors: {for (final d in _days) d.date: d.color},
                decision: decision,
                onDecision: (v) => setState(() => decision = v),
              ),
            ] else if (thread == 1) ...[
              const AideaMessageBubble('根据这周的日历和提交记录，帮我写第 46 周周报，重点写结果，别写流水账。', user: true),
              const AideaMessageBubble('周报写好了。支付转化提升 3.1%，崩溃率从 0.21% 降至 0.12%。', thinking: '梳理版本发布和缺陷修复记录。'),
              const AideaTaskCard(
                title: '生成周报',
                status: AideaTaskStatus.done,
                progress: 1,
                steps: [
                  AideaTaskStep('核对数据', AideaTaskStatus.done),
                  AideaTaskStep('生成周报', AideaTaskStatus.done),
                ],
              ),
              if (widget.panel)
                _artifact(
                  title: '第 46 周工作周报',
                  subtitle: '11/09 – 11/13 · 4 部分 · 1 张图表',
                  preview: const _Trend(),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final prompt in ['改成更正式的语气', '压缩到 200 字'])
                    AideaChip(
                      prompt,
                      leading: const Icon(Icons.auto_fix_high_outlined),
                      onPressed: () => setState(() => messages[thread].add(prompt)),
                    ),
                ],
              ),
            ] else if (thread == 3) ...[
              const AideaMessageBubble('第 3 天岚山走得有点多，妈妈想去锦市场，换一下吧。改完把行程写进家里的日历。', user: true),
              const AideaMessageBubble('好，第 3 天改成锦市场，下午去高台寺看红叶，写入日历前我会先问你。', thinking: '已检查当天营业时间和步行距离。'),
              AideaTaskCard(
                title: '调整第 3 天并写入日历',
                status: paused ? AideaTaskStatus.paused : AideaTaskStatus.running,
                progress: .56,
                onPause: () => setState(() => paused = true),
                onResume: () => setState(() => paused = false),
                steps: [
                  const AideaTaskStep(
                    '检查锦市场与高台寺路线',
                    AideaTaskStatus.done,
                    detail: '锦市场全程平路 · 高台寺可坐车到门口',
                    tool: '地图',
                  ),
                  const AideaTaskStep(
                    '重排第 3 天',
                    AideaTaskStatus.done,
                    detail: '上午锦市场 · 下午高台寺 · 傍晚夜间点灯',
                    tool: '规划',
                  ),
                  AideaTaskStep(
                    '更新行程单',
                    paused ? AideaTaskStatus.paused : AideaTaskStatus.running,
                    detail: paused ? '等待继续' : '正在重算步行与预算 · 56%',
                    tool: '成果物',
                  ),
                  const AideaTaskStep('写入日历', AideaTaskStatus.waitingConfirm, tool: '日历'),
                ],
              ),
            ] else if (messages[thread].isEmpty)
              AideaEmptyState(
                title: thread == 4 ? '今天想做点什么？' : titles[thread],
                prompts: thread == 4 ? const [] : const ['开始整理'],
                starters: thread == 4 ? _suggestions : const [],
                onPrompt: (v) => setState(() => messages[thread].add(v)),
              ),
            for (final message in messages[thread]) AideaMessageBubble(message, user: true),
          ],
        ),
      ),
    );
  }
}

class _Itinerary extends StatefulWidget {
  const _Itinerary();
  @override
  State<_Itinerary> createState() => _ItineraryState();
}

class _ItineraryState extends State<_Itinerary> {
  int? selected;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      Stack(
        children: [
          AspectRatio(
            aspectRatio: 520 / 330,
            child: _MapPreview(labels: true, day: selected),
          ),
          Positioned(
            left: 10,
            top: 10,
            child: AideaGlassSurface(
              tier: AideaGlassTier.clear,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text('示意图 · 非实际比例', style: context.type.caption.copyWith(color: context.colors.label)),
            ),
          ),
        ],
      ),
      Wrap(
        spacing: 5,
        runSpacing: 5,
        children: [
          for (final i in [null, 0, 1, 2, 3, 4])
            AideaAction(
              selected: selected == i,
              onPressed: () => setState(() => selected = i),
              child: Container(
                decoration: BoxDecoration(
                  color: selected == i ? context.colors.label : context.colors.fillSecondary,
                  borderRadius: context.aidea.radii.pill,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    if (i != null) CircleAvatar(radius: 3, backgroundColor: _days[i].color),
                    Text(
                      i == null ? '全部' : _days[i].date,
                      style: context.type.caption.copyWith(
                        color: selected == i ? context.colors.bg : context.colors.label,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      for (final (i, d) in _days.indexed)
        if (selected == null || selected == i) ...[
          Divider(height: .5, thickness: .5, color: context.colors.separator),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              CircleAvatar(radius: 4, backgroundColor: d.color),
              Text('第 ${i + 1} 天', style: context.type.control),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 5,
                  children: [
                    Text(d.title, style: context.type.control),
                    Text(d.detail, style: context.type.caption),
                    Text('${d.steps} 步', style: context.type.caption),
                  ],
                ),
              ),
            ],
          ),
        ],
    ],
  );
}

class _ReportNumbers extends StatelessWidget {
  const _ReportNumbers({required this.values});
  final Map<String, String> values;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final cols = box.maxWidth < 372 ? 2 : 4;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final entry in values.entries)
            Container(
              width: (box.maxWidth - (cols - 1) * 8) / cols,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: context.colors.card),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.value,
                    style: context.type.heading.copyWith(fontFeatures: AideaTypography.tabularFigures),
                  ),
                  Text(entry.key, style: context.type.caption),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _Trend extends StatelessWidget {
  const _Trend();
  @override
  Widget build(BuildContext context) => Semantics(
    label: '崩溃率从 0.21% 降至 0.12%',
    image: true,
    child: CustomPaint(painter: _TrendPainter(context.colors)),
  );
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.colors);
  final AideaColors colors;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(12)), Paint()..color = colors.card);
    final paint = Paint()..color = colors.separator;
    for (var i = 1; i < 5; i++) {
      final y = size.height * i / 5;
      canvas.drawLine(Offset(12, y), Offset(size.width - 12, y), paint);
    }
    const data = [.21, .19, .16, .14, .12];
    final points = [
      for (final (i, v) in data.indexed)
        Offset(14 + (size.width - 28) * i / 4, size.height * (.8 - (v - .12) / .15)),
    ];
    final line = Path()..addPolygon(points, false);
    final area = Path.from(line)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [colors.accentTint, colors.accent.withValues(alpha: 0)],
        ).createShader(rect),
    );
    canvas.drawPath(
      line,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = colors.accent,
    );
    for (final point in points) {
      canvas.drawCircle(point, 3, paint);
    }
    if (size.width > 180) {
      for (final (i, name) in ['周一', '周二', '周三', '周四', '周五'].indexed) {
        final label = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: name,
            style: TextStyle(fontSize: 11, fontFamily: 'PingFang SC', color: colors.labelSecondary),
          ),
        )..layout();
        label.paint(canvas, Offset(points[i].dx - label.width / 2, size.height - 16));
        label.dispose();
      }
      for (final i in [0, 4]) {
        final label = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: '${data[i]}%',
            style: TextStyle(fontSize: 11, fontFamily: 'Menlo', color: colors.label),
          ),
        )..layout();
        label.paint(canvas, points[i] - Offset(i == 0 ? 0 : label.width, 20));
        label.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(_TrendPainter oldDelegate) => colors.brightness != oldDelegate.colors.brightness;
}
