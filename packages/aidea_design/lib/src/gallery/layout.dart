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
  const _Sandbox({required this.side, required this.panel, required this.dock});
  final bool side, panel, dock;
  @override
  State<_Sandbox> createState() => _SandboxState();
}

class _SandboxState extends State<_Sandbox> {
  AideaDecision decision = AideaDecision.pending;
  final shell = GlobalKey<AideaAppShellState>();
  final messages = List.generate(titles.length, (_) => <String>[]);
  bool thinking = true, tools = false;
  int thread = 0;
  static const titles = ['京都五日行程', '本周工作周报', '整理发票'];
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final calendar = switch (decision) {
      AideaDecision.pending => _steps.last,
      AideaDecision.approved => const AideaTaskStep('写入日历', AideaTaskStatus.done),
      AideaDecision.rejected => const AideaTaskStep('未写入日历', AideaTaskStatus.paused, detail: '已拒绝授权'),
    };
    return AideaAppShell(
      key: shell,
      initialSidebarWidth: 200,
      sidebar: widget.side
          ? AideaSidebar(
              header: Row(
                children: [
                  Image.asset('assets/aidea.webp', package: 'aidea_design', width: 30),
                  const SizedBox(width: 8),
                  Text('AIdea', style: t.typography.heading),
                ],
              ),
              child: AideaSection(
                title: '最近对话',
                child: Column(
                  children: [
                    for (final (i, title) in titles.indexed)
                      AideaNavItem(
                        title,
                        icon: Icons.chat_bubble_outline_rounded,
                        selected: thread == i,
                        onPressed: () {
                          shell.currentState!.closeDrawer();
                          setState(() => thread = i);
                        },
                      ),
                  ],
                ),
              ),
            )
          : null,
      toolbar: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: AideaModelPickerPill(
              provider: AideaProvider.claude,
              model: 'Claude',
              onPressed: () => _notice(context, 'Claude'),
            ),
          ),
        ],
      ),
      dock: widget.dock
          ? AideaComposer(
              onSend: (v) => setState(() => messages[thread].add(v)),
              tools: tools,
              thinking: thinking,
              onThinking: (v) => setState(() => thinking = v),
              onTools: (v) => setState(() => tools = v),
            )
          : null,
      inspector: widget.panel
          ? AideaPageContainer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  Text('成果物', style: t.typography.caption),
                  Text(titles[thread], style: t.typography.title),
                  if (thread == 0) ...[
                    const SizedBox(height: 164, width: double.infinity, child: _art),
                    for (final (i, place) in ['抵达京都', '清水寺与祇园', '岚山与竹林', '伏见稻荷大社', '京都站返程'].indexed)
                      Row(
                        spacing: 12,
                        children: [
                          Text('D${i + 1}', style: t.typography.mono.copyWith(color: t.colors.accent)),
                          Expanded(child: Text(place)),
                        ],
                      ),
                  ],
                ],
              ),
            )
          : null,
      child: AideaPageContainer(
        child: Column(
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
              AideaConfirmCard(
                title: '将 5 个事项写入日历？',
                details: _details,
                decision: decision,
                onDecision: (v) => setState(() => decision = v),
              ),
            ] else
              AideaEmptyState(
                title: titles[thread],
                prompts: const ['开始整理'],
                onPrompt: (v) => _notice(context, v),
              ),
            for (final message in messages[thread]) AideaMessageBubble(message, user: true),
          ],
        ),
      ),
    );
  }
}
