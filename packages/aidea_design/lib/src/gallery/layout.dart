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
    LucideIcons.panelsTopLeft,
    [_side, _panel, _dock],
    (context, a) {
      final side = a.get(_side), panel = a.get(_panel), dock = a.get(_dock);
      return (
        view: _Sandbox(side: side, panel: panel, dock: dock),
        code:
            """AideaAppShell(
  sidebar: ${side ? "const AideaSidebar(child: Text('对话'))" : 'null'},
  toolbar: const Center(child: Text('京都之旅')),
  onTasks: () {}, taskCount: 2,
  onMore: () {}, inspectorVisible: $panel,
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
  _Demo('侧栏导航', 'AideaSidebar', LucideIcons.panelLeft, [_index], (context, a) {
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
                  icon: LucideIcons.inbox,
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
        AideaNavItem(e.value, icon: LucideIcons.inbox,
          selected: e.key == $index, onPressed: () {}),
    ]),
  ),
)""",
    );
  }, aliases: 'AideaNavItem'),
  _Demo('会话行', 'AideaConversationRow', LucideIcons.messageSquare, [_status, _selected], (context, a) {
    final status = a.get(_status), selected = a.get(_selected);
    return (
      view: SizedBox(
        width: 236,
        child: AideaConversationRow(
          '京都五日行程',
          status: status,
          progress: .56,
          selected: selected,
          onPressed: () => a.set(_selected, !selected),
          onMore: () => _notice(context, '对话操作'),
        ),
      ),
      code:
          "AideaConversationRow('京都五日行程',status:AideaTaskStatus.${status.name},progress:.56,selected:$selected,onPressed:(){},onMore:(){})",
    );
  }),
  _Demo('悬浮工具栏', 'AideaFloatingToolbar', LucideIcons.ellipsis, [_selected, _disabled], (context, a) {
    final selected = a.get(_selected), disabled = a.get(_disabled);
    return (
      view: AideaFloatingToolbar(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AideaIconButton(
              LucideIcons.star,
              active: selected,
              tooltip: '收藏',
              onPressed: disabled ? null : () => a.set(_selected, !selected),
            ),
            AideaIconButton(LucideIcons.share2, tooltip: '分享', onPressed: () => _notice(context, '分享')),
          ],
        ),
      ),
      code:
          """AideaFloatingToolbar(
  child: Row(mainAxisSize: MainAxisSize.min, children: [
    AideaIconButton(LucideIcons.star, active: $selected,
      tooltip: '收藏', onPressed: ${_callback(disabled)}),
    AideaIconButton(LucideIcons.share2, tooltip: '分享', onPressed: () {}),
  ]),
)""",
    );
  }),
  _Demo('可调分栏', 'AideaSplitPane', LucideIcons.panelRight, [_split], (context, a) {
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
    LucideIcons.ratio,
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
  bool tools = true, paused = false, listening = false;
  // The approval and running examples are independent conversations.
  AideaDecision adjustmentDecision = AideaDecision.pending;
  static const scheduled = _Trip.v2;
  _Trip preview = _Trip.v2;
  final _draft = TextEditingController();
  final _draftFocus = FocusNode();
  final _attachmentsByThread = List<String?>.filled(titles.length, null);
  bool adjustmentStarted = false;
  static const weeklyReply = (provider: AideaProvider.claude, level: '中', cost: 4, byok: false);
  int updatePercent = 56;
  Timer? _timer;
  bool get ready => updatePercent == 100;
  bool get running => thread == 3 && !ready && !paused;

  void _syncTimer() {
    _timer?.cancel();
    if (!running) return;
    // Four ticks cover the remaining 44% of the prototype's seven-second update.
    _timer = Timer.periodic(const Duration(milliseconds: 770), (timer) {
      setState(() {
        updatePercent += 11;
        if (ready) {
          timer.cancel();
          preview = _Trip.v2;
        }
      });
    });
  }

  void _pause(bool value) {
    setState(() => paused = value);
    _syncTimer();
  }

  void _starter(String value) {
    _draft.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    if (value == _contractPrompt) setState(() => attachment = '服务合同.pdf');
    _draftFocus.requestFocus();
  }

  static const report = '周报写好了。本周最重要的结果是支付页改版全量上线，转化率提升 3.1%，崩溃率从 0.21% 降至 0.12%。';
  void _settings() => showAideaSheet<void>(context, title: '设置', builder: (_) => const _SettingsSample());

  Future<void> _attachments(BuildContext anchor) async {
    final selection = await showAideaMenu<String>(
      anchor,
      items: const [
        AideaMenuEntry('添加附件', value: 'file', icon: LucideIcons.paperclip),
        AideaMenuEntry('选择工作区', value: 'folder', icon: LucideIcons.folder),
      ],
    );
    if (!mounted || !anchor.mounted) return;
    if (selection == 'file') setState(() => attachment = '京都行程.pdf');
    if (selection == 'folder') _notice(context, '示例工作区 · 京都行程');
  }

  void _copyMenu(String text) => showAideaSheet<void>(
    context,
    title: '更多',
    builder: (sheet) => AideaButtonList(
      items: [
        AideaButtonListItem(
          '复制',
          leading: const Icon(LucideIcons.copy),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            Navigator.pop(sheet);
          },
        ),
      ],
    ),
  );

  void _open(int page) {
    shell.currentState!.closeDrawer();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      if (thread != page) {
        preview = page == 3 && !ready ? _Trip.v1 : _Trip.v2;
      }
      if (page == 3) adjustmentStarted = true;
      thread = page;
      listening = false;
    });
    _syncTimer();
  }

  int thread = 0;
  AideaProvider provider = AideaProvider.claude;
  String? get attachment => _attachmentsByThread[thread];
  set attachment(String? value) => _attachmentsByThread[thread] = value;
  String filter = "";
  final _scroll = ScrollController();
  @override
  void dispose() {
    _timer?.cancel();
    _draft.dispose();
    _draftFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _artifact({
    required String title,
    required String subtitle,
    required Widget thumbnail,
    _Trip? attachedTrip,
  }) => Builder(
    builder: (context) => AideaArtifactCard(
      title: title,
      subtitle: subtitle,
      preview: thumbnail,
      icon: thread == 1 ? LucideIcons.fileText : LucideIcons.mapPin,
      kind: attachedTrip == null ? '文档' : '行程单 · ${attachedTrip.name}',
      updated: attachedTrip == _Trip.v2,
      selected: AideaAppShell.inspectorOpenOf(context) && (attachedTrip == null || preview == attachedTrip),
      onPressed: () {
        if (attachedTrip != null && attachedTrip != preview) {
          setState(() => preview = attachedTrip);
          if (AideaAppShell.inspectorOpenOf(context)) return;
        }
        AideaAppShell.of(context).toggleInspector();
      },
    ),
  );

  Widget _tripCard(_Trip version) => _artifact(
    title: '京都 5 日 · 带爸妈看红叶',
    subtitle: version.subtitle,
    attachedTrip: version,
    thumbnail: _MapPreview(trip: version),
  );

  static const titles = ['京都五日行程', '本周工作周报', '整理发票', '调整京都行程', '新对话'];
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final wide = widget.fullscreen && MediaQuery.sizeOf(context).width >= 1024;
    final exit = AideaIconButton(
      LucideIcons.minimize2,
      tooltip: '退出全屏',
      onPressed: () => Navigator.pop(context),
    );
    final trip = thread == 0 || thread == 3;
    final version = preview.name;
    String markdown() => trip
        ? preview.markdown
        : '# 第 46 周工作周报\n$report\n\n## 崩溃率\n${_crashes.map((p) => '- ${p.$1} · ${_percent(p.$2)}').join('\n')}';
    final adjusting = thread == 3;
    final approval = adjusting ? adjustmentDecision : decision;
    final canApprove = !adjusting || ready;
    final calendar = AideaTaskStep(
      '写入日历',
      !canApprove
          ? AideaTaskStatus.queued
          : switch (approval) {
              AideaDecision.pending => AideaTaskStatus.waitingConfirm,
              AideaDecision.approved => AideaTaskStatus.done,
              AideaDecision.rejected => AideaTaskStatus.denied,
            },
      detail: !canApprove
          ? null
          : switch (approval) {
              AideaDecision.pending => '等你确认',
              AideaDecision.approved => '5 个全天日程 · 「家庭」日历',
              AideaDecision.rejected => '已跳过 · 你拒绝了这一步',
            },
      tool: '日历',
      description: 'calendar.create_events(calendar="家庭", count=5)',
    );
    final update = AideaTaskStep(
      '更新行程单',
      ready
          ? AideaTaskStatus.done
          : paused
          ? AideaTaskStatus.paused
          : AideaTaskStatus.running,
      progress: updatePercent / 100,
      detail: ready
          ? '行程单 v2 · 第 3 天已替换'
          : paused
          ? '已暂停'
          : '正在重算步行量与预算 · $updatePercent%',
      tool: '成果物',
      description: ready ? 'artifact.update("京都 5 日行程") → v2' : 'artifact.update("京都 5 日行程")',
    );
    final steps = [
      if (adjusting) ...[
        const AideaTaskStep(
          '检查锦市场与高台寺路线',
          AideaTaskStatus.done,
          detail: '锦市场全程平路 · 高台寺可坐车到山门',
          tool: '地图',
          description: 'maps.route("京都站→锦市场→高台寺", avoid="坡道")',
        ),
        const AideaTaskStep(
          '重排第 3 天',
          AideaTaskStatus.done,
          detail: '上午锦市场 · 下午高台寺 · 傍晚夜间点灯',
          tool: '规划',
          description: 'plan.day(3, walk<=6000) → 4,100 步',
        ),
        update,
      ] else
        ..._calendarChecks,
      calendar,
    ];
    final progress = AideaTaskStep.overallProgress(steps);
    // The invoice task is always active in the sandbox.
    final taskCount =
        1 +
        (decision == AideaDecision.pending ? 1 : 0) +
        (adjustmentStarted && adjustmentDecision == AideaDecision.pending ? 1 : 0);
    return AideaAppShell(
      key: shell,
      // The gallery opens on the calendar approval reference with a preview.
      inspectorVisible: true,
      inspectorFraction: wide ? .46 : null,
      initialSidebarWidth: widget.fullscreen ? 236 : 208,
      sidebarHasToggle: wide && widget.side,
      taskCount: taskCount,
      taskProgress: running ? progress : null,
      onTasks: wide ? () => _open(3) : null,
      onMore: wide
          ? () => showAideaSheet<void>(
              context,
              title: '更多',
              builder: (context) => AideaButtonList(
                items: [
                  AideaButtonListItem(
                    '新对话',
                    leading: const Icon(LucideIcons.squarePen),
                    onPressed: () {
                      Navigator.pop(context);
                      _open(4);
                    },
                  ),
                  AideaButtonListItem(
                    '设置',
                    leading: const Icon(LucideIcons.settings),
                    onPressed: () {
                      Navigator.pop(context);
                      _settings();
                    },
                  ),
                ],
              ),
            )
          : null,
      sidebar: widget.side
          ? AideaSidebar(
              header: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: wide ? 6 : 12,
                children: [
                  if (wide)
                    SizedBox(
                      height: 40,
                      child: Row(
                        children: [
                          exit,
                          const Spacer(),
                          AideaIconButton(
                            LucideIcons.panelLeft,
                            tooltip: '收起侧栏',
                            onPressed: () => shell.currentState!.toggleSidebar(),
                          ),
                          AideaIconButton(LucideIcons.squarePen, tooltip: '新对话', onPressed: () => _open(4)),
                        ],
                      ),
                    ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(8, wide ? 0 : 6, 4, wide ? 6 : 0),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.asset('assets/aidea.webp', package: 'aidea_design', width: 30),
                        ),
                        const SizedBox(width: 8),
                        Text('AIdea', style: t.typography.heading),
                        const SizedBox(width: 6),
                        const AideaBadge('V3', subtle: true),
                        const Spacer(),
                        if (widget.fullscreen && MediaQuery.sizeOf(context).width < 640)
                          AideaIconButton(
                            LucideIcons.minimize2,
                            tooltip: '退出全屏',
                            onPressed: () => Navigator.pop(context),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: AideaTextField(
                      trailing: wide ? const AideaKeycap('⌘K') : null,
                      placeholder: '搜索对话',
                      leading: const Icon(LucideIcons.search),
                      clearable: true,
                      onChanged: (v) => setState(() => filter = v.trim()),
                    ),
                  ),
                ],
              ),
              footer: AideaButtonListItem(
                '林夏',
                subtitle: '1,280 智慧果',
                leading: const AideaAccountAvatar(name: '林夏'),
                trailing: wide
                    ? AideaIconButton(LucideIcons.settings, tooltip: '设置', onPressed: _settings)
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.fullscreen && filter.isEmpty) ...[
                    AideaNavItem(
                      '新对话',
                      icon: LucideIcons.squarePen,
                      selected: thread == 4,
                      onPressed: () => _open(4),
                    ),
                    AideaNavItem(
                      '任务',
                      icon: LucideIcons.listChecks,
                      selected: thread == 3,
                      trailing: AideaBadge('$taskCount'),
                      onPressed: () => _open(3),
                    ),
                    const SizedBox(height: 12),
                  ],
                  AideaSection(
                    title: wide && filter.isEmpty ? '置顶' : '最近对话',
                    child: Column(
                      children: [
                        if (!titles.take(3).any((title) => title.contains(filter)))
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text('没有匹配的对话', style: t.typography.caption),
                          ),
                        for (final (i, title) in titles.take(3).indexed) ...[
                          if (wide && i == 1 && filter.isEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '今天',
                                  style: t.typography.caption.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: t.colors.labelTertiary,
                                  ),
                                ),
                              ),
                            ),
                          if (title.contains(filter))
                            AideaConversationRow(
                              title,
                              status: switch (i) {
                                0 when decision == AideaDecision.pending => AideaTaskStatus.waitingConfirm,
                                2 => AideaTaskStatus.running,
                                _ => null,
                              },
                              progress: .33,
                              onMore: () => _copyMenu(title),
                              selected: thread == i,
                              onPressed: () => _open(i),
                            ),
                        ],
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
          if (widget.fullscreen && (!widget.side || !wide && MediaQuery.sizeOf(context).width >= 640))
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: AideaIconButton(
                LucideIcons.minimize2,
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
          ? Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                AideaComposer(
                  key: ValueKey(thread),
                  onAttachMenu: _attachments,
                  controller: thread == 4 ? _draft : null,
                  focusNode: thread == 4 ? _draftFocus : null,
                  attachments: [?attachment],
                  onRemove: (_) => setState(() => attachment = null),
                  onSend: (v) {
                    setState(() {
                      messages[thread].add(v.isEmpty ? attachment! : v);
                      attachment = null;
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
                  toolCount: tools ? 5 : 0,
                  listening: listening,
                  onVoice: () => setState(() => listening = !listening),
                  thinking: level != '关闭',
                  busy: running,
                  thinkingLevel: level,
                  placeholder: running ? '任务进行中，可以先写下一条' : '给 AIdea 发消息',
                  onStop: () => _pause(true),
                  onThinking: (v) => setState(() => level = v ? '中' : '关闭'),
                  onTools: (v) => setState(() => tools = v),
                ),
                if (wide)
                  Text(
                    'AIdea 也会出错，重要信息请核对',
                    style: t.typography.caption.copyWith(fontSize: 11, color: t.colors.labelTertiary),
                  ),
              ],
            )
          : null,
      inspector: widget.panel && (trip || thread == 1)
          ? AideaPageContainer(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  AideaArtifactHeader(
                    title: trip ? '京都 5 日行程' : '第 46 周工作周报',
                    subtitle: trip
                        ? (version == 'v2' ? 'v2 · 第 3 天已调整' : 'v1 · 由「规划京都行程」生成')
                        : '文档 · 由「${titles[thread]}」生成',
                    versions: trip ? (canApprove ? const ['v1', 'v2'] : const ['v1']) : const [],
                    version: version,
                    onVersionChanged: (v) => setState(() => preview = _Trip.values.byName(v)),
                    onCopyMarkdown: () => Clipboard.setData(ClipboardData(text: markdown())),
                    onExport: () => showAideaSheet<void>(
                      context,
                      title: '导出 Markdown',
                      builder: (sheet) => SelectableText(markdown(), style: t.typography.mono),
                    ),
                    onClose: () => shell.currentState!.toggleInspector(),
                  ),
                  Container(
                    padding: EdgeInsets.all(wide ? 28 : 14),
                    decoration: BoxDecoration(
                      color: t.colors.page,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: t.colors.hairline, width: .5),
                      boxShadow: const [
                        BoxShadow(offset: Offset(0, 2), blurRadius: 12, color: Color(0x0d000000)),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          trip ? '行程单 · ${version.toUpperCase()}' : '周报 · 11/09 – 11/13',
                          style: t.typography.caption.copyWith(
                            letterSpacing: 1.1,
                            fontSize: 11,
                            color: t.colors.labelTertiary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          trip
                              ? '京都 5 日 · 带爸妈看红叶'
                              : thread == 1
                              ? '第 46 周工作周报'
                              : titles[thread],
                          style: t.typography.title.copyWith(fontSize: wide ? 26 : 19, height: 1.25),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          trip ? '11 月 20 – 24 日   ·   3 人   ·   京都站 八条口酒店' : '移动端组 · 林夏',
                          style: t.typography.caption,
                        ),
                        const SizedBox(height: 16),
                        if (trip) ...[
                          _ReportNumbers(
                            values: {
                              '平均每日步行': preview.average,
                              '最多一天': preview.maximum,
                              '红叶点': '4 处',
                              '预算余额': '¥${_number(20000 - preview.budget)}',
                            },
                          ),
                          const SizedBox(height: 14),
                          _Itinerary(preview),
                        ] else if (thread == 1) ...[
                          const _ReportNumbers(
                            values: {'版本发布': '2', '修复崩溃': '14', '崩溃率': '0.12%', '支付转化': '+3.1%'},
                          ),
                          const SizedBox(height: 18),
                          Text('本周结果', style: t.typography.control),
                          const SizedBox(height: 8),
                          const AideaMarkdownBody(
                            '- **支付页改版全量上线** · 转化率 +3.1%\n- **修复崩溃 14 个** · 崩溃率 0.21% → 0.12%\n- **完成 3 场用户访谈** · 整理为 12 条需求，已进需求池',
                          ),
                          const SizedBox(height: 22),
                          Text('崩溃率 · 本周每日', style: t.typography.control),
                          const SizedBox(height: 8),
                          _chart(),
                          const SizedBox(height: 18),
                          Text('风险', style: t.typography.control),
                          const Text('安卓 14 通知权限变更，需验证离线任务的提醒是否能正常送达。'),
                          const SizedBox(height: 18),
                          Text('下周计划', style: t.typography.control),
                          const Text('完成 3.2 版本灰度与数据回访。'),
                        ] else
                          const Text('上传发票后，可在这里核对明细。'),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : null,
      child: AideaPageContainer(
        controller: _scroll,
        padding: wide ? const EdgeInsets.symmetric(horizontal: 28, vertical: 20) : null,
        child: Column(
          key: ValueKey(thread),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            if (trip) ...[
              if (adjusting) ...[
                if (widget.panel) _tripCard(_Trip.v1),
                const AideaMessageBubble('第 3 天岚山走得有点多，妈妈想去锦市场，换一下吧。改完把行程写进家里的日历。', user: true),
                const AideaMessageBubble('好，第 3 天改成锦市场，下午去高台寺看红叶，写入日历前我会先问你。', thinking: '已检查当天营业时间和步行距离。'),
              ] else ...[
                const AideaMessageBubble('把这次旅行安排到日历里。', user: true),
                const AideaMessageBubble('行程已经整理好，现有日程没有冲突。'),
              ],
              AideaTaskCard(
                title: adjusting ? '调整第 3 天并写入日历' : '同步京都行程',
                status: canApprove ? calendar.status : update.status,
                progress: progress,
                steps: steps,
                initiallyExpanded: adjusting ? null : false,
                onPause: () => _pause(true),
                onResume: () => _pause(false),
              ),
              if (canApprove && widget.fullscreen && widget.panel && !t.touch) _tripCard(_Trip.v2),
              if (canApprove)
                AideaConfirmCard(
                  tool: '日历',
                  safetyNote: '可在日历中随时删除',
                  title: !widget.fullscreen
                      ? '将 5 个事项写入日历？'
                      : MediaQuery.sizeOf(context).width < 360
                      ? '将 5 个日程写入家庭日历？'
                      : '写入 5 个全天日程到「家庭」日历',
                  details: widget.fullscreen
                      ? {for (final d in scheduled.days) d.when: '京都 · ${d.title}'}
                      : const {'日历': '家庭', '时间': '11 月 20 日至 24 日', '地点': '日本 · 京都'},
                  detailColors: {for (final d in scheduled.days) d.when: d.color},
                  decision: approval,
                  onDecision: (v) => setState(() {
                    if (adjusting) {
                      adjustmentDecision = v;
                    } else {
                      decision = v;
                    }
                  }),
                ),
            ] else if (thread == 1) ...[
              Center(
                child: Text('今天 14:32', style: t.typography.caption.copyWith(color: t.colors.labelTertiary)),
              ),
              const AideaMessageBubble('整理本周周报', user: true),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AideaThinkingBlock(
                    '梳理版本发布和缺陷修复记录。',
                    elapsed: const Duration(seconds: 2),
                    summary: weeklyReply.level,
                  ),
                  const AideaMessageBubble('好，先读本周日历和提交记录。'),
                ],
              ),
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
                  thumbnail: _chart(mini: true),
                ),
              AideaMessageActions(
                alwaysVisible: true,
                actions: {
                  AideaMessageAction.copy: () => Clipboard.setData(const ClipboardData(text: report)),
                  AideaMessageAction.more: () => _copyMenu(report),
                },
                meta: AideaMessageMeta(
                  provider: weeklyReply.provider,
                  model: _modelName(weeklyReply.provider),
                  thinking: weeklyReply.level,
                  cost: weeklyReply.cost,
                  byok: weeklyReply.byok,
                ),
                suggestions: {
                  for (final prompt in ['改成更正式的语气', '压缩到 200 字'])
                    prompt: () => setState(() => messages[thread].add(prompt)),
                },
                child: const AideaMarkdownBody(
                  '周报写好了。本周最重要的结果是**支付页改版全量上线，转化率提升 3.1%**，崩溃率从 0.21% 降至 0.12%。',
                ),
              ),
            ] else if (messages[thread].isEmpty)
              Padding(
                padding: EdgeInsets.only(top: wide ? MediaQuery.sizeOf(context).height * .14 : 0),
                child: AideaEmptyState(
                  title: thread == 4 ? '下午好，林夏' : titles[thread],
                  subtitle: thread == 4 ? '今天想让我帮你做点什么？' : null,
                  prompts: thread == 4 ? const [] : const ['开始整理'],
                  starters: thread == 4 ? _suggestions : const [],
                  onPrompt: thread == 4 ? _starter : (v) => setState(() => messages[thread].add(v)),
                ),
              ),
            for (final message in messages[thread]) AideaMessageBubble(message, user: true),
          ],
        ),
      ),
    );
  }
}

class _Itinerary extends StatefulWidget {
  const _Itinerary(this.trip);
  final _Trip trip;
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
            child: _MapPreview(labels: true, day: selected, trip: widget.trip),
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
                    if (i != null) CircleAvatar(radius: 3, backgroundColor: widget.trip.days[i].color),
                    Text(
                      i == null ? '全部' : widget.trip.days[i].date,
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
      for (final (i, d) in widget.trip.days.indexed)
        if (selected == null || selected == i) ...[
          Divider(height: .5, thickness: .5, color: context.colors.separator),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              CircleAvatar(radius: 4, backgroundColor: d.color),
              Column(
                children: [
                  Text('第 ${i + 1} 天', style: context.type.control),
                  Text(d.when, style: context.type.caption),
                ],
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 5,
                  children: [
                    Text(d.title, style: context.type.control),
                    for (final (time, item) in d.items)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          Text(time, style: context.type.caption),
                          Expanded(child: Text(item, style: context.type.caption)),
                        ],
                      ),
                    Text('${_number(d.steps)} 步', style: context.type.caption),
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
            SizedBox(
              width: (box.maxWidth - (cols - 1) * 8) / cols,
              child: AideaKpiCard(value: entry.value, label: entry.key),
            ),
        ],
      );
    },
  );
}
