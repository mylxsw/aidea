part of 'desktop.dart';

class _Models extends StatelessWidget {
  const _Models(this.app, this.session, this.manage, {this.switching = false});
  final bool switching;
  final V3AppServices app;
  final SessionInfo? session;
  final VoidCallback manage;
  @override
  Widget build(BuildContext context) {
    final s = app.settings;
    final current = session?.model ?? s.model;
    final all = [
      ...s.catalog,
      ...s.customModels.where(
        (m) => s.providers.any((p) => p.id == m.provider),
      ),
    ];
    String key(ModelDescriptor m) => jsonEncode([m.provider, m.id]);
    AideaProvider provider(String id) => switch (id) {
      'openai' || 'openai-responses' => AideaProvider.gpt,
      'anthropic' => AideaProvider.claude,
      _ =>
        AideaProvider.values
                .where((p) => p.name.toLowerCase() == id.toLowerCase())
                .firstOrNull ??
            AideaProvider.custom,
    };
    AideaProvider mark(ModelDescriptor model) {
      if (!model.official) return provider(model.provider);
      final name = (model.name ?? model.id).toLowerCase();
      return AideaProvider.values.firstWhere(
        (p) => name.startsWith(p.label.toLowerCase()),
        orElse: () => AideaProvider.custom,
      );
    }

    final options = [
      for (final m in all)
        AideaModelOption(
          key(m),
          m.name ?? m.id,
          mark(m),
          byok: !m.official,
          vendor: m.official ? 'AIdea' : m.provider,
          isDefault: s.model != null && key(s.model!) == key(m),
          levels: !s.canThink(m)
              ? const []
              : [
                  for (final v in ThinkingLevel.values)
                    AideaReasoning.values.byName(v.name),
                ],
        ),
    ];
    final selected = options
        .where((o) => current != null && o.id == key(current))
        .firstOrNull;
    if (all.isEmpty) {
      if (switching) return AideaButton('切换模型', onPressed: manage);
      return AideaModelPickerPill(
        provider: AideaProvider.custom,
        model: current != null && !current.official
            ? '请重新选择模型'
            : current?.name ?? current?.id ?? '选择模型',
        onPressed: manage,
      );
    }
    return AideaModelPicker(
      models: options,
      triggerLabel: switching ? '切换模型' : null,
      model:
          selected ??
          AideaModelOption(
            '',
            current != null && !current.official ? '请重新选择模型' : '选择模型',
            AideaProvider.custom,
          ),
      level: AideaReasoning.values.byName(
        (session?.thinking ?? s.thinking).name,
      ),
      onManage: manage,
      onChanged: (value) {
        final model = all.firstWhere((m) => key(m) == value.model.id);
        final thinking = ThinkingLevel.values.byName(
          value.level?.name ?? 'off',
        );
        guard(
          context,
          () => session == null
              ? s.save(model: model, thinking: thinking)
              : app.agent.edit(session!.id, model: model, thinking: thinking),
        );
      },
    );
  }
}

class _Preferences extends StatefulWidget {
  const _Preferences(this.app, this.tab, this.workspace);
  final V3AppServices app;
  final int tab;
  final String? workspace;
  @override
  State<_Preferences> createState() => _PreferencesState();
}

class _PreferencesState extends State<_Preferences> {
  late int tab = widget.tab;
  V3AppServices get app => widget.app;
  V3SettingsStore get s => app.settings;
  String? get workspace => widget.workspace ?? s.workspace;
  static const tabs = {
    '通用与外观': Icons.tune,
    '模型供应商': Icons.hub_outlined,
    '本地工具': Icons.build_outlined,
    'Skills': Icons.auto_awesome_outlined,
    'MCP 服务器': Icons.dns_outlined,
  };
  List<SkillInfo>? skills;
  final results = <String, ProbeResult>{};
  final testing = <String, int>{};
  int sequence = 0;
  late String probeScope;
  String get scope =>
      jsonEncode([workspace, s.servers.map((v) => v.toJson()).toList()]);
  void syncProbes() {
    final next = scope;
    if (probeScope == next) return;
    probeScope = next;
    testing.clear();
    results.clear();
  }

  @override
  void dispose() {
    s.removeListener(syncProbes);
    super.dispose();
  }

  bool refreshing = false;
  @override
  void initState() {
    super.initState();
    probeScope = scope;
    s.addListener(syncProbes);
    if (tab == 3) scan();
  }

  void scan() => guard(context, () async {
    final dir = workspace;
    if (dir == null) return;
    final list = await app.capabilities.scan(Directory(dir));
    if (mounted && workspace == dir) setState(() => skills = list);
  });
  void change(int i) {
    setState(() => tab = i);
    if (i == 3) scan();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([s, app.account]),
    builder: (context, _) {
      final content = pages;
      return SizedBox(
        height: 560,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Text(
                    '设置',
                    style: context.type.heading.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AideaIconButton.close(
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 200,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(
                            color: context.colors.separator,
                            width: context.aidea.metrics.hairline,
                          ),
                        ),
                      ),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                        children: [
                          for (final (i, t) in tabs.entries.indexed)
                            AideaNavItem(
                              t.key,
                              icon: t.value,
                              selected: tab == i,
                              onPressed: () => change(i),
                            ),
                          const Divider(),
                          AideaNavItem(
                            '账号与智慧果',
                            icon: Icons.person_outline,
                            onPressed: () =>
                                showAccount(context, app, () => change(1)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tabs.keys.elementAt(tab),
                            style: context.type.caption.copyWith(
                              fontWeight: FontWeight.w600,
                              color: context.colors.labelTertiary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Expanded(
                            child: ListView.separated(
                              key: ValueKey(tab),
                              padding: const EdgeInsets.only(bottom: 26),
                              itemCount: content.length,
                              itemBuilder: (_, i) => content[i],
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: gap),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
  List<Widget> get pages => switch (tab) {
    0 => general(),
    1 => models(),
    2 => tools(),
    3 => skillPage(),
    _ => mcp(),
  };
  Widget directory() => AideaButtonListItem(
    '默认工作区',
    subtitle: s.workspace == null ? '选择文件夹' : displayPath(s.workspace!),
    chevron: true,
    onPressed: () => guard(context, () async {
      final path = await choose();
      if (path != null) {
        await s.save(workspace: path);
        if (mounted) {
          scan();
        }
      }
    }),
  );
  List<Widget> general() => [
    AideaGroupedSurface(
      children: [
        AideaButtonListItem(
          '外观',
          trailing: AideaSegmentedControl(
            style: AideaSegmentStyle.flat,
            items: const {
              Appearance.system: '跟随系统',
              Appearance.light: '浅色',
              Appearance.dark: '深色',
            },
            value: s.appearance,
            onChanged: (v) => guard(context, () => s.save(appearance: v)),
          ),
        ),
        AideaButtonListItem(
          '降低透明度',
          trailing: AideaSwitch(
            value: s.reducedTransparency,
            onChanged: (v) =>
                guard(context, () => s.save(reducedTransparency: v)),
          ),
        ),
        directory(),
      ],
    ),
    AideaSection(
      title: '新对话',
      child: AideaGroupedSurface(
        children: [
          AideaButtonListItem(
            '默认模型',
            trailing: _Models(app, null, () => change(1)),
          ),
          if (s.canThink(s.model))
            AideaButtonListItem(
              '思考级别',
              trailing: AideaSegmentedControl(
                style: AideaSegmentStyle.flat,
                items: {
                  for (final v in ThinkingLevel.values)
                    v: AideaReasoning.values.byName(v.name).label,
                },
                value: s.thinking,
                onChanged: (v) => guard(context, () => s.save(thinking: v)),
              ),
            ),
        ],
      ),
    ),
  ];
  Future<void> refresh() => guard(context, () async {
    setState(() => refreshing = true);
    try {
      await app.models.refreshCatalog();
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  });
  List<Widget> models() => [
    AideaSection(
      title: 'AIdea 官方',
      trailing: AideaButton('刷新', loading: refreshing, onPressed: refresh),
      child: AideaGroupedSurface(
        children: [
          if (!app.account.signedIn)
            AideaButtonListItem(
              '登录 AIdea',
              chevron: true,
              onPressed: () => showAccount(context, app, () => change(1)),
            ),
          for (final m in s.catalog) modelRow(m),
        ],
      ),
    ),
    AideaSection(
      title: '自配模型 · BYOK',
      trailing: AideaButton('添加供应商', onPressed: () => editProvider()),
      child: Column(
        spacing: gap,
        children: [
          for (final p in s.providers)
            AideaGroupedSurface(
              children: [
                AideaButtonListItem(
                  p.id,
                  subtitle: p.baseUrl,
                  chevron: true,
                  onPressed: () => editProvider(p),
                ),
                for (final m in s.customModels.where((m) => m.provider == p.id))
                  modelRow(m),
              ],
            ),
        ],
      ),
    ),
  ];
  Widget modelRow(ModelDescriptor m) => AideaButtonListItem(
    m.name ?? m.id,
    checked: s.model?.id == m.id && s.model?.provider == m.provider,
    onPressed: () => guard(
      context,
      () =>
          s.save(model: m, thinking: s.canThink(m) ? null : ThinkingLevel.off),
    ),
  );
  void editProvider([ModelProviderConfig? provider]) =>
      modal<void>(context, _Editor(app, provider: provider), width: 520);
  List<Widget> tools() => [
    AideaGroupedSurface(
      children: [
        directory(),
        AideaButtonListItem(
          '审批策略',
          trailing: AideaSegmentedControl(
            style: AideaSegmentStyle.flat,
            items: const {
              ApprovalMode.ask: '询问',
              ApprovalMode.auto: '自动',
              ApprovalMode.deny: '只读',
            },
            value: s.approval,
            onChanged: (v) => guard(context, () async {
              if (v == ApprovalMode.auto &&
                  await showAideaDialog(
                        context,
                        title: '自动批准操作？',
                        message: '仅对可信工作区启用。工具可能修改文件或执行命令。',
                      ) !=
                      true) {
                return;
              }
              await s.save(approval: v);
            }),
          ),
        ),
      ],
    ),
    AideaSection(
      title: '内置工具',
      child: AideaGroupedSurface(
        children: [
          for (final name in [
            'read_file',
            'write_file',
            'edit_file',
            'delete_file',
            'list_dir',
            'search_text',
            'glob_files',
            'run_command',
            'run_shell',
            'ask_user',
          ])
            AideaButtonListItem(
              name,
              trailing: AideaSwitch(
                value: !s.disabledTools.contains(name),
                onChanged: (v) => guard(
                  context,
                  () => s.save(
                    disabledTools: v
                        ? (s.disabledTools..remove(name))
                        : (s.disabledTools..add(name)),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  ];
  Widget workspaceContext() => AideaGroupedSurface(
    children: [
      directory(),
      AideaButtonListItem(
        '当前会话工作区',
        subtitle: widget.workspace == null
            ? '无'
            : displayPath(widget.workspace!),
      ),
      AideaButtonListItem(
        tab == 3 ? '扫描工作区' : '探测工作区',
        subtitle: workspace == null ? '未选择' : displayPath(workspace!),
      ),
    ],
  );
  List<Widget> skillPage() => [
    workspaceContext(),
    AideaSection(
      title: 'Skill 目录',
      trailing: AideaButton(
        '添加目录',
        onPressed: () => guard(context, () async {
          final path = await choose();
          if (path != null) {
            await s.save(
              skillDirectories: {...s.skillDirectories, path}.toList(),
            );
            if (mounted) scan();
          }
        }),
      ),
      child: Column(
        children: [
          for (final path in s.skillDirectories)
            AideaButtonListItem(
              displayPath(path),
              trailing: AideaIconButton(
                Icons.remove_circle_outline,
                tooltip: '移除目录',
                onPressed: () => guard(context, () async {
                  await s.save(
                    skillDirectories: s.skillDirectories..remove(path),
                  );
                  if (mounted) scan();
                }),
              ),
            ),
        ],
      ),
    ),
    AideaSection(
      title: '已发现',
      trailing: AideaButton('重新扫描', onPressed: scan),
      child: Column(
        spacing: gap,
        children: [
          if (skills?.isEmpty == true) const Text('未发现 Skill'),
          for (final skill in skills ?? <SkillInfo>[])
            AideaCapabilityCard(
              skill.name,
              enabled: !s.disabledSkills.contains(skill.name),
              tags: [skill.description],
              onChanged: (v) => guard(
                context,
                () => app.capabilities.enableSkill(skill.name, v),
              ),
            ),
        ],
      ),
    ),
  ];
  Future<void> probe(McpServer server) => guard(context, () async {
    final dir = workspace;
    if (dir == null) throw StateError('请先选择工作区');
    final request = ++sequence;
    final startScope = scope;
    setState(() {
      testing[server.id] = request;
      results.remove(server.id);
    });
    bool current() =>
        mounted && testing[server.id] == request && scope == startScope;
    try {
      final result = await app.capabilities.probe(Directory(dir), server);
      if (current()) results[server.id] = result;
    } catch (_) {
      if (current()) rethrow;
    } finally {
      if (current()) setState(() => testing.remove(server.id));
    }
  });
  Future<void> editServer([McpServer? server]) async {
    await modal<void>(
      context,
      _Editor(app, mcp: true, server: server),
      width: 520,
    );
    if (mounted) setState(() => results.remove(server?.id));
  }

  List<Widget> mcp() => [
    workspaceContext(),
    Align(
      alignment: Alignment.centerRight,
      child: AideaButton('添加服务器', onPressed: editServer),
    ),
    for (final server in s.servers)
      AideaCard(
        child: Column(
          spacing: gap,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(server.id, style: context.type.heading)),
                AideaSwitch(
                  value: server.enabled,
                  onChanged: (v) => guard(
                    context,
                    () => app.capabilities.put(server.toggle(v)),
                  ),
                ),
              ],
            ),
            Text(
              server.command ?? server.url ?? '',
              style: context.type.caption,
            ),
            Wrap(
              spacing: gap,
              children: [
                AideaButton(
                  '编辑',
                  role: AideaButtonRole.secondary,
                  onPressed: testing.containsKey(server.id)
                      ? null
                      : () => editServer(server),
                ),
                AideaButton(
                  '探测测试',
                  loading: testing.containsKey(server.id),
                  onPressed: () => probe(server),
                ),
              ],
            ),
            if (results[server.id] case final result?) ...[
              Text(
                result.state == ProbeState.online
                    ? '连接成功 · ${result.tools.length} 个工具'
                    : '连接失败',
              ),
              for (final tool in result.tools) ...[
                Text(tool.name, style: context.type.control),
                Text(tool.description),
                SelectableText(
                  jsonEncode(tool.inputSchema),
                  style: context.type.mono,
                ),
              ],
            ],
          ],
        ),
      ),
  ];
}
